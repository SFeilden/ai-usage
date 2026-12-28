import Foundation

public struct SnapshotStore: Sendable {
    public let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("usage-v1.json")
    }

    public static func shared(_ provider: Provider) throws -> SnapshotStore {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "UsageAppGroup") as? String,
              !group.isEmpty, !group.hasPrefix("."), !group.contains("$(") else {
            throw UsageFailure.storage
        }
        guard let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) else {
            throw UsageFailure.storage
        }
        return SnapshotStore(directory: directory.appendingPathComponent(provider.rawValue))
    }

    public func load() throws -> UsageSnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return UsageSnapshot() }
        do {
            let data = try Data(contentsOf: fileURL)
            guard data.count < 16_384 else { throw UsageFailure.storage }
            return try JSONDecoder().decode(UsageSnapshot.self, from: data).validated()
        } catch { throw UsageFailure.storage }
    }

    public func save(_ snapshot: UsageSnapshot) throws {
        do {
            _ = try snapshot.validated()
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: fileURL, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch { throw UsageFailure.storage }
    }
}
