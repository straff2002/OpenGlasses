import Foundation

/// Plan NT P2: the one multiple-choice question a procedure can end with when it is practised.
///
/// Written by the procedure's author and graded against the choice they named: no model reads it.
/// It is asked only in a practice run (`PracticeRun`). A procedure run on a job never asks it, and
/// the job's record never mentions it. Its options are a `choice` answer's options, with the same
/// spoken alternatives.
///
/// Missing fields decode as empty, so the validator can name them and a mistake here never costs
/// the vault the whole procedure.
struct KnowledgeCheck: Codable, Equatable {
    let question: String
    let options: [StepAnswer.Option]
    /// The id of the right option.
    let answer: String
    /// Why it is right, shown once it is chosen.
    let explanation: String
    /// Shown after a wrong choice. It should point the learner back, not give the answer.
    let hint: String?
    /// The step that teaches it, offered after a wrong choice.
    let revisitStep: String?

    enum CodingKeys: String, CodingKey {
        case question, options, answer, explanation, hint
        case revisitStep = "revisit_step"
    }

    /// Two to four, so every option is a button on the lens.
    static let optionCount = 2...4

    init(question: String, options: [StepAnswer.Option], answer: String, explanation: String,
         hint: String? = nil, revisitStep: String? = nil) {
        self.question = question
        self.options = options
        self.answer = answer
        self.explanation = explanation
        self.hint = hint
        self.revisitStep = revisitStep
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        question = try c.decodeIfPresent(String.self, forKey: .question) ?? ""
        options = try c.decodeIfPresent([StepAnswer.Option].self, forKey: .options) ?? []
        answer = try c.decodeIfPresent(String.self, forKey: .answer) ?? ""
        explanation = try c.decodeIfPresent(String.self, forKey: .explanation) ?? ""
        hint = try c.decodeIfPresent(String.self, forKey: .hint)
        revisitStep = try c.decodeIfPresent(String.self, forKey: .revisitStep)
    }

    /// What is wrong with the question as written, for the importer. Empty when it can be asked.
    func issues(stepIds: Set<String>) -> [String] {
        func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var found: [String] = []
        if blank(question) { found.append("the knowledge_check has no question") }
        if !Self.optionCount.contains(options.count) {
            found.append("the knowledge_check has \(options.count) options; use 2 to 4")
        }
        if Set(options.map(\.id)).count != options.count { found.append("the knowledge_check repeats an option id") }
        if options.contains(where: { blank($0.id) || blank($0.label) }) {
            found.append("a knowledge_check option has no id or no label")
        }
        if !options.contains(where: { $0.id == answer }) {
            found.append("the knowledge_check's answer '\(answer)' is not one of its options")
        }
        if blank(explanation) { found.append("the knowledge_check has no explanation") }
        if let revisitStep, !stepIds.contains(revisitStep) {
            found.append("the knowledge_check revisits step '\(revisitStep)', which doesn't exist")
        }
        return found
    }
}

extension Procedure {
    /// The question, when it can be asked as written. A vault copied in by hand skips the
    /// importer's checks, so a practice run asks this rather than reading `knowledgeCheck`.
    var askableCheck: KnowledgeCheck? {
        guard let knowledgeCheck, knowledgeCheck.issues(stepIds: Set(steps.map(\.id))).isEmpty else { return nil }
        return knowledgeCheck
    }
}
