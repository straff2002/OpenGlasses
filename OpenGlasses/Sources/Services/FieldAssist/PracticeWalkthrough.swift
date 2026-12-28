import Foundation

/// Plan NT P2: the practice walkthrough the app brings itself. The pump and its label are invented.
enum PracticeWalkthrough {
    static var readingALabel: Procedure {
        Procedure(id: "practice_reading_a_label",
                  title: String(localized: "Reading an equipment label"),
                  version: "1.0.0",
                  description: String(localized: "Find the numbers that matter on a made-up pump's label."),
                  steps: steps, knowledgeCheck: check)
    }

    private static var steps: [Procedure.Step] {
        let find = Procedure.Step(
            id: "find_label",
            title: String(localized: "Find the label"),
            instruction: String(localized: "Picture a small pump, the Northfell PX-20. Its label is on the side of the motor. On real equipment, find the label before you touch anything else."),
            defaultNext: "read_model")
        let model = Procedure.Step(
            id: "read_model",
            title: String(localized: "Read the model"),
            instruction: String(localized: "The top line says MODEL PX-20-B. The model says which design it is, so it picks the manual and the parts list. Read every letter: PX-20-A is a different pump."),
            defaultNext: "read_serial")
        let serial = Procedure.Step(
            id: "read_serial",
            title: String(localized: "Read the serial number"),
            instruction: String(localized: "The next line says SERIAL 0047316. No other pump has this number. It says which one you are standing at, not which design it is."),
            defaultNext: "read_ratings")
        let ratings = Procedure.Step(
            id: "read_ratings",
            title: String(localized: "Read the ratings"),
            instruction: String(localized: "The last line says 230 V, 50 Hz, 6.2 A. Those are the voltage, the frequency and the rated current. The letter after each number says which is which."),
            terminal: true)
        return [find, model, serial, ratings]
    }

    private static var check: KnowledgeCheck {
        KnowledgeCheck(
            question: String(localized: "The label says MODEL PX-20-B, SERIAL 0047316, 230 V, 50 Hz, 6.2 A. What is the rated current?"),
            options: [.init(id: "voltage", label: "230 V"), .init(id: "current", label: "6.2 A"),
                      .init(id: "frequency", label: "50 Hz")],
            answer: "current",
            explanation: String(localized: "A stands for amps, the unit of current. V is voltage and Hz is frequency."),
            hint: String(localized: "Look at the letter after the number. Which one is a unit of current?"),
            revisitStep: "read_ratings")
    }
}
