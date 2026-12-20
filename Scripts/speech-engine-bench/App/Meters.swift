import CoreML
import Foundation
import UIKit

/// The phone's readings around a phase: this app's memory, the whole phone's free memory, heat.
///
/// Apple's recognisers run in Apple's own process, so this app's footprint leaves their memory out.
/// `lowestSystemFreeMB` covers the whole phone and so catches both, but coarsely: it moves with
/// everything else the phone does.
final class Meters: @unchecked Sendable {
    struct Reading: Codable {
        var startFootprintMB: Double
        var peakFootprintMB: Double
        /// The Neural Engine's share that iOS charges to this app, at its highest.
        var peakNeuralMB: Double
        var startSystemFreeMB: Double
        var lowestSystemFreeMB: Double
        var thermalStart: String
        var thermalEnd: String
        var thermalWorst: String
        var batteryStart: Float
        var batteryEnd: Float
        var seconds: Double
    }

    private let queue = DispatchQueue(label: "meters")
    private var timer: DispatchSourceTimer?
    private var peak = 0.0, peakNeural = 0.0, lowestFree = Double.infinity, worst = 0
    private let startFootprint: Double, startFree: Double, startThermal: Int, startBattery: Float
    private let began = Date()

    @MainActor init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        startBattery = UIDevice.current.batteryLevel
        startFootprint = Self.task().footprint
        startFree = Self.systemFreeMB()
        startThermal = ProcessInfo.processInfo.thermalState.rawValue
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(50))
        timer.setEventHandler { [weak self] in self?.sample() }
        timer.resume()
        self.timer = timer
    }

    @MainActor func finish() -> Reading {
        queue.sync { sample(); timer?.cancel() }
        return Reading(startFootprintMB: startFootprint, peakFootprintMB: peak, peakNeuralMB: peakNeural,
                       startSystemFreeMB: startFree, lowestSystemFreeMB: lowestFree,
                       thermalStart: Self.name(startThermal),
                       thermalEnd: Self.name(ProcessInfo.processInfo.thermalState.rawValue),
                       thermalWorst: Self.name(worst), batteryStart: startBattery,
                       batteryEnd: UIDevice.current.batteryLevel, seconds: Date().timeIntervalSince(began))
    }

    private func sample() {
        let now = Self.task()
        peak = max(peak, now.footprint)
        peakNeural = max(peakNeural, now.neural)
        lowestFree = min(lowestFree, Self.systemFreeMB())
        worst = max(worst, ProcessInfo.processInfo.thermalState.rawValue)
    }

    static func name(_ raw: Int) -> String {
        ["nominal", "fair", "serious", "critical"][min(max(raw, 0), 3)]
    }

    static func task() -> (footprint: Double, neural: Double) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (0, 0) }
        return (Double(info.phys_footprint) / 1_048_576,
                Double(info.ledger_tag_neural_footprint + info.ledger_tag_neural_nofootprint) / 1_048_576)
    }

    static func systemFreeMB() -> Double {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        mach_port_deallocate(mach_task_self_, host)
        guard result == KERN_SUCCESS else { return 0 }
        return Double(UInt64(stats.free_count) + UInt64(stats.inactive_count)) * Double(getpagesize()) / 1_048_576
    }

    static var freeDiskGB: Double {
        let values = try? ClipStore.documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return Double(values?.volumeAvailableCapacityForImportantUsage ?? 0) / 1e9
    }

    static var machine: String { sysctl("hw.machine") }
    static var osBuild: String { sysctl("kern.osversion") }

    private static func sysctl(_ name: String) -> String {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname(name, &bytes, &size, nil, 0)
        return String(cString: bytes)
    }
}

/// Where Core ML plans to run a compiled model on this phone: operations by preferred device. It is
/// Core ML's plan, not a trace of what ran.
enum Placement {
    static func count(_ url: URL, units: MLComputeUnits) async throws -> [String: Int] {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = units
        let plan = try await MLComputePlan.load(contentsOf: url, configuration: configuration)
        guard case .program(let program) = plan.modelStructure else { return [:] }
        var counts: [String: Int] = [:]
        func visit(_ block: MLModelStructure.Program.Block) {
            for operation in block.operations {
                if let preferred = plan.deviceUsage(for: operation)?.preferred {
                    switch preferred {
                    case .neuralEngine: counts["neuralEngine", default: 0] += 1
                    case .gpu: counts["gpu", default: 0] += 1
                    case .cpu: counts["cpu", default: 0] += 1
                    @unknown default: counts["other", default: 0] += 1
                    }
                }
                operation.blocks.forEach(visit)
            }
        }
        for function in program.functions.values { visit(function.block) }
        return counts
    }
}
