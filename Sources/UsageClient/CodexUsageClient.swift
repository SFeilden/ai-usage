import Foundation
import Darwin
import UsageCore

/// Coalesces concurrent callers into one read. It never creates a Codex thread or turn.
public actor CodexUsageClient: UsageFetching {
    public static let executableCandidates = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
        "/Applications/ChatGPT.app/Contents/Resources/codex",
        "/Applications/Codex.app/Contents/Resources/codex"
    ]

    /// Resolve each refresh so a running monitor can survive a bundled CLI relocation.
    public static func resolveExecutable(isExecutable: (String) -> Bool = {
        FileManager.default.isExecutableFile(atPath: $0)
    }) -> String? {
        executableCandidates.first(where: isExecutable)
    }

    private let path: String?
    private let arguments: [String]
    private let timeout: TimeInterval
    private var active: Task<UsageReading, Error>?

    public init(path: String? = nil, arguments: [String] = ["app-server", "--stdio"], timeout: TimeInterval = 30) {
        self.path = path
        self.arguments = arguments
        self.timeout = timeout
    }

    public func fetch() async throws -> UsageReading {
        if let active { return try await active.value }
        guard let path = path ?? Self.resolveExecutable() else { throw FetchError(.missingExecutable) }
        let arguments = arguments, timeout = timeout
        let task = Task<UsageReading, Error> {
            let runner = RPCProcess(path: path, arguments: arguments, timeout: timeout)
            let data = try await runner.read()
            do { return try UsageReading.codex(data) }
            catch { throw FetchError(.incompatible) }
        }
        active = task
        defer { active = nil }
        return try await task.value
    }

    public func cancel() { active?.cancel() }

    public static func safeEnvironment(_ source: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var result = source.filter { ["HOME", "USER", "LOGNAME", "TMPDIR", "LANG"].contains($0.key) }
        result["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"
        return result
    }
}

/// All descriptors and the process group are owned by one worker queue. Cancellation
/// only sets a locked flag, so there is no race between descriptor teardown and reads.
private final class RPCProcess: @unchecked Sendable {
    private let path: String
    private let arguments: [String]
    private let timeout: TimeInterval
    private let lock = NSLock()
    private var cancelled = false

    init(path: String, arguments: [String], timeout: TimeInterval) {
        self.path = path; self.arguments = arguments; self.timeout = timeout
    }

    func read() async throws -> Data {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    do { continuation.resume(returning: try self.run()) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            self.lock.withLock { self.cancelled = true }
        }
    }

    private func run() throws -> Data {
        guard FileManager.default.isExecutableFile(atPath: path) else { throw FetchError(.missingExecutable) }
        var input = [Int32](repeating: -1, count: 2)
        var output = input, errors = input
        guard pipe(&input) == 0 else { throw FetchError(.unavailable) }
        defer { for fd in input where fd >= 0 { close(fd) } }
        guard pipe(&output) == 0 else { throw FetchError(.unavailable) }
        defer { for fd in output where fd >= 0 { close(fd) } }
        guard pipe(&errors) == 0 else { throw FetchError(.unavailable) }
        defer { for fd in errors where fd >= 0 { close(fd) } }

        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        posix_spawn_file_actions_init(&actions)
        posix_spawnattr_init(&attributes)
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        posix_spawn_file_actions_adddup2(&actions, input[0], STDIN_FILENO)
        posix_spawn_file_actions_adddup2(&actions, output[1], STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, errors[1], STDERR_FILENO)
        for fd in input + output + errors { posix_spawn_file_actions_addclose(&actions, fd) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT))
        posix_spawnattr_setpgroup(&attributes, 0)

        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        let envp = CodexUsageClient.safeEnvironment().map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for p in argv + envp { free(p) } }
        var pid: pid_t = 0
        let spawnResult = argv.withUnsafeBufferPointer { args in
            envp.withUnsafeBufferPointer { env in
                posix_spawn(&pid, path, &actions, &attributes,
                    UnsafeMutablePointer(mutating: args.baseAddress!), UnsafeMutablePointer(mutating: env.baseAddress!))
            }
        }
        guard spawnResult == 0 else { throw FetchError(.unavailable) }
        close(input[0]); input[0] = -1
        close(output[1]); output[1] = -1
        close(errors[1]); errors[1] = -1
        _ = fcntl(output[0], F_SETFL, O_NONBLOCK)
        _ = fcntl(errors[0], F_SETFL, O_NONBLOCK)
        _ = fcntl(input[1], F_SETNOSIGPIPE, 1)

        defer {
            close(input[1]); input[1] = -1
            // The child was explicitly spawned in its own group. Never signal the
            // user's existing Codex app/server or a process discovered by name.
            kill(-pid, SIGTERM)
            var status: Int32 = 0
            var reaped = false
            for _ in 0..<20 {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid || (result == -1 && errno == ECHILD) { reaped = true; break }
                usleep(25_000)
            }
            // Also remove any descendants that retained the owned group.
            kill(-pid, SIGKILL)
            if !reaped { while waitpid(pid, &status, 0) == -1 && errno == EINTR {} }
        }

        func send(_ message: [String: Any]) throws {
            var data = try JSONSerialization.data(withJSONObject: message)
            data.append(10)
            let written = data.withUnsafeBytes { Darwin.write(input[1], $0.baseAddress, $0.count) }
            guard written == data.count else { throw FetchError(.unavailable) }
        }
        try send(["id": 1, "method": "initialize", "params": [
            "clientInfo": ["name": "ai_usage_macos", "title": "AI Usage", "version": "1.0.0"]
        ]])
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = Data()
        var initialized = false
        while ProcessInfo.processInfo.systemUptime < deadline {
            if lock.withLock({ cancelled }) { throw CancellationError() }
            var descriptors = [pollfd(fd: output[0], events: Int16(POLLIN), revents: 0),
                               pollfd(fd: errors[0], events: Int16(POLLIN), revents: 0)]
            let result = poll(&descriptors, 2, 100)
            if result < 0 { if errno == EINTR { continue }; throw FetchError(.unavailable) }
            for index in 0..<2 where descriptors[index].revents != 0 {
                var bytes = [UInt8](repeating: 0, count: 8192)
                let count = Darwin.read(descriptors[index].fd, &bytes, bytes.count)
                if index == 1 { continue } // Drain stderr; never log credentials or raw diagnostics.
                if count == 0 { throw FetchError(.unavailable) }
                if count < 0 { continue }
                buffer.append(contentsOf: bytes.prefix(count))
                guard buffer.count <= 1_048_576 else { throw FetchError(.incompatible) }
                while let newline = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<newline])
                    buffer.removeSubrange(...newline)
                    guard !line.isEmpty,
                          let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                        throw FetchError(.incompatible)
                    }
                    if let method = message["method"] as? String {
                        if method == "account/updated", let params = message["params"] as? [String: Any],
                           params["authMode"] is NSNull { throw FetchError(.authentication) }
                        if let requestID = message["id"] {
                            try send(["id": requestID, "error": ["code": -32601, "message": "Unsupported client request"]])
                        }
                        continue
                    }
                    guard let id = message["id"] as? Int, id == 1 || id == 2 else { continue }
                    if let error = message["error"] as? [String: Any] {
                        throw Self.classify(error)
                    }
                    guard let response = message["result"] else { throw FetchError(.incompatible) }
                    if id == 1 && !initialized {
                        initialized = true
                        try send(["method": "initialized", "params": [:]])
                        try send(["id": 2, "method": "account/rateLimits/read"])
                    } else if id == 2 && initialized {
                        return try JSONSerialization.data(withJSONObject: response)
                    }
                }
            }
        }
        throw FetchError(.timeout)
    }

    private static func classify(_ error: [String: Any]) -> FetchError {
        let message = (error["message"] as? String ?? "").lowercased()
        let details = error["data"] as? [String: Any] ?? [:]
        let code = error["code"] as? Int
        let reason: UsageFailure
        if code == 401 || message.contains("not authenticated") || message.contains("unauthorized")
            || message.contains("not logged in") || message.contains("requires chatgpt")
            || message.contains("authentication required") || message.contains("not signed in") {
            reason = .authentication
        } else if code == -32601 || code == -32602 { reason = .incompatible }
        else { reason = .unavailable }
        var retry = (details["retryAfterSeconds"] as? Double) ?? (details["retry_after"] as? Double)
        if retry == nil, let ms = details["retryAfterMs"] as? Double { retry = ms / 1000 }
        if let value = retry, !value.isFinite || value < 0 { retry = nil }
        return FetchError(reason, retryAfter: retry)
    }
}
