import XCTest
@testable import OpenGlasses

/// Plan MQ P2 — the chat bridge with a vocabulary behind it, as on a phone.
///
/// `LlamaToolChatTests` renders and parses through templates from source, which have no vocabulary.
/// A loaded model has one, and llama.cpp v1.3.0 treats the two differently: with a vocabulary, the
/// Gemma 4 and Qwen 3.5 parsers look for the call markers by token id, and their grammar runs from
/// the first token of the reply. Both broke in the move to v1.3.0 and only the second was visible
/// without a model. These load a tiny model written here: one layer, zero weights, and a fixed score
/// for every token, so what it "wants" to say never changes and only the grammar can correct it.
final class LlamaToolCallVocabularyTests: XCTestCase {

    private let engine = LlamaCppEngine()

    private struct Family {
        let template: String
        let opener: String
        let closer: String
        let endOfTurn: String
        /// Written once the model has chosen a digit; each family ends a number its own way.
        let afterNumber: String
        let specials: [String]
        let call: String
    }

    private static let gemma4 = Family(
        template: "google-gemma-4-31B-it", opener: "<|tool_call>", closer: "<tool_call|>",
        endOfTurn: "<turn|>", afterNumber: "}",
        specials: ["<bos>", "<eos>", "<|turn>", "<turn|>", "<|channel>", "<channel|>", "<|think|>",
                   "<|tool>", "<tool|>", "<|tool_call>", "<tool_call|>", "<|tool_response>",
                   "<tool_response|>", "<|\"|>"],
        call: "<|tool_call>call:reading{value:7}<tool_call|>")

    private static let qwen35 = Family(
        template: "Qwen3.5-4B", opener: "<tool_call>", closer: "</tool_call>",
        endOfTurn: "<|im_end|>", afterNumber: "\n",
        specials: ["<|endoftext|>", "<|im_start|>", "<|im_end|>", "<think>", "</think>",
                   "<tool_call>", "</tool_call>", "<tool_response>", "</tool_response>"],
        call: "<tool_call>\n<function=reading>\n<parameter=value>\n7\n</parameter>\n</function>\n</tool_call>")

    // MARK: - Reading a call

    func testACallIsReadWhenTheParserHasAVocabulary() throws {
        for family in [Self.gemma4, Self.qwen35] {
            let model = try load(family)
            let parsed = try parse("Logging it now." + separator(family) + family.call, model: model)
            XCTAssertEqual(parsed.calls.map(\.name), ["reading"], family.template)
            XCTAssertEqual(parsed.content.trimmingCharacters(in: .whitespacesAndNewlines), "Logging it now.",
                           family.template)
        }
    }

    func testProseIsNotACall() throws {
        for family in [Self.gemma4, Self.qwen35] {
            let model = try load(family)
            let parsed = try parse("The low side is 60 psi.", model: model)
            XCTAssertTrue(parsed.calls.isEmpty, family.template)
            XCTAssertEqual(parsed.content, "The low side is 60 psi.", family.template)
        }
    }

    // MARK: - Constraining a call

    /// The model's first choice at every step is the call opener. Alone it writes nothing else;
    /// under the grammar the same scores come out as one well-formed call, and then the turn ends.
    func testTheGrammarTurnsABrokenCallIntoAWellFormedOne() throws {
        for family in [Self.gemma4, Self.qwen35] {
            let model = try load(family)
            let free = try generate(model, constrained: false, limit: 6)
            XCTAssertEqual(free, String(repeating: family.opener, count: 6), "the scores alone: \(family.template)")

            let reply = try generate(model, constrained: true, limit: 200)
            XCTAssertEqual(reply.trimmingCharacters(in: .whitespacesAndNewlines), family.call, family.template)
            XCTAssertEqual(try parse(reply, model: model).calls.map(\.name), ["reading"], family.template)
        }
    }

    /// The backend resets the sampler before every reply. The grammar has to come back to the start
    /// of the reply, past the opening the template already wrote, or it refuses the first token.
    func testTheGrammarStillAppliesAfterTheSamplerIsReset() throws {
        for family in [Self.gemma4, Self.qwen35] {
            let model = try load(family)
            let third = try generate(model, constrained: true, limit: 200, replies: 3)
            XCTAssertEqual(third.trimmingCharacters(in: .whitespacesAndNewlines), family.call, family.template)
        }
    }

    /// A reply in words is left alone: the grammar takes any prose until a call is opened.
    func testTheGrammarLeavesProseAlone() throws {
        for family in [Self.gemma4, Self.qwen35] {
            let model = try load(family, scores: ["a": 9])
            XCTAssertEqual(try generate(model, constrained: true, limit: 12), String(repeating: "a", count: 12),
                           family.template)
        }
    }

    // MARK: - Helpers

    private struct Loaded {
        let family: Family
        let model: LlamaModelHandle
        let templates: LlamaChatTemplatesHandle
        let request: String
    }

    /// Qwen's template puts a newline between the words and a call.
    private func separator(_ family: Family) -> String { family.opener == "<tool_call>" ? "\n\n" : "" }

    private func load(_ family: Family, scores: [String: Float]? = nil) throws -> Loaded {
        let template = try String(
            contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Fixtures/ChatTemplates/\(family.template).jinja"),
            encoding: .utf8)
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent("fixed-scores-\(UUID().uuidString).gguf")
        try FixedScoreModel.write(
            to: file, template: template, specials: family.specials, endOfTurn: family.endOfTurn,
            scores: scores ?? [family.opener: 9, family.endOfTurn: 8, family.afterNumber: 7, "7": 6, "v": 1])
        let model = try engine.loadModel(atPath: file.path, options: LlamaModelOptions(gpuLayers: 0, cpuOnly: true))
        let templates = try engine.chatTemplates(model)
        addTeardownBlock { [engine] in
            engine.freeChatTemplates(templates)
            engine.freeModel(model)
            try? FileManager.default.removeItem(at: file)
        }
        return Loaded(family: family, model: model, templates: templates, request: try Self.request())
    }

    /// What the backend sends, with one call to a reply so that a finished call ends the turn.
    private static func request() throws -> String {
        let tool: [String: Any] = [
            "type": "function",
            "function": [
                "name": "reading",
                "description": "Log a measured value on the open job.",
                "parameters": [
                    "type": "object",
                    "properties": ["value": ["type": "number"]],
                    "required": ["value"],
                ] as [String: Any],
            ] as [String: Any],
        ]
        let sent = LlamaToolChat.requestJSON(system: "You are Avenkin.", messages: [.user("Log 7 psi")],
                                             tools: [tool], thinkingOff: true,
                                             now: Date(timeIntervalSince1970: 1_795_000_000))
        var request = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(sent.utf8)) as? [String: Any])
        request["parallel_tool_calls"] = false
        return try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: request), encoding: .utf8))
    }

    private func parse(_ text: String, model: Loaded) throws -> LlamaToolChat.Parsed {
        let parser = try engine.createChatParser(model.templates, requestJSON: model.request)
        defer { engine.freeChatParser(parser) }
        return try LlamaToolChat.parsed(try engine.parseChat(parser, text: text, partial: false))
    }

    /// Generates `replies` replies with one sampler, reset before each as the backend does, and
    /// returns the last.
    private func generate(_ model: Loaded, constrained: Bool, limit: Int, replies: Int = 1) throws -> String {
        let renderJSON = try engine.renderChat(model.templates, requestJSON: model.request)
        XCTAssertTrue(try LlamaToolChat.render(renderJSON).constrainsCalls, model.family.template)
        let context = try engine.createContext(
            model.model, options: LlamaContextOptions(contextTokens: 512, batchTokens: 64, offloadKVCache: false))
        defer { engine.freeContext(context) }
        let sampler = try engine.createSampler(
            model.model, options: LlamaSamplerOptions(seed: 1, temperature: 0, penaltyWindow: 0, penaltyRepeat: 1))
        defer { engine.freeSampler(sampler) }
        if constrained {
            try engine.setChatGrammar(sampler, model: model.model, renderJSON: renderJSON)
        }
        var bytes: [UInt8] = []
        for _ in 0..<replies {
            engine.clearMemory(context)
            engine.resetSampler(sampler)
            bytes = []
            var token: LlamaToken = 0
            for position in 0..<limit {
                try engine.decode(context, tokens: [token], position: position, wantsLogitsForLast: true)
                token = try engine.sample(sampler, context: context)
                if engine.isEndOfGeneration(model.model, token: token) { break }
                bytes += engine.tokenBytes(model.model, token: token, renderSpecial: true)
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// Writes the smallest GGUF llama.cpp will run: one llama layer whose weights are zero, so the
/// score of each token is whatever its row of the output matrix says, at every position.
private enum FixedScoreModel {

    private static let width = 8

    /// GPT-2's printable stand-in for each byte: the spelling a byte-level vocabulary uses.
    private static let byteSpellings: [String] = {
        let printable = Set(Array(33...126) + Array(161...172) + Array(174...255))
        var next = 256
        return (0..<256).map { byte in
            if printable.contains(byte) { return String(UnicodeScalar(UInt8(byte))) }
            defer { next += 1 }
            return String(UnicodeScalar(UInt32(next))!)
        }
    }()

    static func write(to url: URL, template: String, specials: [String], endOfTurn: String,
                      scores: [String: Float]) throws {
        let tokens = byteSpellings + specials
        func id(_ text: String) -> Int {
            if let special = specials.firstIndex(of: text) { return 256 + special }
            return Int(Array(text.utf8)[0])
        }

        var metadata = Writer()
        var keys: UInt64 = 0
        func string(_ key: String, _ value: String) { keys += 1; metadata.string(key); metadata.u32(8); metadata.string(value) }
        func u32(_ key: String, _ value: Int) { keys += 1; metadata.string(key); metadata.u32(4); metadata.u32(UInt32(value)) }
        string("general.architecture", "llama")
        u32("llama.context_length", 512)
        u32("llama.embedding_length", width)
        u32("llama.block_count", 1)
        u32("llama.feed_forward_length", width)
        u32("llama.attention.head_count", 1)
        u32("llama.rope.dimension_count", width)
        keys += 1
        metadata.string("llama.attention.layer_norm_rms_epsilon"); metadata.u32(6); metadata.f32(1e-5)
        string("tokenizer.ggml.model", "gpt2")
        string("tokenizer.ggml.pre", "gpt-2")
        string("tokenizer.chat_template", template)
        u32("tokenizer.ggml.eos_token_id", id(endOfTurn))
        keys += 3
        metadata.string("tokenizer.ggml.tokens"); metadata.u32(9); metadata.u32(8); metadata.u64(UInt64(tokens.count))
        tokens.forEach { metadata.string($0) }
        metadata.string("tokenizer.ggml.token_type"); metadata.u32(9); metadata.u32(5); metadata.u64(UInt64(tokens.count))
        for index in tokens.indices { metadata.u32(index < 256 ? 1 : 3) }   // normal, control
        metadata.string("tokenizer.ggml.merges"); metadata.u32(9); metadata.u32(8); metadata.u64(1)
        metadata.string("a a")

        let square = [width, width]
        var output = [Float](repeating: 0, count: width * tokens.count)
        for (text, score) in scores {
            for column in 0..<width { output[id(text) * width + column] = score / Float(width) }
        }
        func filled(_ value: Float, _ shape: [Int]) -> [Float] { [Float](repeating: value, count: shape.reduce(1, *)) }
        var tensors: [(name: String, shape: [Int], values: [Float])] = [
            ("token_embd.weight", [width, tokens.count], filled(1, [width, tokens.count])),
            ("output_norm.weight", [width], filled(1, [width])),
            ("output.weight", [width, tokens.count], output),
            ("blk.0.attn_norm.weight", [width], filled(1, [width])),
            ("blk.0.ffn_norm.weight", [width], filled(1, [width])),
        ]
        for name in ["attn_q", "attn_k", "attn_v", "attn_output", "ffn_gate", "ffn_down", "ffn_up"] {
            tensors.append(("blk.0.\(name).weight", square, filled(0, square)))
        }

        var file = Writer()
        file.data.append(contentsOf: Array("GGUF".utf8))
        file.u32(3); file.u64(UInt64(tensors.count)); file.u64(keys)
        file.data.append(metadata.data)
        var weights = Writer()
        for tensor in tensors {
            file.string(tensor.name)
            file.u32(UInt32(tensor.shape.count))
            tensor.shape.forEach { file.u64(UInt64($0)) }
            file.u32(0)   // 32-bit float
            file.u64(UInt64(weights.data.count))
            tensor.values.forEach { weights.f32($0) }
            weights.align()
        }
        file.align()
        file.data.append(weights.data)
        try file.data.write(to: url)
    }

    private struct Writer {
        var data = Data()
        mutating func u32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        mutating func u64(_ value: UInt64) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        mutating func f32(_ value: Float) { u32(value.bitPattern) }
        mutating func string(_ value: String) { u64(UInt64(value.utf8.count)); data.append(contentsOf: Array(value.utf8)) }
        mutating func align() { while data.count % 32 != 0 { data.append(0) } }
    }
}
