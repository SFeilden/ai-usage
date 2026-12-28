import Foundation
import Testing
@testable import UsageCore
@testable import UsageClient

private func response(fraction: Double = 0.745, reset: String? = "2030-01-07T12:00:00Z") throws -> Data {
    var weekly: [String: Any] = ["id": "gemini-weekly", "remaining_fraction": fraction]
    weekly["reset_time"] = reset
    return try JSONSerialization.data(withJSONObject: [
        "status": "SUCCESS", "command": ["name": "usage", "data": ["groups": [
            ["name": "Gemini Models", "buckets": [weekly,
                ["id": "gemini-5h", "remaining_fraction": 0.85, "reset_time": "2030-01-01T15:00:00Z"]]],
            ["name": "Other Models", "buckets": [
                ["id": "3p-weekly", "remaining_fraction": 0.1, "reset_time": "2030-01-07T12:00:00Z"]]]
        ]]]
    ])
}

struct GeminiReadingTests {
    @Test func selectsGeminiAndBothWindows() throws {
        let reading = try UsageReading.decode(response())
        #expect(reading.weekly.remainingPercent == 75)
        #expect(reading.fiveHour?.remainingPercent == 85)
        #expect(reading.weekly.windowDurationMins == 10_080)
        #expect(reading.fiveHour?.windowDurationMins == 300)
    }

    @Test func fullQuotaCanLackResetWithoutInventingPace() throws {
        let reading = try UsageReading.decode(response(fraction: 1, reset: nil))
        var snapshot = UsageSnapshot()
        snapshot.accept(reading, at: Date())
        #expect(snapshot.weekly?.resetsAt == nil)
        #expect(snapshot.remainingLabel(at: Date()) == "100% left")
        #expect(snapshot.pacing(at: Date()) == nil)
        _ = try snapshot.validated()
    }

    @Test(arguments: [-0.1, 1.1]) func rejectsInvalidFraction(fraction: Double) throws {
        #expect(throws: UsageFailure.incompatible) { try UsageReading.decode(response(fraction: fraction)) }
    }

    @Test func rejectsMissingResetAfterUseAndWrongGroups() throws {
        #expect(throws: UsageFailure.incompatible) { try UsageReading.decode(response(reset: nil)) }
        let other = String(decoding: try response(), as: UTF8.self).replacingOccurrences(of: "gemini-weekly", with: "other-weekly")
        #expect(throws: UsageFailure.incompatible) { try UsageReading.decode(Data(other.utf8)) }
    }

    @Test func snapshotPersistsBothWindowsAndClearsAfterSignOut() throws {
        var snapshot = UsageSnapshot()
        snapshot.accept(try UsageReading.decode(response()), at: Date())
        let data = try JSONEncoder().encode(snapshot)
        #expect(try JSONDecoder().decode(UsageSnapshot.self, from: data).validated() == snapshot)
        snapshot.fail(.unavailable)
        #expect(snapshot.fiveHour != nil)
        snapshot.fail(.authentication)
        #expect(snapshot.weekly == nil && snapshot.fiveHour == nil)
    }

    @Test func quotaCommandAndLargeOutput() async throws {
        let payload = String(decoding: try response(), as: UTF8.self)
        let script = """
        import sys
        assert sys.argv[1:]==['usage','--json']
        sys.stderr.write('x'*100000);sys.stderr.flush()
        print(\(String(reflecting: payload)),flush=True)
        import signal
        while True: signal.pause()
        """
        // Keep stdout open until the reader stops the helper. Waiting for EOF
        // will hit the reader's timeout even on a fast machine.
        let reader = GeminiUsageClient(path: "/usr/bin/python3",
            arguments: ["-c", script, "usage", "--json"], timeout: 15)
        #expect(try await reader.fetch().weekly.remainingPercent == 75)
    }

    @Test func readerTimeoutAndAuthentication() async {
        let reader = GeminiUsageClient(path: "/usr/bin/python3",
            arguments: ["-c", "import time;time.sleep(60)"], timeout: 0.2)
        do { _ = try await reader.fetch(); Issue.record("Expected timeout") }
        catch { #expect((error as? FetchError)?.reason == .timeout) }
        let signedOut = GeminiUsageClient(path: "/usr/bin/python3",
            arguments: ["-c", "import sys;sys.stderr.write('Please sign in');sys.exit(1)"])
        do { _ = try await signedOut.fetch(); Issue.record("Expected authentication error") }
        catch { #expect((error as? FetchError)?.reason == .authentication) }
    }

    @Test func retriesOneTransientFailureThenAcceptsFreshQuota() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let marker = directory.appendingPathComponent("attempts")
        let payload = String(decoding: try response(), as: UTF8.self)
        let script = """
        import pathlib,sys
        marker=pathlib.Path(sys.argv[1])
        count=int(marker.read_text())+1 if marker.exists() else 1
        marker.write_text(str(count))
        print('{"status":"ERROR"}' if count==1 else \(String(reflecting: payload)),flush=True)
        """
        let reader = GeminiUsageClient(path: "/usr/bin/python3", arguments: ["-c", script, marker.path])
        #expect(try await reader.fetch().weekly.remainingPercent == 75)
        #expect(try String(contentsOf: marker, encoding: .utf8) == "2")
    }
}
