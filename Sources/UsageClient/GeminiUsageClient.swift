import Foundation
import Darwin
import OSLog
import UsageCore

public protocol UsageFetching: Sendable {
    func fetch() async throws -> UsageReading
}

public struct FetchError: Error, Sendable {
    public let reason: UsageFailure
    public let retryAfter: TimeInterval?
    public init(_ reason: UsageFailure, retryAfter: TimeInterval? = nil) {
        self.reason = reason
        self.retryAfter = retryAfter
    }
}

/// Coalesces concurrent callers into one quota-only read.
public actor GeminiUsageClient: UsageFetching {
    public static var executableCandidates: [String] {
        helperPaths("agy") + [FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Gemini Usage/Antigravity CLI/agy").path]
    }

    public static func resolveExecutable(isExecutable: (String) -> Bool = {
        FileManager.default.isExecutableFile(atPath: $0)
    }) -> String? {
        executableCandidates.first(where: isExecutable)
    }

    private let path: String?
    private let arguments: [String]
    private let timeout: TimeInterval
    private var active: Task<UsageReading, Error>?

    public init(path: String? = nil, arguments: [String] = ["--no-server", "usage", "--json"], timeout: TimeInterval = 60) {
        self.path = path
        self.arguments = arguments
        self.timeout = timeout
    }

    public func fetch() async throws -> UsageReading {
        if let active { return try await active.value }
        guard let path = path ?? Self.resolveExecutable() else { throw FetchError(.missingExecutable) }
        let arguments = arguments, timeout = timeout
        let task = Task<UsageReading, Error> {
            for attempt in 0...1 {
                do {
                    let runner = QuotaProcess(path: path, arguments: arguments, timeout: timeout)
                    let data = try await runner.read()
                    do { return try UsageReading.decode(data) }
                    catch { throw FetchError(error as? UsageFailure ?? .incompatible) }
                } catch let error as FetchError {
                    guard attempt == 0, error.reason == .unavailable || error.reason == .timeout else {
                        throw error
                    }
                    Logger(subsystem: "org.aiusage.monitor", category: "refresh")
                        .notice("quota_retry")
                    try await Task.sleep(for: .seconds(5))
                }
            }
            throw FetchError(.unavailable)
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
final class QuotaProcess: @unchecked Sendable {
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

        posix_spawn_file_actions_addchdir(&actions, URL(fileURLWithPath: path).deletingLastPathComponent().path)
        let argv = ([path] + arguments).map { strdup($0) } + [nil]
        let envp = GeminiUsageClient.safeEnvironment().map { strdup("\($0.key)=\($0.value)") } + [nil]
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
        // Quota reads have no input. EOF prevents the CLI waiting for piped text.
        close(input[1]); input[1] = -1

        defer {
            // The child was explicitly spawned in its own group. Never signal the
            // user's existing Gemini app/server or a process discovered by name.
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

        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var buffer = Data()
        var diagnostics = Data()
        while ProcessInfo.processInfo.systemUptime < deadline {
            if lock.withLock({ cancelled }) { throw CancellationError() }
            var descriptors = [pollfd(fd: output[0], events: Int16(POLLIN), revents: 0),
                               pollfd(fd: errors[0], events: Int16(POLLIN), revents: 0)]
            let result = poll(&descriptors, 2, 100)
            if result < 0 {
                if errno == EINTR { continue }
                throw FetchError(.unavailable)
            }
            for index in 0..<2 where descriptors[index].revents != 0 {
                var bytes = [UInt8](repeating: 0, count: 8192)
                let count = Darwin.read(descriptors[index].fd, &bytes, bytes.count)
                if index == 1 {
                    if count > 0, diagnostics.count < 16_384 {
                        diagnostics.append(contentsOf: bytes.prefix(min(count, 16_384 - diagnostics.count)))
                    }
                    continue
                }
                if count == 0 {
                    if buffer.isEmpty {
                        throw Self.classify(diagnostics)
                    }
                    if (try? UsageReading.decode(buffer)) != nil { return buffer }
                    let text = String(decoding: buffer, as: UTF8.self).lowercased()
                    if text.contains("sign in") || text.contains("login") || text.contains("unauthenticated") {
                        throw FetchError(.authentication)
                    }
                    return buffer
                }
                if count < 0 { continue }
                buffer.append(contentsOf: bytes.prefix(count))
                guard buffer.count <= 1_048_576 else { throw FetchError(.incompatible) }
                // The CLI can leave inherited pipes open after writing its response.
                // A complete structured result finishes this read immediately.
                if let response = try? JSONSerialization.jsonObject(with: buffer) as? [String: Any],
                   response["status"] != nil {
                    let text = String(decoding: buffer, as: UTF8.self).lowercased()
                    if response["status"] as? String != "SUCCESS",
                       text.contains("sign in") || text.contains("login") || text.contains("unauthenticated") {
                        throw FetchError(.authentication)
                    }
                    return buffer
                }
            }
        }
        Logger(subsystem: "org.aiusage.monitor", category: "refresh")
            .notice("quota_timeout stdout_bytes=\(buffer.count) stderr_bytes=\(diagnostics.count)")
        throw FetchError(.timeout)
    }

    private static func classify(_ diagnostics: Data) -> FetchError {
        let text = String(decoding: diagnostics, as: UTF8.self).lowercased()
        if text.contains("sign in") || text.contains("login") || text.contains("unauthenticated")
            || text.contains("not authenticated") || text.contains("unauthorized") {
            return FetchError(.authentication)
        }
        return FetchError(.unavailable)
    }
}
