import Foundation

// Plan LW — a trade template: the data a new vault, the prompt kits and the phone's proposal
// builders read for one trade.
//
// **Foundation only, and self-contained with `VaultStarter.swift` and `VaultDrafts.swift`.** The app
// compiles these three files into its own target (`project.base.yml`, `project.phone-only.yml`), as
// it does `VaultPackRules.swift`, so the phone and the portal make the same starter and show the
// same kits. They must not refer to anything else in this package.
//
// A template is data, not code. Every word in it is written for this app: no text is taken from a
// manual, a standard or a code book. A new trade is a new value here, written with someone who
// works in that trade, and tested on real manuals before it ships (Plan LW, Risks).

public struct TradeTemplate: Equatable, Sendable {

    public enum ID: String, CaseIterable, Sendable {
        case hvacR = "hvac_r"
        case electrical
        case it
        case general
    }

    /// How a unit is named in this trade, and what that name looks like.
    public struct Identity: Equatable, Sendable {
        /// What the name is, in words a prompt can use: "the model number on the nameplate".
        public let description: String
        /// What a name looks like, as an anchored regular expression over the token **uppercased**.
        public let pattern: String
    }

    /// The kind of page that should answer a vault-check question. The author picks the page itself.
    public enum PageKind: String, CaseIterable, Sendable {
        case faultCodeTable = "fault_code_table"
        case specifications
        case troubleshooting
        case wiring
        case installation
        case maintenance
        case safety
    }

    /// A starter question for the vault check (`VaultCheck`), and the kind of page that answers it.
    public struct CheckQuestion: Equatable, Sendable {
        public let text: String
        public let answerPage: PageKind
    }

    public let id: ID
    /// The name the author picks the template by: "HVAC-R".
    public let name: String
    /// The vault manifest's `trades`, or nil when the template names none (the technician's or the
    /// organisation's choice then decides the trade tiles).
    public let trades: [String]?
    /// What a prompt says the manual is about: "heating, cooling or refrigeration equipment".
    public let subject: String
    public let identity: Identity
    /// What a fault code looks like, as an anchored regular expression over the token uppercased.
    public let codePattern: String
    /// The same, in words a prompt can use.
    public let codeDescription: String
    /// The manifest's `prompt_rules`. Always carries the *fabricate* and *cite* themes
    /// (`VaultPackRules.requiredRuleThemes`).
    public let promptRules: [String]
    /// The starter `safety.md`, which the author edits to their own site rules.
    public let safetyStarter: String
    /// The `##` headings of the starter `symptoms.md`, in the words technicians use. Never a model
    /// number: a heading with one reads as a model (`VaultModelIndex`).
    public let symptomHeadings: [String]
    /// The `##` topic headings of the starter `fault-codes.md`.
    public let faultCodeSections: [String]
    public let checkQuestions: [CheckQuestion]
    /// The words this trade's tables print and its technicians say (Plan MV). A vault adds its own
    /// in `facts.json`, and neither it nor a company changes what one of these means. A trade with
    /// none of its own uses `.general`, which names no quantity or condition.
    public let factWords: FactWords

    /// Whether `token` looks like a fault code in this trade.
    public func isCode(_ token: String) -> Bool { Self.matches(token, codePattern) }

    /// Whether `token` looks like a unit's name in this trade.
    public func isIdentity(_ token: String) -> Bool { Self.matches(token, identity.pattern) }

    static func matches(_ token: String, _ pattern: String) -> Bool {
        let upper = token.trimmingCharacters(in: .whitespaces).uppercased()
        guard !upper.isEmpty else { return false }
        return upper.range(of: pattern, options: .regularExpression) != nil
    }

    /// In the order they are offered. General is last: it is for a trade that isn't listed.
    public static let all: [TradeTemplate] = [.hvacR, .electrical, .it, .general]

    public static func template(id: ID) -> TradeTemplate {
        switch id {
        case .hvacR: return .hvacR
        case .electrical: return .electrical
        case .it: return .it
        case .general: return .general
        }
    }

    /// How every starter `safety.md` begins. It says what the reminders are, and never that anyone
    /// has reviewed them.
    static let safetyIntroduction = """
        # Safety

        These are general reminders. They don't replace your site rules, your training or the law where you work. Edit them to match your own site rules. The assistant repeats them before risky steps.

        """

    // MARK: - HVAC-R

    public static let hvacR = TradeTemplate(
        id: .hvacR,
        name: "HVAC-R",
        trades: ["refrigeration_hvac"],
        subject: "heating, cooling or refrigeration equipment",
        identity: Identity(
            description: "the model number on the unit's nameplate: letters and digits, at least two digits, sometimes with dashes",
            pattern: #"^(?=(?:[^0-9]*[0-9]){2})(?=.*[A-Z])[A-Z0-9][A-Z0-9-]{3,23}$"#),
        codePattern: #"^(?:[A-Z]{1,2}-?[0-9]{1,2}|[0-9]{1,2})$"#,
        codeDescription: "one or two letters and one or two digits, or a number of one or two digits, as the controller's display shows it",
        promptRules: [
            "Never fabricate a fault code, a model, a setting, a refrigerant value or a procedure.",
            "Use only the vault contents, the retrieved manual passages and the technician's stated observations.",
            "Cite the manual and page on every factual claim.",
            "If the manuals do not cover the question, say so plainly rather than guessing.",
            "Identify the exact model first, then use only the manuals listed for it in models.md; a passage written for another model is not evidence.",
            "For a symptom in symptoms.md that applies to the unit, give its checks one at a time, in order, each with its manual and page, and say the order is this vault's, not the manufacturer's.",
            "Before any step that opens an electrical panel or the refrigerant circuit, remind the technician of the matching steps in safety.md."
        ],
        safetyStarter: safetyIntroduction + """

        ## Electrical
        - Isolate the supply, lock it off and prove it dead with a tester you have checked on a known source.
        - Treat capacitors as live until they are discharged.

        ## Refrigerant circuit
        - Wear eye and hand protection when connecting gauges or opening the circuit.
        - Recover the charge before opening the circuit. Never vent it.
        - With a flammable refrigerant, ventilate the area and keep ignition sources away.

        ## Heat and moving parts
        - Let hot lines and the compressor cool before touching them.
        - Keep hands clear of fans until they have stopped and the supply is off.

        """,
        symptomHeadings: ["Not cooling", "Not heating", "Runs all the time", "Will not start", "Ice on the coil",
                          "Water leaking", "Noisy"],
        faultCodeSections: ["Controller fault codes"],
        checkQuestions: [
            CheckQuestion(text: "What does the flashing fault light on the controller mean?", answerPage: .faultCodeTable),
            CheckQuestion(text: "Which refrigerant does this unit use, and how much is the factory charge?", answerPage: .specifications),
            CheckQuestion(text: "What superheat or subcooling should I charge to?", answerPage: .installation),
            CheckQuestion(text: "How do I test the outdoor fan motor?", answerPage: .troubleshooting),
            CheckQuestion(text: "What size of breaker or fuse does the unit need?", answerPage: .specifications),
            CheckQuestion(text: "How is the thermostat wired to the unit?", answerPage: .wiring),
            CheckQuestion(text: "How often should the filters be changed?", answerPage: .maintenance),
            CheckQuestion(text: "What clearance does the outdoor unit need around it?", answerPage: .installation)
        ],
        factWords: .hvacR)

    // MARK: - Electrical

    public static let electrical = TradeTemplate(
        id: .electrical,
        name: "Electrical",
        trades: ["electrical"],
        subject: "electrical equipment",
        identity: Identity(
            description: "the model or catalogue number on the equipment's nameplate: letters and digits, sometimes with dashes, and never a rating such as a voltage or a current",
            // A rating is digits and a unit, which would otherwise read as a model.
            pattern: #"^(?![0-9-]+(?:V|VAC|VDC|KV|A|MA|KA|W|KW|MW|VA|KVA|KVAR|KWH|AH|HZ|KHZ|MM|MM2|AWG|KCMIL|HP|RPM|PH|P)$)(?=.*[0-9])(?=.*[A-Z])[A-Z0-9][A-Z0-9-]{3,23}$"#),
        codePattern: #"^(?:[A-Z]{1,2}-?[0-9]{1,4}|[0-9]{1,4})$"#,
        codeDescription: "one or two letters and up to four digits, or a number of up to four digits, as the equipment's display or indicator shows it",
        promptRules: [
            "Never fabricate a rating, a conductor size, a table value, a device setting, a code rule, a fault code, a model or a procedure.",
            "Use only the vault contents, the retrieved passages of the manuals and books in this vault, and the technician's stated observations.",
            "Cite the manual or book and its page on every factual claim; a value from a table also names its table, row and column.",
            "If the manuals and books do not give a rating, a size, a setting or a limit, say so plainly rather than guessing, and say to check the printed source or escalate.",
            "Identify the exact model first, then use only the manuals listed for it in models.md; a passage written for another model is not evidence.",
            "For a symptom in symptoms.md that applies to the unit, give its checks one at a time, in order, each with its manual and page, and say the order is this vault's, not the manufacturer's.",
            "Before any step that opens a panel or an enclosure, remind the technician of the matching steps in safety.md. Never talk anyone through work on live parts."
        ],
        safetyStarter: safetyIntroduction + """

        ## Before opening a panel or an enclosure
        - Treat every conductor as live until you have proved it dead.
        - Isolate the supply at its source, then lock it off and tag it as your site requires. Keep your own key.
        - Check your tester on a known live source, test every conductor you will touch against the others and against earth or ground, then check the tester on the known source again.
        - Look for a second supply: a generator, a solar or battery inverter, a backup supply, a shared neutral, or a capacitor that holds a charge.

        ## While working
        - Don't work on or near live parts unless your site's procedure allows that task and you are trained, authorised and equipped for it. If in doubt, stop and escalate.
        - Wear the protection and keep the distances your site and the law require for the task. These reminders don't give them.
        - Read ratings, sizes and settings from the nameplate, the drawing or the loaded book, never from memory.

        ## Before restoring the supply
        - Remove tools and test equipment, refit every cover, and tell everyone the work affects.
        - Remove locks and tags only as your site requires.

        """,
        symptomHeadings: ["No power", "Part of the circuit has no power", "Protective device trips", "Hot or smells of burning",
                          "Lights flicker or dim", "Will not start or switch", "Buzzing or arcing sound"],
        faultCodeSections: ["Fault and alarm codes"],
        checkQuestions: [
            CheckQuestion(text: "What does the alarm or trip indicator on the unit mean?", answerPage: .faultCodeTable),
            CheckQuestion(text: "What are the unit's voltage and current ratings?", answerPage: .specifications),
            CheckQuestion(text: "How is the unit wired to its supply and load?", answerPage: .wiring),
            CheckQuestion(text: "What tightening torque do the terminals need?", answerPage: .installation),
            CheckQuestion(text: "What should be checked when the unit trips again after a reset?", answerPage: .troubleshooting),
            CheckQuestion(text: "What routine inspection does the manual list, and how often?", answerPage: .maintenance),
            CheckQuestion(text: "What must be isolated before the cover comes off?", answerPage: .safety)
        ],
        factWords: .general)

    // MARK: - IT

    public static let it = TradeTemplate(
        id: .it,
        name: "IT",
        trades: nil,
        subject: "IT or network equipment",
        identity: Identity(
            description: "the model number on the equipment's label or its admin page: letters and digits, sometimes with dashes, and never a serial number, an address or a hexadecimal error code",
            // A hexadecimal error code has letters and digits too.
            pattern: #"^(?!0X[0-9A-F]+$)(?=.*[0-9])(?=.*[A-Z])[A-Z0-9][A-Z0-9-]{3,23}$"#),
        codePattern: #"^(?:0X[0-9A-F]{1,8}|[A-Z]{1,2}-?[0-9]{1,4}|[0-9]{1,4})$"#,
        codeDescription: "a hexadecimal number starting with 0x, one or two letters and up to four digits, or a number of up to four digits, as the equipment shows it",
        promptRules: [
            "Never fabricate an error code, a model, a command, a setting, a port, a firmware version or a procedure.",
            "Use only the vault contents, the retrieved manual passages and the technician's stated observations.",
            "Cite the manual and page on every factual claim.",
            "If the manuals do not cover the question, say so plainly rather than guessing.",
            "Identify the exact model first, then use only the manuals listed for it in models.md; a passage written for another model is not evidence.",
            "For a symptom in symptoms.md that applies to the unit, give its checks one at a time, in order, each with its manual and page, and say the order is this vault's, not the manufacturer's.",
            "Never ask for, repeat or record a password, a key or any other secret.",
            "Before any step that can cut a service, lose data or open the equipment, remind the technician of the matching steps in safety.md, and ask whether the change is approved and can be undone."
        ],
        safetyStarter: safetyIntroduction + """

        ## Before a change
        - Confirm the change is approved, and that you are in its agreed window, before a restart, a failover, a firmware update or unplugging a cable in use.
        - Know how to undo the change, check there is a backup that can be restored, and have a way in that doesn't depend on the equipment you are changing.
        - If the change could cut a service outside its window, stop and escalate.

        ## Power
        - Treat power feeds as live. Equipment can have more than one, and a backup supply can stay live when it is unplugged.
        - Leave fixed wiring and power distribution to someone qualified to work on it.
        - Keep to the load limits of the circuit and the power strip. Never plug one power strip into another.

        ## Equipment
        - Ground yourself before touching cards, memory or drives, and keep parts in antistatic bags until they are fitted.
        - Extend one heavy unit at a time from a rack, with its stabiliser out, and get help to lift.
        - Never look into a fibre or a laser port. It can be live when nothing shows.

        ## Information
        - Don't read out, photograph or record passwords, keys or other people's information.

        """,
        symptomHeadings: ["No power or won't start", "No network connection", "Slow or drops out", "Can't sign in",
                          "Shows an error or a warning light", "Overheating or noisy fan", "Won't print or scan"],
        faultCodeSections: ["Error codes and indicator lights"],
        checkQuestions: [
            CheckQuestion(text: "What do the status lights on the front panel mean?", answerPage: .faultCodeTable),
            CheckQuestion(text: "What power supply does the unit need?", answerPage: .specifications),
            CheckQuestion(text: "How is the unit mounted and cabled?", answerPage: .installation),
            CheckQuestion(text: "How do I restart the unit safely?", answerPage: .troubleshooting),
            CheckQuestion(text: "How are the ports laid out and wired?", answerPage: .wiring),
            CheckQuestion(text: "How is the firmware updated?", answerPage: .maintenance),
            CheckQuestion(text: "Which warnings apply before the cover comes off?", answerPage: .safety)
        ],
        factWords: .general)

    // MARK: - General

    public static let general = TradeTemplate(
        id: .general,
        name: "General",
        trades: nil,
        subject: "equipment",
        identity: Identity(
            description: "the model or part number on the unit's plate or label: letters and digits, sometimes with dashes",
            pattern: #"^(?=.*[0-9])(?=.*[A-Z])[A-Z0-9][A-Z0-9-]{3,23}$"#),
        codePattern: #"^(?:[A-Z]{1,2}-?[0-9]{1,4}|[0-9]{1,4}|[0-9]{1,3}[A-Z])$"#,
        codeDescription: "a short mix of letters and digits, as the unit's display or indicator shows it",
        promptRules: [
            "Never fabricate a fault code, a model, a rating, a setting or a procedure.",
            "Use only the vault contents, the retrieved manual passages and the technician's stated observations.",
            "Cite the manual and page on every factual claim.",
            "If the manuals do not cover the question, say so plainly rather than guessing.",
            "Identify the exact model first, then use only the manuals listed for it in models.md; a passage written for another model is not evidence.",
            "For a symptom in symptoms.md that applies to the unit, give its checks one at a time, in order, each with its manual and page, and say the order is this vault's, not the manufacturer's.",
            "Before any step that opens the unit or removes a guard, remind the technician of the matching steps in safety.md."
        ],
        safetyStarter: safetyIntroduction + """

        ## Before opening the unit
        - Isolate every energy source (electrical, pressure, stored spring or hydraulic energy) and lock it off.
        - Prove the supply dead with a tester you have checked on a known source.

        ## While working
        - Wear the protection your site requires for the task.
        - Keep guards in place until the unit has stopped and is isolated.

        """,
        symptomHeadings: ["Will not start", "Stops during use", "Shows a fault code", "Noisy or vibrating", "Leaking",
                          "Runs but does not do its job"],
        faultCodeSections: ["Fault codes"],
        checkQuestions: [
            CheckQuestion(text: "What does it mean when the fault light flashes?", answerPage: .faultCodeTable),
            CheckQuestion(text: "What are the unit's electrical ratings?", answerPage: .specifications),
            CheckQuestion(text: "How do I reset the unit after a fault?", answerPage: .troubleshooting),
            CheckQuestion(text: "What routine maintenance does the manual list, and how often?", answerPage: .maintenance),
            CheckQuestion(text: "What must be isolated before servicing the unit?", answerPage: .safety),
            CheckQuestion(text: "How is the unit connected to the supply?", answerPage: .wiring)
        ],
        factWords: .general)
}

// MARK: - Fact words (Plan MV)

extension TradeTemplate {

    /// The words a manual's tables are read by and a technician's question is matched with. Every
    /// phrase is matched word for word, the longest first, whatever its case; a plural reads as its
    /// singular. Nothing here is a value, and nothing names a manufacturer or a model.
    public struct FactWords: Equatable, Sendable {

        /// Something a table gives a value of.
        public struct Quantity: Equatable, Sendable {
            /// How it is said: "manifold pressure".
            public let name: String
            /// What else a heading or a technician calls it. Only words that mean this in every
            /// vault of the trade.
            public let phrases: [String]
        }

        /// Something a value depends on ("firing rate") and what it can be.
        public struct Condition: Equatable, Sendable {

            public struct Value: Equatable, Sendable {
                /// How it is said: "low fire".
                public let name: String
                /// Words that mean it wherever they are read or said.
                public let phrases: [String]
                /// Words that mean it only as a row or a cell under one of the condition's own
                /// `headings`, or as a whole answer to "which?": "low" is low fire under "Firing
                /// rate", and nothing at all in a sentence.
                public let keyedWords: [String]
            }

            public let name: String
            /// The headings that name it over a column of its values.
            public let headings: [String]
            public let values: [Value]
        }

        /// A unit as tables print it, and how it is said.
        public struct Unit: Equatable, Sendable {
            /// The usual printed form: "in. w.c.".
            public let written: String
            public let one: String
            public let many: String
            /// Printed forms that are this unit wherever they are, matched by exact case.
            public let spellings: [String]
            /// Forms that are this unit only straight after a number ("41 s").
            public let afterNumber: [String]
            /// Single letters, read only after a number in a table cell, or alone in a heading's
            /// brackets ("(A)"). In a sentence they are too often something else.
            public let cellOnly: [String]
            /// How a technician asks for it.
            public let said: [String]
        }

        /// A part of the equipment, and what it is also called ("the board").
        public struct Term: Equatable, Sendable {
            public let name: String
            public let phrases: [String]
        }

        /// A hazard, the words that mean a question or a value touches it, and that a safety
        /// section's heading names it by.
        public struct Hazard: Equatable, Sendable {
            public let name: String
            public let phrases: [String]
            /// Every card of its safety sections goes with what touches it, not only the closest.
            public let bringsEveryCard: Bool

            init(name: String, phrases: [String], bringsEveryCard: Bool = false) {
                self.name = name
                self.phrases = phrases
                self.bringsEveryCard = bringsEveryCard
            }
        }

        public let quantities: [Quantity]
        public let conditions: [Condition]
        public let units: [Unit]
        public let terms: [Term]
        public let hazards: [Hazard]
        /// Phrases that hold one of the words above and mean something else, or mean something
        /// only a vault can say: "manifold gauge", "low side". They are never read as the word in
        /// them. A vault may give one a meaning; a company may not.
        public let heldPhrases: [String]
        /// Column headings whose cells name the models a row is for.
        public let modelHeadings: [String]
        /// Column headings whose cells are codes.
        public let codeHeadings: [String]
        /// Column headings that name nothing: the value's name is the row's or the table's.
        public let plainHeadings: [String]
    }
}

extension TradeTemplate.FactWords {

    private typealias Words = TradeTemplate.FactWords

    private static let commonModelHeadings: [String] = ["model", "model number", "unit", "unit model", "fits",
                                                        "fits models"]
    private static let commonCodeHeadings: [String] = ["code", "fault code", "error code", "diagnostic code",
                                                       "alarm code", "display"]
    private static let commonPlainHeadings: [String] = ["value", "code", "setting", "result"]

    public static let hvacR = TradeTemplate.FactWords(
        quantities: hvacQuantities, conditions: hvacConditions, units: commonUnits, terms: hvacTerms,
        hazards: hvacHazards, heldPhrases: hvacHeldPhrases, modelHeadings: commonModelHeadings,
        codeHeadings: commonCodeHeadings, plainHeadings: commonPlainHeadings)

    public static let general = TradeTemplate.FactWords(
        quantities: [], conditions: [], units: commonUnits, terms: [], hazards: generalHazards, heldPhrases: [],
        modelHeadings: commonModelHeadings, codeHeadings: commonCodeHeadings, plainHeadings: commonPlainHeadings)

    // MARK: HVAC-R

    private static let hvacQuantities: [Words.Quantity] = [
        Words.Quantity(name: "manifold pressure",
                       phrases: ["manifold", "manifold gas pressure", "gas manifold pressure", "gas valve outlet",
                                 "gas valve outlet pressure"]),
        Words.Quantity(name: "line pressure",
                       phrases: ["gas line pressure", "gas supply pressure", "gas supply line pressure",
                                 "gas inlet pressure", "gas valve inlet pressure"]),
        Words.Quantity(name: "meter clocking time", phrases: ["meter clocking"]),
        Words.Quantity(name: "carbon dioxide", phrases: ["co2", "co 2"]),
        Words.Quantity(name: "carbon monoxide", phrases: ["co"]),
        Words.Quantity(name: "flame signal", phrases: ["flame current", "flame sense current"]),
        Words.Quantity(name: "temperature rise", phrases: ["temp rise"]),
        Words.Quantity(name: "external static pressure", phrases: ["total external static pressure"]),
        Words.Quantity(name: "suction pressure", phrases: []),
        Words.Quantity(name: "discharge pressure", phrases: []),
        Words.Quantity(name: "superheat", phrases: []),
        Words.Quantity(name: "subcooling", phrases: [])
    ]

    private static let lowFire = Words.Condition.Value(name: "low fire", phrases: ["low firing rate"], keyedWords: ["low"])
    private static let highFire = Words.Condition.Value(name: "high fire", phrases: ["high firing rate"],
                                                        keyedWords: ["high"])
    private static let naturalGas = Words.Condition.Value(name: "natural gas", phrases: ["natural", "nat gas"],
                                                          keyedWords: [])
    private static let lpGas = Words.Condition.Value(name: "LP", phrases: ["lp gas", "propane", "lp propane"],
                                                     keyedWords: [])
    private static let oneFootDial = Words.Condition.Value(
        name: "1 cubic foot dial", phrases: ["1 cu ft dial", "one cubic foot dial"], keyedWords: [])
    private static let twoFootDial = Words.Condition.Value(
        name: "2 cubic foot dial", phrases: ["2 cu ft dial", "two cubic foot dial"], keyedWords: [])

    private static let hvacConditions: [Words.Condition] = [
        Words.Condition(name: "firing rate", headings: ["firing rate", "firing", "fire"], values: [lowFire, highFire]),
        Words.Condition(name: "fuel", headings: ["fuel", "fuel type", "gas", "gas type"], values: [naturalGas, lpGas]),
        Words.Condition(name: "meter dial", headings: ["dial", "meter dial"], values: [oneFootDial, twoFootDial])
    ]

    private static let hvacTerms: [Words.Term] = [
        Words.Term(name: "integrated control", phrases: ["the board", "control board", "circuit board"]),
        Words.Term(name: "inducer", phrases: ["inducer motor", "draft motor", "draft inducer"]),
        Words.Term(name: "flame sensor", phrases: ["flame rod"])
    ]

    private static let hvacHeldPhrases: [String] = [
        "low side", "high side", "first stage", "second stage",
        "manifold gauge", "manifold set", "gauge manifold",
        "natural draft", "natural draught", "natural vent", "natural ventilation", "natural convection",
        "suction line pressure", "liquid line pressure", "discharge line pressure"
    ]

    private static let gasHazard = Words.Hazard(
        name: "gas", phrases: ["gas", "manifold", "burner", "propane", "lp", "combustion", "flame", "ignition",
                               "ignitor", "igniter"], bringsEveryCard: true)
    private static let electricalHazard = Words.Hazard(
        name: "electrical", phrases: ["electrical", "electric", "power", "voltage", "volt", "volt AC", "volt DC", "vac",
                                      "vdc", "panel", "disconnect", "capacitor", "wiring", "control board"])
    private static let refrigerantHazard = Words.Hazard(
        name: "refrigerant", phrases: ["refrigerant", "suction", "discharge pressure", "head pressure", "superheat",
                                       "subcooling"])

    private static let hvacHazards: [Words.Hazard] = [gasHazard, electricalHazard, refrigerantHazard]

    // MARK: Every trade

    private static let generalHazards: [Words.Hazard] = [
        Words.Hazard(name: "electrical", phrases: ["electrical", "electric", "power", "voltage", "volt", "panel",
                                                   "disconnect", "wiring"]),
        Words.Hazard(name: "gas", phrases: ["gas", "burner", "propane"], bringsEveryCard: true),
        Words.Hazard(name: "pressure", phrases: ["pressure", "hydraulic", "spring", "stored energy"])
    ]

    private static func unit(_ written: String, _ one: String, _ many: String, spellings: [String] = [],
                             afterNumber: [String] = [], cellOnly: [String] = [], said: [String] = []) -> Words.Unit {
        Words.Unit(written: written, one: one, many: many, spellings: spellings, afterNumber: afterNumber,
                   cellOnly: cellOnly, said: said)
    }

    private static let commonUnits: [Words.Unit] = pressureUnits + electricalUnits + otherUnits + shortUnits

    private static let pressureUnits: [Words.Unit] = [
        unit("in. w.c.", "inch of water column", "inches of water column",
             spellings: ["in. w.c.", "in. wc", "in.w.c.", "in w.c.", "in wc", "in. WC", "in WC", "inWC", "inwc"],
             said: ["inches of water", "inches of water column"]),
        unit("in. w.g.", "inch of water gauge", "inches of water gauge",
             spellings: ["in. w.g.", "in. wg", "in.w.g.", "in w.g.", "in wg", "in. WG", "in WG", "inWG", "inwg"],
             said: ["inches of water gauge"]),
        unit("psig", "psi gauge", "psi gauge", spellings: ["psig", "PSIG"], said: ["psig", "psi gauge"]),
        unit("psia", "psi absolute", "psi absolute", spellings: ["psia", "PSIA"], said: ["psia", "psi absolute"]),
        unit("psi", "psi", "psi", spellings: ["psi", "PSI"], said: ["psi"]),
        unit("kPa", "kilopascal", "kilopascals", spellings: ["kPa"], said: ["kilopascals", "kpa"]),
        unit("mbar", "millibar", "millibars", spellings: ["mbar"], said: ["millibars", "mbar"]),
        unit("bar", "bar", "bar", afterNumber: ["bar"], said: ["bar"])
    ]

    private static let electricalUnits: [Words.Unit] = [
        unit("VAC", "volt AC", "volts AC", spellings: ["VAC", "Vac", "V AC"], said: ["volts ac"]),
        unit("VDC", "volt DC", "volts DC", spellings: ["VDC", "Vdc", "V DC"], said: ["volts dc"]),
        unit("V", "volt", "volts", afterNumber: ["V", "volt", "volts"], said: ["volts"]),
        unit("mV", "millivolt", "millivolts", spellings: ["mV"], said: ["millivolts"]),
        unit("A", "amp", "amps", afterNumber: ["amp", "amps"], cellOnly: ["A"], said: ["amps"]),
        unit("mA", "milliamp", "milliamps", spellings: ["mA"], said: ["milliamps"]),
        unit("\u{00B5}A", "microamp", "microamps", spellings: ["\u{00B5}A", "\u{03BC}A"], said: ["microamps"]),
        unit("\u{03A9}", "ohm", "ohms", spellings: ["\u{03A9}", "\u{2126}"], afterNumber: ["ohm", "ohms"],
             said: ["ohms"]),
        unit("\u{00B5}F", "microfarad", "microfarads", spellings: ["\u{00B5}F", "\u{03BC}F", "MFD", "mfd"],
             said: ["microfarads"]),
        unit("Hz", "hertz", "hertz", spellings: ["Hz"], said: ["hertz"]),
        unit("kW", "kilowatt", "kilowatts", spellings: ["kW"], said: ["kilowatts"]),
        unit("W", "watt", "watts", afterNumber: ["watt", "watts"], cellOnly: ["W"], said: ["watts"])
    ]

    private static let otherUnits: [Words.Unit] = [
        unit("\u{00B0}F", "degree Fahrenheit", "degrees Fahrenheit", spellings: ["\u{00B0}F", "\u{2109}"],
             said: ["degrees fahrenheit", "fahrenheit"]),
        unit("\u{00B0}C", "degree Celsius", "degrees Celsius", spellings: ["\u{00B0}C", "\u{2103}"],
             said: ["degrees celsius", "celsius"]),
        unit("%", "percent", "percent", spellings: ["%"], said: ["percent"]),
        unit("ppm", "part per million", "parts per million", spellings: ["ppm", "PPM"],
             said: ["parts per million", "ppm"]),
        unit("cfm", "cubic foot per minute", "cubic feet per minute", spellings: ["cfm", "CFM"],
             said: ["cfm", "cubic feet per minute"]),
        unit("rpm", "revolution per minute", "revolutions per minute", spellings: ["rpm", "RPM"],
             said: ["rpm", "revolutions per minute"]),
        unit("Btuh", "Btu per hour", "Btu per hour", spellings: ["Btuh", "BTUH", "Btu/h", "BTU/h", "Btu/hr", "BTU/hr"],
             said: ["btu per hour", "btuh"])
    ]

    private static let shortUnits: [Words.Unit] = [
        unit("s", "second", "seconds", afterNumber: ["s", "sec", "secs", "second", "seconds"], said: ["seconds"]),
        unit("min", "minute", "minutes", afterNumber: ["min", "mins", "minute", "minutes"], said: ["minutes"]),
        unit("h", "hour", "hours", afterNumber: ["hr", "hrs", "hour", "hours"], said: ["hours"]),
        unit("ft", "foot", "feet", afterNumber: ["ft", "foot", "feet"], said: ["feet"]),
        unit("in.", "inch", "inches", afterNumber: ["in.", "inch", "inches"]),
        unit("mm", "millimeter", "millimeters", afterNumber: ["mm"], said: ["millimeters"]),
        unit("cm", "centimeter", "centimeters", afterNumber: ["cm"], said: ["centimeters"]),
        unit("lb", "pound", "pounds", afterNumber: ["lb", "lbs"], said: ["pounds"]),
        unit("oz", "ounce", "ounces", afterNumber: ["oz"], said: ["ounces"]),
        unit("kg", "kilogram", "kilograms", afterNumber: ["kg"], said: ["kilograms"])
    ]
}
