import Foundation
import Testing
import UsageCore
import UsageClient

struct ProviderTests {
    @Test func codexIncludesCredits() throws {
        let payload = #"{"rateLimits":{"secondary":{"usedPercent":23,"windowDurationMins":10080,"resetsAt":1900000000},"credits":{"hasCredits":true,"unlimited":false,"balance":"24.5"}}}"#
        let result = try UsageReading.codex(Data(payload.utf8))
        #expect(result.weekly.remainingPercent == 77)
        #expect(result.credits == .amount(24.5))
        #expect(throws: UsageFailure.self) {
            try UsageReading.codex(Data(payload.replacingOccurrences(of: "10080", with: "300").utf8))
        }
    }

    @Test func grokChecksWeeklyPeriodAndFreshness() throws {
        let payload = #"{"provider":"grok","source":"official-cli","unified":true,"usedPercent":18,"windowMinutes":10080,"periodStart":1800000000,"observedAt":1800000010,"resetsAt":1800604800}"#
        let now = Date(timeIntervalSince1970: 1800000010)
        #expect(try UsageReading.grok(Data(payload.utf8), now: now).weekly.remainingPercent == 82)
        #expect(throws: UsageFailure.self) {
            try UsageReading.grok(Data(payload.utf8), now: now.addingTimeInterval(121))
        }
        #expect(throws: UsageFailure.self) {
            try UsageReading.grok(Data(payload.replacingOccurrences(of: "true", with: "false").utf8), now: now)
        }
    }

    @Test func localInputsStaySeparateAndRetainObservationTime() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let input = #"{"private":"discard-this","rate_limits":{"seven_day":{"used_percentage":45,"resets_at":2000000000},"five_hour":{"used_percentage":9,"resets_at":1900000000}}}"#
        try Readers.ingest(.claude, data: Data(input.utf8), directory: root)
        let custom = #"{"remainingPercent":33,"observedAt":1700000000,"resetsAt":1700100000}"#
        try Readers.ingest(.custom, data: Data(custom.utf8), directory: root)
        let a = try await Readers.read(.claude, directory: root)
        let b = try await Readers.read(.custom, directory: root)
        #expect(a.weekly?.remainingPercent == 55 && a.fiveHour?.remainingPercent == 91)
        #expect(b.weekly?.remainingPercent == 33 && b.isStale(at: Date()))
        #expect(b.remainingLabel(at: Date()) == "—")
        let file = SnapshotStore(directory: root.appendingPathComponent("claude")).fileURL
        #expect(try !String(contentsOf: file, encoding: .utf8).contains("discard-this"))
        #expect(throws: UsageFailure.self) {
            try Readers.ingest(.claude, data: Data("{}".utf8), directory: root)
        }
        #expect(try SnapshotStore(directory: root.appendingPathComponent("claude")).load().weekly == nil)
    }

    @Test func noAccountMarkerInSharedSnapshot() throws {
        var snapshot = UsageSnapshot()
        snapshot.accept(.init(weekly: .init(remainingPercent: 100, resetsAt: nil)), at: Date())
        #expect(!String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self).contains("accountMarker"))
        #expect(UsageSnapshot.refreshInterval == 900)
        #expect(UsageSnapshot.staleInterval == 1800)
    }
}
