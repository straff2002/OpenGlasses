import CoreLocation
import XCTest
@testable import OpenGlasses

/// Plan IW, "What a call came to": directions, walking navigation and the pinned picture, through the
/// tools' own seams. Handing over to Maps only says it opened when it did, and a new route that can't
/// be found says the earlier one stopped.
@MainActor
final class NavigationAndPinTrailTests: XCTestCase {

    private var probe: TrailProbe!

    override func setUp() {
        super.setUp()
        probe = TrailProbe()
    }

    override func tearDown() {
        probe.cleanUp()
        super.tearDown()
    }

    private func expect(_ title: String?, _ tool: any NativeTool, _ args: [String: Any], _ note: String = "",
                        file: StaticString = #filePath, line: UInt = #line) async {
        let (reply, made) = await probe.run(tool, args, file: file, line: line)
        XCTAssertEqual(made, title, "\(tool.name) \(args) \(note): \(reply.prefix(200))", file: file, line: line)
    }

    func testDirections() async {
        var opens = false
        var tool = DirectionsTool()
        tool.open = { _ in opens }
        await expect("Didn't open directions", tool, [:], "nowhere to go")
        await expect("Didn't open directions", tool, ["destination": "12 Fernhill Road"], "Maps did not open")
        opens = true
        await expect("Opened directions for you", tool, ["destination": "12 Fernhill Road"])
    }

    func testNavigationThatNeverStarts() async {
        let service = WalkingRouteService()
        service.originFix = { nil }
        var tool = NavigateTool()
        tool.route = { service }
        await expect(nil, tool, ["action": "eta"])
        await expect("Didn't stop navigation", tool, ["action": "cancel"], "it was not running")
        await expect("Didn't start navigation", tool, ["destination": "Fernhill Bakery"], "no location")
    }

    /// A route being looked for counts as running: stopping it, or a second start that fails, ends it.
    func testAnEarlierRouteThatEnds() async {
        let service = WalkingRouteService()
        var tool = NavigateTool()
        tool.route = { service }
        for args in [["action": "stop"], ["destination": "Fernhill Bakery"]] {
            var fixes = 0
            service.originFix = {
                fixes += 1
                if fixes == 1 { try? await Task.sleep(nanoseconds: 60_000_000_000) }
                return nil
            }
            let earlier = Task { @MainActor in _ = try? await service.start(destination: "Harbour steps") }
            while service.state == .idle { await Task.yield() }
            await expect("Stopped navigation for you", tool, args)
            earlier.cancel()
            _ = await earlier.value
        }
    }

    func testPinnedPicture() async {
        let on = Config.framePinEnabled
        Config.framePinEnabled = true
        defer { Config.framePinEnabled = on }
        var pinnedAt: Date?
        var canPin = false
        var tool = PinFrameTool()
        tool.controls = {
            PinFrameTool.Controls(pinnedAt: { pinnedAt },
                                  pin: { if canPin { pinnedAt = Date() }; return canPin },
                                  release: { pinnedAt = nil })
        }
        await expect("Didn't let go of a pinned picture", tool, ["action": "unpin"], "nothing was pinned")
        await expect("Didn't pin a picture", tool, ["action": "pin"], "no picture to pin")
        canPin = true
        await expect("Pinned a picture from the camera", tool, ["action": "pin"])
        await expect("Didn't pin a picture", tool, ["action": "pin"], "one is already pinned")
        await expect(nil, tool, ["action": "status"])
        await expect("Let go of the pinned picture", tool, ["action": "release"])
    }
}
