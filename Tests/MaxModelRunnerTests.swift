import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Max on the `claude` program (Settings ▸ Max ▸ Model): the production runner, started on a stand-in program that
/// keeps what it was given and prints the reply the test wrote (scripts/test-max-model.sh), so nothing leaves the Mac.
@main @MainActor
enum MaxModelRunnerTests {
    private static var checks = 0
    private static let program = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CRA_MAX_CLAUDE"] ?? "")
    private static var folder: URL { program.deletingLastPathComponent() }

    static func main() async throws {
        if CommandLine.arguments.contains("--real") { try await real(); return }
        // Never the user's own program: every question below must reach the stand-in.
        check(MaxModel.usesClaude && MaxModel.claude == program && MaxModel.claudeAvailable == hasAnswerTypes,
              "CRA_MAX_MODEL and CRA_MAX_CLAUDE choose Claude and name the program for a test copy")

        try reply(#"{"type":"result","is_error":false,"result":"Rome Trip","structured_output":null}"#)
        let text = try await MaxModel.text(instructions: "Name the folder.", prompt: "Tabs: flights, hotels")
        check(text == "Rome Trip", "a text answer is the program's result")
        check(try kept("input") == "Tabs: flights, hotels", "the prompt goes in on standard input")
        let arguments = try kept("arguments").components(separatedBy: "\n")
        check(value(after: "--system-prompt", in: arguments) == "Name the folder." && !arguments.contains("Tabs: flights, hotels"),
              "the instructions are the system prompt and the prompt is no argument")
        check(!arguments.contains("--json-schema"), "a text answer asks for no shape")
        let ran = try kept("folder").trimmingCharacters(in: .whitespacesAndNewlines)
        check(ran.hasSuffix("cra-max-claude") && ran != FileManager.default.currentDirectoryPath,
              "the program runs in an empty folder of Cra's own, not where Cra was started")

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { try await typedAnswers() }
        #endif

        for (output, expected) in [("not json", ClaudeCommand.Failure.failed("unreadable")),
                                   (#"{"is_error":true,"subtype":"error_max_turns"}"#, .failed("error_max_turns")),
                                   (#"{"is_error":false,"stop_reason":"refusal","result":"No."}"#, .refused)] {
            try reply(output)
            do {
                _ = try await MaxModel.text(instructions: "Name the folder.", prompt: "Tabs")
                check(false, "\(expected) must be thrown")
            } catch { check(error as? ClaudeCommand.Failure == expected, "a run that gives no answer says which kind: \(expected)") }
        }

        // A feature that stops waiting stops the program too.
        try reply(#"{"is_error":false,"result":"late"}"#)
        try "5".write(to: folder.appendingPathComponent("sleep"), atomically: true, encoding: .utf8)
        let started = Date()
        let asking = Task { try await MaxModel.text(instructions: "Name the folder.", prompt: "Tabs") }
        try await Task.sleep(for: .milliseconds(400))
        asking.cancel()
        do {
            _ = try await asking.value
            check(false, "a cancelled question has no answer")
        } catch { check(error is CancellationError, "a cancelled question ends as cancelled") }
        check(Date().timeIntervalSince(started) < 3, "cancelling stops the program instead of waiting for it")
        try FileManager.default.removeItem(at: folder.appendingPathComponent("sleep"))

        print("MaxModelRunnerTests: \(checks) checks passed")
    }

    private static var hasAnswerTypes: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func typedAnswers() async throws {
        try reply(#"{"is_error":false,"result":"{}","structured_output":{"name":"Rome Trip","tabs":[{"id":0,"kind":"travel"},{"id":2,"kind":"other"}]}}"#)
        let answer = try await MaxModel.answer(ProbeAnswer.self, instructions: "Group the tabs.", prompt: "0: flights\n2: news")
        check(answer.name == "Rome Trip" && answer.note == nil && answer.tabs.map(\.id) == [0, 2] && answer.tabs.map(\.kind) == [.travel, .other],
              "a feature's own @Generable answer is built from the program's structured output")
        let arguments = try kept("arguments").components(separatedBy: "\n")
        let schema = value(after: "--json-schema", in: arguments) ?? ""
        let table = (try? JSONSerialization.jsonObject(with: Data(schema.utf8))) as? [String: Any]
        check(table?["type"] as? String == "object" && (table?["properties"] as? [String: Any])?["tabs"] != nil,
              "the answer's own schema is what the program is asked for")
        check(!schema.contains("x-order"), "Apple's own keywords are gone: the program refuses a schema with a keyword it doesn't know")
        check(try kept("input") == "0: flights\n2: news", "a prompt of several lines arrives as written")

        // A schema built for one request (a folder's own candidates), read by property as its feature reads Apple's.
        let color = DynamicGenerationSchema(type: String.self, guides: [.anyOf(["red", "blue"])])
        let built = try GenerationSchema(root: DynamicGenerationSchema(name: "Pick", properties: [
            DynamicGenerationSchema.Property(name: "color", description: "The one that fits", schema: color),
        ]), dependencies: [])
        try reply(#"{"is_error":false,"result":"","structured_output":{"color":"blue"}}"#)
        let content = try await MaxModel.content(instructions: "Pick a color.", prompt: "Tabs: sea, sky", schema: built)
        check(try content.value(String.self, forProperty: "color") == "blue" && content.isComplete,
              "a schema built at run time gets complete content its feature reads by property")
        check(try ProbeAnswer.PartiallyGenerated(GeneratedContent(json: #"{"name":"Half"}"#)).name == "Half",
              "a whole answer also reads as the partial one a streaming card draws")

        try reply(#"{"is_error":false,"result":"","structured_output":{"tabs":"not a list"}}"#)
        do {
            _ = try await MaxModel.answer(ProbeAnswer.self, instructions: "Group the tabs.", prompt: "0: flights")
            check(false, "an answer of the wrong shape must be thrown")
        } catch { check(!(error is CancellationError), "an answer of the wrong shape is an error, as Apple's decoding failure is") }
    }
    #endif

    /// `scripts/test-max-model.sh --real`: one text and one typed question to the program on this Mac, printed. It
    /// needs the program and its sign-in, and what it asks leaves the Mac.
    private static func real() async throws {
        guard let claude = MaxModel.claude else { print("REAL: no claude program on this Mac"); return }
        print("REAL: \(claude.path)")
        let started = Date()
        let text = try await MaxModel.text(instructions: "Shorten this browser tab title to at most 12 characters. Answer with the title only.",
                                           prompt: "Flights from Amsterdam to Rome - Skyscanner")
        print("REAL text (\(String(format: "%.1f", Date().timeIntervalSince(started))) s): \(text)")
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            let typed = Date()
            let answer = try await MaxModel.answer(ProbeAnswer.self, instructions: "Group these browser tabs under one short name; give each tab its kind.",
                                                   prompt: "0: Flights to Rome\n1: Hotels in Trastevere\n2: Football results")
            print("REAL typed (\(String(format: "%.1f", Date().timeIntervalSince(typed))) s): \(answer.name), \(answer.tabs.map { "\($0.id)=\($0.kind)" })")
            check(!answer.name.isEmpty && !answer.tabs.isEmpty, "the real program answers in the asked shape")
        }
        #endif
    }

    private static func reply(_ output: String) throws {
        try output.write(to: folder.appendingPathComponent("reply"), atomically: true, encoding: .utf8)
    }

    private static func kept(_ name: String) throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }

    private static func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }

    private static func check(_ condition: @autoclosure () throws -> Bool, _ message: String) {
        checks += 1
        guard (try? condition()) == true else { fputs("FAIL: \(message)\n", stderr); exit(1) }
    }
}

#if canImport(FoundationModels)
/// An answer shaped like the features' own: a guided field, an optional one, a counted list of a nested type and an enum.
@available(macOS 26.0, *)
@Generable
struct ProbeAnswer {
    @Guide(description: "The group's name in one to three words")
    var name: String
    var note: String?
    @Guide(description: "One entry for every tab", .count(1...4))
    var tabs: [ProbeTab]
}

@available(macOS 26.0, *)
@Generable
struct ProbeTab {
    var id: Int
    var kind: ProbeKind
}

@available(macOS 26.0, *)
@Generable
enum ProbeKind { case travel, other }
#endif
