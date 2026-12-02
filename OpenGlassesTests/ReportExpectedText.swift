import Foundation

/// What each kind of report has to have, and what it has to leave out, for `ReportFixtures`.
///
/// **Nothing here comes from the report code.** The full reports are what the support report
/// printed for the same fixtures before the report screen replaced it. They were worked out by
/// reading that code before it was removed, then written out here in full. Technical details are
/// what the crash report's technical details, Report a Problem and Export Diagnostics printed.
/// Change a line only when what a report holds is meant to change. The lookup was added to the
/// fixtures after that (Plan NO P4). Its lines were written out by reading the old and new code,
/// which print a lookup the same way.
///
/// Titles aren't here: they were renamed (Plan NO §5), and `ReportFileTests` writes out the new ones.
enum ReportExpectedText {

    struct Full {
        /// What the file says about itself, after its title and the lines every full report has.
        let opening: String
        /// What was asked for, with its AI turns. The next line is blank, then comes *This phone*.
        let asked: String
        let rest: [String]
        /// All of it is in another report, so leaving it out is something a test can see.
        let leavesOut: [[String]]

        var text: String {
            let parts: [String] = [ReportExpectedText.header + opening, asked] + rest
            return parts.joined(separator: "\n")
        }
    }

    /// Each full report, by its name in `ReportFixtures.fullReports`. A crash report has the day of
    /// the crash, in full.
    static let fullReports: [String: Full] = [
        "reply": reply, "conversation": conversation, "day": day, "job": job, "crash": day,
    ]

    private static let reply = Full(
        opening: replyOpening, asked: replyAsked, rest: [phone, crash, events],
        leavesOut: [fromAJob, fromADay, fromALog, fromAConversation, ["Blocked flue at the hall"]])

    private static let conversation = Full(
        opening: conversationOpening, asked: conversationAsked, rest: [phone, crash, events],
        leavesOut: [fromAJob, fromADay, fromALog, fromAReply])

    private static let job = Full(
        opening: dayOrJobOpening, asked: jobAsked, rest: [phone, crash, events, log],
        leavesOut: [fromADay, fromAReply, fromAConversation,
                    ["Blocked flue at the hall", "12 Example Terrace", "It's in the van."]])

    private static let day = Full(
        opening: dayOrJobOpening, asked: jobAsked + "\n" + outsideJobsAsked,
        rest: [phone, crash, events, trail, log], leavesOut: [fromAReply, fromAConversation])

    private static let fromAJob = [
        "Job 90417 — Northbridge plant room", "Northbridge plant room", "Northbridge private manuals", "Vault: ",
        "Started 2027-01-15", "the flue is blocked again", "Rangi Example", "PN-7741-X", "[job]",
    ]
    private static let fromADay = [
        "Activity trail (", "Messaged Aroha Example", "— at 12 Example Terrace", "Outside a job: ",
    ]
    private static let fromALog = ["Debug log (", "debug line two", "Hey Kererū Boilers"]
    private static let fromAReply = ["Reported reply", "Answered by: ", "Nothing else said in the conversation"]
    private static let fromAConversation = ["Conversation: ", "Nothing else said that day"]

    #if AVENKIN_PHONE_ONLY
    private static let variant = "phone-only"
    private static let devices = "this phone"
    private static let buildVariant = "Build variant: phone-only"
    private static let glassesLines: [String] = []
    #else
    private static let variant = "glasses-beta"
    private static let devices = "this phone and the glasses"
    private static let buildVariant = "Build variant: glasses-beta · Glasses: offered by this copy"
    private static let glassesLines = [
        "Glasses: connected, battery 82%", "Glasses display: yes",
        "Glasses video link: not known (no video since the app started)",
    ]
    #endif

    // MARK: - The top

    private static let header = """
        Exported 2027-01-15 08:00 (UTC+00:00)
        From: Moana Example, technician T-5512
        App 2026.12 (809) · 9f9f57e28 · TestFlight · \(variant) · nz.moana.assistant

        """

    private static let replyOpening = """

        One reported AI reply: the question that led to it, as the phone transcribed it, and the \
        assistant's reply. Times are the phone's clock. Nothing else said in the conversation, or \
        that day, is in this file. It can still contain names, addresses and anything else said in \
        the question or the reply: share it only with people who should see it.

        Troubleshooting details are included: for this turn, which model answered, what went with \
        the words (the parts of the instructions by size, manual pages, photos, tools), how long it \
        took and how it ended; \(devices); and the app's event log from a minute before the turn to a \
        minute after it. The words sent to the AI are the transcript lines themselves. Keys and \
        tokens are masked. Recorded web searches include their queries and returned text, including \
        source URLs when returned. \(fieldTools) Long contents are marked as truncated.
        """

    private static let conversationOpening = """

        One conversation: what was said, as the phone transcribed it, and what the assistant \
        replied. Times are the phone's clock. Nothing else said that day is in this file. It can \
        still contain names, addresses and anything else that was said: share it only with people \
        who should see it.

        Troubleshooting details are included: for each AI turn in this conversation, which model \
        answered, what went with the words (the parts of the instructions by size, manual pages, \
        photos, tools), how long it took and how it ended; \(devices); and the app's event log from \
        five minutes before the conversation to five minutes after it. The words sent to the AI are \
        the transcript lines themselves. Keys and tokens are masked. Recorded web searches include \
        their queries and returned text, including source URLs when returned. \(fieldTools) Long \
        contents are marked as truncated.
        """

    private static let dayOrJobOpening = """

        What the technician said, as the phone transcribed it, and what the assistant replied. \
        Times are the phone's clock. This file can contain customer names, addresses and anything \
        else said on site: share it only with people who should see these jobs.

        Troubleshooting details are included: for each AI turn, which model answered, what went \
        with the words (the parts of the instructions by size, manual pages, photos, tools), how \
        long it took and how it ended; each job's own log; \(devices); the app's event log; and the \
        newest lines of its debug log. The words sent to the AI are the transcript lines \
        themselves. Keys and tokens are masked. Recorded web searches include their queries and \
        returned text, including source URLs when returned. \(fieldTools) Long contents are marked \
        as truncated.
        """

    private static let fieldTools = "Rule chains, table lookups and manual lookups include what they were asked and "
        + "what they answered, with the code books' own text (table cells, notes and manual passages) left out."

    // MARK: - What was asked for

    private static let jobAsked = """

        ============================================================
        Job 90417 — Northbridge plant room · Resolved
        Vault: Northbridge private manuals · Vault-only: off
        Started 2027-01-15 07:43 · Ended 07:46
        ------------------------------------------------------------
        07:44  Technician: the flue is blocked again, says Rangi Example
        07:45  · AI turn answered
                 model: custom / moana-bench-model
                 manual pages: Northbridge boiler handbook, page 12
                 tools: moana_invoice_tool (completed), web_search (completed), rule_chain (completed), table_lookup (completed)
                 web search (tool call 2, completed):
                   query:
                     Kererū burner recall
                   returned text:
                     Two burners were recalled in May
                 rule_chain (tool call 3, completed):
                   arguments: where: the Tui Street freezer
                   returned text:
                     Use the larger breaker for Tui Street
                 table_lookup (tool call 4, completed):
                   arguments: table: Kōwhai chiller ratings
                   returned text, with the book's own text left out (41 characters of table cells, notes and passages):
                     Found in row 3, under Full load
        07:45  Assistant: Order PN-7741-X.
        07:45  [job] task started — Fit PN-7741-X
        """

    /// The same conversation under each report's own heading for it.
    private static let outsideJobsAsked = """

        ============================================================
        Outside a job: Blocked flue at the hall
        ------------------------------------------------------------
        \(talk)
        """

    private static let conversationAsked = """

        ============================================================
        Conversation: Blocked flue at the hall
        ------------------------------------------------------------
        \(talk)
        """

    private static let replyAsked = """

        ============================================================
        Reported reply
        Answered by: Custom / moana-bench-model
        ------------------------------------------------------------
        \(talk)
        """

    private static let talk = """
        07:54  Technician: Is the spare at 12 Example Terrace?
        07:55  · AI turn answered
                 model: custom / moana-bench-model
                 manual pages: Northbridge boiler handbook, page 12
                 tools: moana_invoice_tool (completed), web_search (completed), rule_chain (completed), table_lookup (completed)
                 web search (tool call 2, completed):
                   query:
                     Kererū burner recall
                   returned text:
                     Two burners were recalled in May
                 rule_chain (tool call 3, completed):
                   arguments: where: the Tui Street freezer
                   returned text:
                     Use the larger breaker for Tui Street
                 table_lookup (tool call 4, completed):
                   arguments: table: Kōwhai chiller ratings
                   returned text, with the book's own text left out (41 characters of table cells, notes and passages):
                     Found in row 3, under Full load
        07:55  Assistant: It's in the van.
        """

    // MARK: - The phone, and what happened on it

    /// Every line the fixtures' phone has, names included.
    private static let phone = """

        ============================================================
        This phone
        ------------------------------------------------------------
        App: 2026.12 (809)
        Source: 9f9f57e28 when the Xcode project was generated
        Installed from: TestFlight (nz.moana.assistant)
        System: iOS 27.0
        Device: iPhone18,1
        Language: en_NZ
        Phone languages: en-NZ, mi-NZ
        App Store region: NZ
        Mode: direct
        AI model set now: Moana's bench model (Custom (OpenAI-compatible)); each turn above names the model that answered it
        Transcription preference: auto
        Reported by: Moana Example, technician T-5512
        Glasses: connected — Moana's Wayfarers, battery 82%
        Glasses display: yes
        Document languages: 1 documents (1 manuals); by script Latin 1; words only 0
        Document 1: manual · latin · vectors 1/2
        Clinic workbook: Riverside Clinic stock
        Goals: 0 active; activity entries (14 d): 1
        Things to try: 2 of 9
        Job open: Job 90417
        """

    private static let crash = """

        ============================================================
        Crashes the phone recorded (1)
        ------------------------------------------------------------
        A crash the phone recorded (run not identified), dated 07:30:00 — SIGABRT (EXC_CRASH)
          App 2026.12 (809) · iPhone OS 27.0
          Crashed thread, newest frame first (symbolicate on the Mac against the archive):
             0  OpenGlasses  9F8E7D6C-5B4A-3928-1716-151413121110  +0x18000
        """

    private static let events = """

        ============================================================
        App events (6)
        ------------------------------------------------------------
        07:00:00  ── an earlier run of the app ──
        07:00:00  [tools] toolRun event=succeeded tool=moana_invoice_tool
        07:50:00  ── this run of the app ──
        07:50:00  [model] model event=apiError request=northbridge-req-17
        07:55:00  [model] model event=turnStarted model=moana-bench-model
        07:56:40  [tools] toolRun event=succeeded tool=web_search
        """

    private static let trail = """

        ============================================================
        Activity trail (1)
        ------------------------------------------------------------
        07:51:40  Messaged Aroha Example — at 12 Example Terrace
        """

    private static let log = """

        ============================================================
        Debug log (newest 2)
        ------------------------------------------------------------
        [07:59:00] heard Hey Kererū Boilers
        [07:59:30] debug line two
        """

    // MARK: - Technical details

    /// What technical details have, whichever period they cover. `crashOnItsDay` or
    /// `crashWithItsDate` is there too.
    static var technical: [String] { inEveryBuild + glassesLines }

    private static let inEveryBuild: [String] = [
        "Exported 2027-01-15 08:00 (UTC+00:00)",
        "App 2026.12 (809) · 9f9f57e28 · TestFlight · \(variant) · custom",
        "App: 2026.12 (809)",
        "Source: 9f9f57e28 when the Xcode project was generated",
        "Installed from: TestFlight (custom)",
        buildVariant,
        "System: iOS 27.0",
        "Device: iPhone18,1",
        "Language: en_NZ",
        "Phone languages: en-NZ, mi-NZ",
        "App Store region: NZ",
        "Mode: direct",
        "AI model set now: Custom (OpenAI-compatible)",
        "Transcription preference: auto",
        "Document languages: 1 documents (1 manuals); by script Latin 1; words only 0",
        "Goals: 0 active; activity entries (14 d): 1",
        "Things to try: 2 of 9",
        // Report a Problem had these. The self-test already calls a failure with no reason
        // `notRecorded`.
        "FAIL — AI Query (1.2s, unexpectedReply)",
        "FAIL — Text to Speech (0.4s, notRecorded)",
        "PASS — Wake Word (0.1s)",
        "Crashes the phone recorded (1)",
        "  App 2026.12 (809) · iPhone OS 27.0",
        "  Crashed thread, newest frame first (symbolicate on the Mac against the archive):",
        "     0  OpenGlasses  9F8E7D6C-5B4A-3928-1716-151413121110  +0x18000",
        // Both runs, as Export Diagnostics had them.
        "App events (6)",
        "07:00:00  ── an earlier run of the app ──",
        "07:00:00  [tools] toolRun event=succeeded tool=custom",
        "07:50:00  ── this run of the app ──",
        "07:50:00  [model] model event=apiError request=custom",
        "07:55:00  [model] model event=turnStarted model=custom",
        "07:56:40  [tools] toolRun event=succeeded tool=web_search",
    ]

    /// The crash's first line in a crash report, and where a report covers more than one day.
    static let crashOnItsDay = "A crash the phone recorded (run not identified), dated 07:30:00 — SIGABRT (EXC_CRASH)"
    static let crashWithItsDate =
        "A crash the phone recorded (run not identified), dated 2027-01-15 07:30:00 — SIGABRT (EXC_CRASH)"

    /// Beside every planted value. A day's report has each of these.
    static let notInTechnical = [
        "From: ", "Reported by: ", "Clinic workbook: ", "Job open: ", "Document 1: ", "More about this phone",
        "App events with their names", "Activity trail (", "Debug log (", "AI turn answered", "Technician: ",
        "Assistant: ", "Vault: ", "[job]", "Outside a job: ", "Troubleshooting details are included",
    ]
}
