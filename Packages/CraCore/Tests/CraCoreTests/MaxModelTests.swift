import CraCore
import Foundation
import Testing

/// Settings ▸ Max ▸ Model: Apple Intelligence unless this Mac chose Claude.
struct MaxModelChoiceTests {
    @Test func appleIntelligenceUnlessClaudeWasChosen() {
        #expect(MaxModelChoice(stored: nil) == .appleIntelligence)
        #expect(MaxModelChoice(stored: "") == .appleIntelligence)
        #expect(MaxModelChoice(stored: "a model from a newer copy") == .appleIntelligence)
        #expect(MaxModelChoice(stored: "claude") == .claude)
        #expect(MaxModelChoice(stored: MaxModelChoice.appleIntelligence.rawValue) == .appleIntelligence)
    }

    @Test func everyChoiceHasANameOfItsOwn() {
        #expect(Set(MaxModelChoice.allCases.map(\.title)).count == MaxModelChoice.allCases.count)
    }

    @Test func withClaudeTheFooterSaysWhatLeavesTheMac() {
        #expect(MaxMasterSwitch.footnote(.available, model: .claude)?.contains("Anthropic") == true)
        #expect(MaxMasterSwitch.footnote(.available, model: .appleIntelligence) == AppleIntelligenceStatus.available.explanation)
        #expect(MaxMasterSwitch.footnote(.needsClaude, model: .claude) == nil, "said once, under Enable Max")
        #expect(MaxMasterSwitch.reason(.needsClaude) == AppleIntelligenceStatus.needsClaude.explanation)
        #expect(!AppleIntelligenceStatus.needsClaude.canOpenSettings, "System Settings can't install it")
    }
}

/// The `claude` program asked one question.
struct ClaudeCommandTests {
    @Test func theProgramIsLookedForInItsOwnFoldersBeforeThePath() {
        let found = ClaudeCommand.candidates(home: "/Users/me", path: "/usr/bin:/opt/homebrew/bin::/Users/me/bin")
        #expect(found == ["/Users/me/.local/bin/claude", "/Users/me/.claude/local/claude", "/opt/homebrew/bin/claude",
                          "/usr/local/bin/claude", "/usr/bin/claude", "/Users/me/bin/claude"])
        #expect(ClaudeCommand.candidates(home: "/Users/me", path: nil).count == 4, "a Dock launch has no shell PATH")
    }

    @Test func oneAnswerRunsWithoutToolsSessionsOrTheUsersOwnSettings() {
        let plain = ClaudeCommand.arguments(instructions: "Name the folder.", schema: nil)
        #expect(plain.first == "-p")
        #expect(value(after: "--system-prompt", in: plain) == "Name the folder.")
        #expect(value(after: "--tools", in: plain) == "", "no tool can run")
        #expect(value(after: "--setting-sources", in: plain) == "", "none of the user's settings or memory files")
        #expect(value(after: "--model", in: plain) == ClaudeCommand.model)
        #expect(plain.contains("--no-session-persistence") && plain.contains("--strict-mcp-config"))
        #expect(!plain.contains("--json-schema"))
        let shaped = ClaudeCommand.arguments(instructions: "Name the folder.", schema: "{}")
        #expect(value(after: "--json-schema", in: shaped) == "{}")
    }

    @Test func thePromptIsNeverAnArgument() {
        let arguments = ClaudeCommand.arguments(instructions: "Answer about the page.", schema: nil)
        #expect(!arguments.contains { $0.contains("PAGE SOURCE") }, "page text goes in on standard input")
    }

    @Test func applesOwnKeywordsLeaveTheSchemaAndTheAnswersNamesStay() throws {
        let apple = #"""
        {"$defs":{"x-ray":{"type":"object","properties":{"x-height":{"type":"integer"}},"x-order":["x-height"]}},
         "type":"object","additionalProperties":false,"x-order":["items","x-axis"],
         "properties":{"items":{"type":"array","maxItems":3,"items":{"$ref":"#/$defs/x-ray","x-note":1}},
                       "x-axis":{"type":"string","enum":["x-left","x-right"]}},
         "required":["items","x-axis"]}
        """#
        let cleaned = try ClaudeCommand.schema(Data(apple.utf8))
        let table = try #require(JSONSerialization.jsonObject(with: Data(cleaned.utf8)) as? [String: Any])
        #expect(table["x-order"] == nil)
        let properties = try #require(table["properties"] as? [String: Any])
        #expect(Set(properties.keys) == ["items", "x-axis"], "a property named x-… is the answer's, not a keyword")
        let items = try #require((properties["items"] as? [String: Any])?["items"] as? [String: Any])
        #expect(items["x-note"] == nil && items["$ref"] as? String == "#/$defs/x-ray")
        let definition = try #require((table["$defs"] as? [String: Any])?["x-ray"] as? [String: Any])
        #expect(definition["x-order"] == nil)
        #expect((definition["properties"] as? [String: Any])?["x-height"] != nil)
        #expect((properties["x-axis"] as? [String: Any])?["enum"] as? [String] == ["x-left", "x-right"])
        #expect(table["required"] as? [String] == ["items", "x-axis"])
    }

    @Test func aSchemaThatIsNotJSONIsAnError() {
        #expect(throws: (any Error).self) { try ClaudeCommand.schema(Data("not json".utf8)) }
    }

    @Test func earlierQuestionsAreWrittenAboveTheNewOne() {
        #expect(ClaudeCommand.prompt("CURRENT QUESTION: and now?", turns: []) == "CURRENT QUESTION: and now?")
        let prompt = ClaudeCommand.prompt("CURRENT QUESTION: and now?", turns: [("Who wrote it?", "Ada."), ("When?", "In 1843.")])
        let order = ["Who wrote it?", "Ada.", "When?", "In 1843.", "CURRENT QUESTION: and now?"].compactMap { prompt.range(of: $0)?.lowerBound }
        #expect(order.count == 5 && order == order.sorted())
    }

    @Test func theAnswerIsTheProgramsTextOrItsStructuredOutput() throws {
        let text = Data(#"{"type":"result","is_error":false,"result":"Rome Trip","structured_output":null}"#.utf8)
        #expect(try ClaudeCommand.answer(in: text, structured: false) == "Rome Trip")
        let shaped = Data(#"{"type":"result","is_error":false,"result":"{\"name\":\"ignored\"}","structured_output":{"name":"Rome Trip","tabs":[1,2]}}"#.utf8)
        let answer = try ClaudeCommand.answer(in: shaped, structured: true)
        let table = try #require(JSONSerialization.jsonObject(with: Data(answer.utf8)) as? [String: Any])
        #expect(table["name"] as? String == "Rome Trip" && table["tabs"] as? [Int] == [1, 2])
    }

    @Test func aFailedRunNamesItsKindAndNeverTheRequest() {
        func failure(_ output: String, structured: Bool = false) -> ClaudeCommand.Failure? {
            do { _ = try ClaudeCommand.answer(in: Data(output.utf8), structured: structured); return nil }
            catch { return error as? ClaudeCommand.Failure }
        }
        #expect(failure("") == .failed("unreadable"))
        #expect(failure("Not logged in") == .failed("unreadable"))
        #expect(failure(#"{"is_error":true,"subtype":"error_during_execution","result":"the page text"}"#) == .failed("error_during_execution"))
        #expect(failure(#"{"is_error":true}"#) == .failed("error"))
        #expect(failure(#"{"is_error":false,"result":""}"#) == .failed("empty"))
        #expect(failure(#"{"is_error":false,"result":"text only"}"#, structured: true) == .failed("no structured answer"))
        #expect(failure(#"{"is_error":false,"stop_reason":"refusal","result":"I can't help with that."}"#) == .refused)
    }

    private func value(after flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    }
}
