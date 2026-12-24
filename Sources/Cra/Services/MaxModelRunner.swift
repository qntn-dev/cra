import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Max on the model Settings ▸ Max ▸ Model names. Apple Intelligence is each feature's own code; this is the other one:
/// the `claude` program on this Mac, started once per question with the feature's own instructions, prompt and answer
/// schema (ClaudeCommand, CraCore), so every Max feature asks it the same way and reads the answer as it reads Apple's.
/// What a feature asks then leaves the Mac for Anthropic, which Settings says where the model is chosen.
@MainActor
enum MaxModel {
    /// This Mac's choice. CRA_MAX_MODEL=claude makes it for a test copy, as CRA_TIDY_FAKE_MODEL stands in the model.
    static var choice: MaxModelChoice {
        get {
            MaxModelChoice(stored: ProcessInfo.processInfo.environment["CRA_MAX_MODEL"]
                ?? UserDefaults.standard.string(forKey: MaxModelChoice.defaultsKey))
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: MaxModelChoice.defaultsKey) }
    }

    static var usesClaude: Bool { choice == .claude }

    /// The program on this Mac, or nil. CRA_MAX_CLAUDE names another one first, for a test copy.
    static var claude: URL? {
        let environment = ProcessInfo.processInfo.environment
        let places = (environment["CRA_MAX_CLAUDE"].map { [$0] } ?? [])
            + ClaudeCommand.candidates(home: NSHomeDirectory(), path: environment["PATH"])
        return places.first(where: FileManager.default.isExecutableFile(atPath:)).map(URL.init(fileURLWithPath:))
    }

    /// Whether Claude can answer: the program is here, and so are the answers' types, which are FoundationModels'.
    static var claudeAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) { return claude != nil }
        #endif
        return false
    }

    /// A text answer.
    static func text(instructions: String, prompt: String) async throws -> String {
        try await ask(instructions: instructions, prompt: prompt, schema: nil)
    }

    #if canImport(FoundationModels)
    /// An answer of `schema`'s shape, as the content Apple's model would have generated for it.
    @available(macOS 26.0, *)
    static func content(instructions: String, prompt: String, schema: GenerationSchema) async throws -> GeneratedContent {
        let shape = try ClaudeCommand.schema(JSONEncoder().encode(schema))
        return try GeneratedContent(json: try await ask(instructions: instructions, prompt: prompt, schema: shape))
    }

    /// An answer of a feature's own type.
    @available(macOS 26.0, *)
    static func answer<Answer: Generable>(_ type: Answer.Type, instructions: String, prompt: String) async throws -> Answer {
        try Answer(try await content(instructions: instructions, prompt: prompt, schema: Answer.generationSchema))
    }
    #endif

    private static func ask(instructions: String, prompt: String, schema: String?) async throws -> String {
        guard let claude else { throw ClaudeCommand.Failure.notInstalled }
        try Task.checkCancellation()
        let run = ClaudeRun(program: claude, arguments: ClaudeCommand.arguments(instructions: instructions, schema: schema),
                            input: prompt)
        let output = try await run.output()
        try Task.checkCancellation()
        return try ClaudeCommand.answer(in: output, structured: schema != nil)
    }
}

/// One run of the program: the prompt written to it, its output read, and the program stopped when the task that asked
/// is cancelled or the answer takes longer than `ClaudeCommand.timeout`.
private final class ClaudeRun: @unchecked Sendable {
    private let process = Process()
    private let input: Data
    private let lock = NSLock()
    private var launched = false
    private var cancelled = false
    private var timedOut = false

    /// An empty folder of Cra's own to run in: the program reads memory files from the folder it is started in.
    private static let folder: URL = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cra-max-claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    init(program: URL, arguments: [String], input: String) {
        process.executableURL = program
        process.arguments = arguments
        process.currentDirectoryURL = Self.folder
        self.input = Data(input.utf8)
    }

    func output() async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try self.run() })
                }
            }
        } onCancel: {
            stop(timedOut: false)
        }
    }

    private func run() throws -> Data {
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let ended = ProcessExit(process)
        try launch()
        let deadline = DispatchWorkItem { [weak self] in self?.stop(timedOut: true) }
        DispatchQueue.global().asyncAfter(deadline: .now() + ClaudeCommand.timeout, execute: deadline)
        defer { deadline.cancel() }
        // A program that ends before it reads must not end Cra with it.
        let writer = stdin.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? writer.write(contentsOf: input)
        try? writer.close()
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        ended.wait()
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw CancellationError() }
        if timedOut { throw ClaudeCommand.Failure.failed("timed out") }
        return data
    }

    private func launch() throws {
        lock.lock()
        defer { lock.unlock() }
        if cancelled { throw CancellationError() }
        do { try process.run() } catch { throw ClaudeCommand.Failure.notInstalled }
        launched = true
    }

    private func stop(timedOut: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if timedOut { self.timedOut = true } else { cancelled = true }
        if launched, process.isRunning { process.terminate() }
    }
}
