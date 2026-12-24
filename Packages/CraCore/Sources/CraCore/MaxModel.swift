import Foundation

/// Which model answers Max (Settings ▸ Max ▸ Model). Apple Intelligence is Cra's own: it runs on this Mac and nothing
/// leaves it. Claude is the `claude` command-line program the user installed and signed in to, so what Max asks (tab
/// titles, page text) goes to Anthropic. The choice is this Mac's and lives in its defaults, not in settings.json, which
/// syncs to Macs that may not have the program.
public enum MaxModelChoice: String, CaseIterable, Sendable {
    case appleIntelligence, claude

    public static let defaultsKey = "maxModel"

    /// What the defaults hold, or Apple Intelligence for nothing and for a name this copy doesn't know.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .appleIntelligence
    }

    /// Product names, the same in every language.
    public var title: String {
        switch self {
        case .appleIntelligence: "Apple Intelligence"
        case .claude: "Claude"
        }
    }
}

/// One question to the `claude` program: where it may be, what it is started with, and what its answer says. The app
/// starts it (MaxModel); nothing here touches the disk.
public enum ClaudeCommand {
    /// The fastest model's alias: Max asks small questions and the sidebar waits for each.
    public static let model = "haiku"

    /// How long one answer may take before the program is stopped.
    public static let timeout: TimeInterval = 60

    public enum Failure: Error, Equatable {
        /// No `claude` program on this Mac.
        case notInstalled
        /// The model declined to answer.
        case refused
        /// The program ran and gave no usable answer; the word says what kind, never the request.
        case failed(String)
    }

    /// Where the program can be, in the order they are tried: its own installer's folders, Homebrew's, then the PATH.
    /// An app started from the Dock gets a short PATH without the user's shell folders, so the known ones come first.
    public static func candidates(home: String, path: String?) -> [String] {
        let known = ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
        let fromPath = (path ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (known + fromPath).filter { !$0.isEmpty && seen.insert($0).inserted }.map { "\($0)/claude" }
    }

    /// The arguments of one answer: printed and gone, with no tools, no saved session and none of the user's own
    /// Claude settings, memory files, commands or MCP servers, so the answer depends on `instructions` alone. The prompt
    /// goes in on standard input, where other programs can't read it. `schema` asks for an answer of that shape.
    public static func arguments(instructions: String, schema: String?) -> [String] {
        var arguments = ["-p", "--output-format", "json", "--model", model, "--system-prompt", instructions,
                         "--tools", "", "--no-session-persistence", "--strict-mcp-config", "--setting-sources", "",
                         "--disable-slash-commands"]
        if let schema { arguments += ["--json-schema", schema] }
        return arguments
    }

    /// A JSON Schema the program accepts: it refuses keywords it doesn't know, and Apple's schemas carry their own
    /// (`x-order`). Every keyword that starts with `x-` goes; a property or definition of that name stays, since those
    /// are the answer's own names.
    public static func schema(_ json: Data) throws -> String {
        let cleaned = clean(try JSONSerialization.jsonObject(with: json), namesOnly: false)
        let data = try JSONSerialization.data(withJSONObject: cleaned, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    /// Keywords whose value is a table of the answer's own names, each with a schema.
    private static let nameTables: Set<String> = ["properties", "patternProperties", "$defs", "definitions"]

    private static func clean(_ value: Any, namesOnly: Bool) -> Any {
        if let list = value as? [Any] { return list.map { clean($0, namesOnly: false) } }
        guard let table = value as? [String: Any] else { return value }
        var result: [String: Any] = [:]
        for (key, inner) in table where namesOnly || !key.hasPrefix("x-") {
            result[key] = clean(inner, namesOnly: !namesOnly && nameTables.contains(key))
        }
        return result
    }

    /// The prompt with the conversation so far before it: the program answers one message, so earlier questions and
    /// their answers are written out above the new one.
    public static func prompt(_ prompt: String, turns: [(question: String, answer: String)]) -> String {
        guard !turns.isEmpty else { return prompt }
        let earlier = turns.map { "EARLIER QUESTION:\n\($0.question)\nEARLIER ANSWER:\n\($0.answer)" }
        return (earlier + [prompt]).joined(separator: "\n\n")
    }

    /// What the program printed, as the answer: its text, or with `structured` the answer's JSON.
    public static func answer(in output: Data, structured: Bool) throws -> String {
        guard let reply = (try? JSONSerialization.jsonObject(with: output)) as? [String: Any] else {
            throw Failure.failed("unreadable")
        }
        if reply["stop_reason"] as? String == "refusal" { throw Failure.refused }
        if reply["is_error"] as? Bool == true {
            throw Failure.failed(reply["subtype"] as? String ?? "error")
        }
        if structured {
            guard let object = reply["structured_output"], JSONSerialization.isValidJSONObject(object),
                  let data = try? JSONSerialization.data(withJSONObject: object) else { throw Failure.failed("no structured answer") }
            return String(decoding: data, as: UTF8.self)
        }
        guard let text = reply["result"] as? String, !text.isEmpty else { throw Failure.failed("empty") }
        return text
    }
}
