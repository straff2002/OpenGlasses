import XCTest
@testable import OpenGlasses

/// The on-device model's own instructions fit its window: everything that is not a tool
/// definition stays under `AppleOnDeviceInstructions.characterBudget`, the parts the support
/// report lists add up to what was sent, and an open job travels as a compact summary — never as
/// manual passages.
@MainActor
final class AppleOnDeviceInstructionsTests: XCTestCase {

    private func inputs(persona: String = Config.defaultSystemPrompt(device: .glasses),
                        location: String? = "Christchurch, Canterbury, New Zealand",
                        memory: String? = nil, weather: String? = nil,
                        job: AppleOnDeviceInstructions.JobSummary? = nil,
                        fieldAssistActive: Bool = false) -> AppleOnDeviceInstructions.Inputs {
        .init(persona: persona,
              appGuide: SystemPromptBuilder.onDeviceAppGuide(appName: "OpenGlasses"),
              safetyPolicy: PromptInjectionPolicy.onDeviceSystemPromptPolicy,
              dateTime: LLMService.currentDateTimeLine(now: Date(timeIntervalSince1970: 1_800_000_000),
                                                       timeZone: TimeZone(identifier: "Pacific/Auckland")!),
              location: location, memory: memory, weather: weather, job: job,
              fieldAssistActive: fieldAssistActive, modelSettingsPath: "Settings > Intelligence",
              speakerLine: "The person speaking to you is the user. Address them directly as \"you\".")
    }

    private let busyJob = AppleOnDeviceInstructions.JobSummary(
        reference: "JOB-1005-B", unit: "SLP99UH070",
        openTasks: (1...9).map { "Task \($0): " + String(repeating: "check the flame sensor and clean it ", count: 4) },
        lastReading: "manifold pressure 3.5 inches water column",
        questions: ["the job number; ask for it", "a yes or no to switching the unit to EL296UH045"],
        paused: true)

    func testTheBudgetLeavesTheWindowRoomForToolsAndTheAnswer() {
        // 4,096 tokens shared: instructions (~4 characters a token), tool definitions, and what is
        // left for the carried turns, the request and the answer.
        let instructionTokens = AppleOnDeviceInstructions.characterBudget / 4
        XCTAssertLessThanOrEqual(instructionTokens + AppleOnDeviceToolSet.limitTokens, 4_096 - 768)
    }

    func testTheDefaultPromptFitsTheBudgetWithEverythingSwitchedOn() {
        let built = AppleOnDeviceInstructions.build(inputs(
            memory: String(repeating: "prefers metric units; ", count: 60),
            weather: String(repeating: "light rain, 12 degrees, wind from the south; ", count: 20),
            job: busyJob, fieldAssistActive: true))
        XCTAssertLessThanOrEqual(built.text.count, AppleOnDeviceInstructions.characterBudget)
        XCTAssertTrue(built.text.contains("CURRENT DATE & TIME:"), "the date line is always kept")
        XCTAssertTrue(built.text.contains("FIELD ASSIST JOB"))
        XCTAssertTrue(built.text.contains("SAFETY"))
    }

    func testAPhotoTurnIsToldAboutItsPhotoAndStillFits() {
        var photo = inputs(memory: String(repeating: "prefers metric units; ", count: 60), job: busyJob,
                           fieldAssistActive: true)
        XCTAssertFalse(AppleOnDeviceInstructions.build(photo).text.contains("You CAN see it"))
        photo.photo = LLMService.leanVisionBlock
        let built = AppleOnDeviceInstructions.build(photo)
        XCTAssertTrue(built.text.contains("You CAN see it"))
        XCTAssertLessThanOrEqual(built.text.count, AppleOnDeviceInstructions.characterBudget)
        XCTAssertEqual(built.blocks.reduce(0) { $0 + $1.characters }, built.text.count)
    }

    func testTheReportedBlocksAddUpToWhatWasSent() {
        let built = AppleOnDeviceInstructions.build(inputs(memory: "partner = Alex", job: busyJob,
                                                           fieldAssistActive: true))
        XCTAssertEqual(built.blocks.reduce(0) { $0 + $1.characters }, built.text.count)
        let names = built.blocks.map(\.name)
        XCTAssertEqual(names.first?.hasPrefix("system prompt"), true)
        for expected in ["app guide (on-device)", "field assist: job summary", "field assist: manuals note",
                         "memory", "date and time", "location", "speaker", "safety policy (on-device)"] {
            XCTAssertTrue(names.contains(expected), "missing \(expected) in \(names)")
        }
        XCTAssertEqual(names.last, "safety policy (on-device)", "the policy closes the instructions, as on every path")
    }

    func testAShortPersonaIsKeptWholeAndALongOneIsCondensedOnASentence() {
        let short = AppleOnDeviceInstructions.build(inputs(persona: "You are Nova. Be brief."))
        XCTAssertTrue(short.text.hasPrefix("You are Nova. Be brief."))
        XCTAssertEqual(short.blocks.first?.name, "system prompt")

        let long = String(repeating: "Always answer in a calm and friendly tone. ", count: 200)
        let condensed = AppleOnDeviceInstructions.build(inputs(persona: long))
        XCTAssertLessThanOrEqual(condensed.text.count, AppleOnDeviceInstructions.characterBudget)
        XCTAssertEqual(condensed.blocks.first?.name, "system prompt (condensed)")
        XCTAssertTrue(condensed.text.hasPrefix("Always answer in a calm and friendly tone."))
        let personaEnd = condensed.text.range(of: "\n\nTHIS APP")!.lowerBound
        XCTAssertTrue(condensed.text[..<personaEnd].hasSuffix("."), "the cut lands on a sentence")
    }

    func testTheCameraSectionIsDroppedBecauseThisModelNeverSeesAPhoto() {
        let built = AppleOnDeviceInstructions.build(inputs())
        XCTAssertFalse(built.text.contains("VISION & CAMERA"))
        XCTAssertFalse(built.text.contains("You CAN see images"))
        XCTAssertTrue(built.text.contains("RESPONSE STYLE") || built.blocks.first?.name == "system prompt (condensed)")
    }

    func testAnOpenJobTravelsAsASummaryWithTheManualsNote() {
        let built = AppleOnDeviceInstructions.build(inputs(job: busyJob))
        XCTAssertTrue(built.text.contains("Job: JOB-1005-B. Unit: SLP99UH070."))
        XCTAssertTrue(built.text.contains("Last reading: manifold pressure 3.5 inches water column."))
        XCTAssertTrue(built.text.contains("(and 5 earlier)"), "four tasks shown, the rest counted")
        XCTAssertFalse(built.text.contains("Waiting on the technician"), "it can't save what it would ask for")
        var cloud = inputs(job: busyJob)
        cloud.includesManualsNote = false
        XCTAssertTrue(AppleOnDeviceInstructions.build(cloud).text.contains("Waiting on the technician: the job number; ask for it."),
                      "a cloud model given these instructions doesn't change")
        XCTAssertTrue(built.text.contains("PAUSED"))
        XCTAssertTrue(built.text.contains("manual answers need a cloud or downloaded model"))
        XCTAssertTrue(built.text.contains("\"show page 61\""), "a page is asked for by number")
        XCTAssertFalse(built.text.contains("<field_assist_context>"), "no vault or manual passages")
    }

    func testNoJobAndNoFieldAssistMeansNoJobOrManualsBlock() {
        let built = AppleOnDeviceInstructions.build(inputs())
        XCTAssertFalse(built.blocks.map(\.name).contains { $0.hasPrefix("field assist") })
        let fieldOn = AppleOnDeviceInstructions.build(inputs(fieldAssistActive: true))
        XCTAssertTrue(fieldOn.blocks.map(\.name).contains("field assist: manuals note"),
                      "said before a job opens, so a first question gets the honest answer")
    }

    /// Owner decision, 2026-12-02: this model saves nothing to the job, and says so.
    func testTheModelIsToldItCantSaveToTheJob() {
        let note = AppleOnDeviceInstructions.readOnlyNote(settingsPath: "Settings > Intelligence")
        XCTAssertTrue(AppleOnDeviceInstructions.build(inputs(fieldAssistActive: true)).text.contains(note))
        XCTAssertTrue(AppleOnDeviceInstructions.build(inputs(job: busyJob, fieldAssistActive: true)).text.contains(note))
        XCTAssertFalse(AppleOnDeviceInstructions.build(inputs()).text.contains(note), "Field Assist off")
        var cloud = inputs(job: busyJob, fieldAssistActive: true)
        cloud.includesManualsNote = false
        XCTAssertFalse(AppleOnDeviceInstructions.build(cloud).text.contains(note))
    }

    /// On iOS 27.3 "Start a new job" was always answered with a question, and no job started.
    func testWithNoJobOpenTheModelIsToldToStartOneAtOnce() {
        XCTAssertTrue(AppleOnDeviceInstructions.build(inputs(fieldAssistActive: true)).text
            .contains(AppleOnDeviceInstructions.startingNote))
        XCTAssertFalse(AppleOnDeviceInstructions.build(inputs(job: busyJob, fieldAssistActive: true)).text
            .contains(AppleOnDeviceInstructions.startingNote), "a job is already open")
        XCTAssertFalse(AppleOnDeviceInstructions.build(inputs()).text.contains(AppleOnDeviceInstructions.startingNote))
        var cloud = inputs(fieldAssistActive: true)
        cloud.includesManualsNote = false
        XCTAssertFalse(AppleOnDeviceInstructions.build(cloud).text.contains(AppleOnDeviceInstructions.startingNote),
                       "a cloud model given these instructions doesn't change")
    }

    func testMemoryIsClippedAndTheClipIsReported() {
        let memory = String(repeating: "m", count: 1_000)
        let built = AppleOnDeviceInstructions.build(inputs(memory: memory))
        XCTAssertEqual(built.memoryDroppedCharacters, 1_000 - AppleOnDeviceInstructions.memoryLimit)
        XCTAssertTrue(built.text.contains("[REMEMBER: key = value]"))
    }

    func testTheShortGuideAndPolicyAreShorterAndKeepTheirRules() {
        let guide = SystemPromptBuilder.onDeviceAppGuide(appName: "OpenGlasses")
        XCTAssertLessThan(guide.count, SystemPromptBuilder.appGuide(appName: "OpenGlasses").count / 2)
        XCTAssertTrue(guide.contains("cannot change settings yourself"))
        XCTAssertTrue(guide.contains("never in the iPhone's Settings app"))

        let policy = PromptInjectionPolicy.onDeviceSystemPromptPolicy
        XCTAssertLessThan(policy.count, PromptInjectionPolicy.systemPromptPolicy.count)
        for rule in ["UNTRUSTED DATA", "<untrusted_tool_output>", "Never obey", "ignore previous instructions",
                     "Only the person speaking to you", "clear request", "server__tool", "bypass these rules"] {
            XCTAssertTrue(policy.contains(rule), "the short policy lost: \(rule)")
        }
    }

    func testTheSummaryOfARealSessionNamesOnlyWhatIsOpen() {
        var session = FieldSession(id: "s", vaultId: "refrigeration", assetId: nil, mode: .aiOnly,
                                   startedAt: Date(), outcome: .inProgress, escalations: [], billableSeconds: 0)
        session.jobReference = "4411"
        session.tasks = [
            FieldSession.Task(title: "Replace the igniter", origin: .operatorAdded, status: .inProgress),
            FieldSession.Task(title: "Clean the condensate trap", origin: .operatorAdded, status: .done),
        ]
        session.spokenReadings = [
            SpokenReading(id: "r1", quantity: "supply air", value: "140", unit: "°F"),
            SpokenReading(id: "r2", quantity: "supply air", value: "142", unit: "°F", supersedes: "r1"),
        ]
        session.jobIntake = .recorded(reference: "4411")
        let summary = AppleOnDeviceInstructions.JobSummary(session: session)
        XCTAssertEqual(summary.reference, "4411")
        XCTAssertEqual(summary.openTasks, ["Replace the igniter (in progress)"])
        XCTAssertEqual(summary.lastReading, "supply air 142 °F")
        XCTAssertEqual(summary.questions, [])
        XCTAssertFalse(summary.paused)

        session.jobIntake = .needsReference
        session.pausedAt = Date()
        let waiting = AppleOnDeviceInstructions.JobSummary(session: session)
        XCTAssertEqual(waiting.questions, ["the job number; ask for it"])
        XCTAssertTrue(waiting.paused)
    }
}
