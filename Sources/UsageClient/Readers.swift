import Foundation
import UsageCore

func helperPaths(_ name: String) -> [String] {
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    return ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"].map { "\($0)/\(name)" }
}

public enum Readers {
    public static var inputs: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/AI Usage")
    }

    static func grok() async throws -> UsageReading {
        let paths = helperPaths("grok") + [FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Grok Usage/Grok CLI/grok").path]
        guard let path = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
              let script = Bundle.module.url(forResource: "grok", withExtension: "py") else {
            throw UsageFailure.missingExecutable
        }
        let data = try await QuotaProcess(path: "/usr/bin/python3", arguments: ["-I", script.path, path], timeout: 65).read()
        struct Result: Decodable { let error: UsageFailure? }
        if let error = try JSONDecoder().decode(Result.self, from: data).error { throw error }
        return try UsageReading.grok(data)
    }

    public static func read(_ provider: Provider, directory: URL = inputs) async throws -> UsageSnapshot {
        var result = UsageSnapshot()
        do {
            let reading: UsageReading
            switch provider {
            case .codex: reading = try await CodexUsageClient().fetch()
            case .gemini: reading = try await GeminiUsageClient().fetch()
            case .grok: reading = try await grok()
            case .claude, .custom:
                let store = SnapshotStore(directory: directory.appendingPathComponent(provider.rawValue))
                let input = try store.load()
                guard let date = input.lastSuccess, date <= Date().addingTimeInterval(5),
                      let weekly = input.weekly else { throw UsageFailure.incompatible }
                result.accept(.init(weekly: weekly, credits: input.credits,
                                    fiveHour: input.fiveHour), at: date)
                return result
            }
            result.accept(reading, at: Date())
            return try result.validated()
        } catch let failure as FetchError { throw failure.reason }
        catch let failure as UsageFailure { throw failure }
        catch { throw UsageFailure.incompatible }
    }

    public static func ingest(_ provider: Provider, data: Data, directory: URL = inputs) throws {
        guard provider == .custom || provider == .claude else { throw UsageFailure.incompatible }
        let store = SnapshotStore(directory: directory.appendingPathComponent(provider.rawValue))
        var snapshot = UsageSnapshot()
        do {
            guard data.count <= 1048576 else { throw UsageFailure.incompatible }
            if provider == .claude {
                snapshot.accept(try .claude(data), at: Date())
            } else {
                struct Input: Decodable { let remainingPercent: Int; let resetsAt, observedAt: Double }
                let input = try JSONDecoder().decode(Input.self, from: data)
                guard input.observedAt > 0, input.observedAt <= Date().timeIntervalSince1970 + 5,
                      (0...604860).contains(input.resetsAt - input.observedAt) else { throw UsageFailure.incompatible }
                snapshot.accept(.init(weekly: .init(remainingPercent: input.remainingPercent,
                    resetsAt: Date(timeIntervalSince1970: input.resetsAt))), at: Date(timeIntervalSince1970: input.observedAt))
            }
            try store.save(snapshot)
        } catch {
            try store.save(UsageSnapshot())
            throw UsageFailure.incompatible
        }
    }
}
