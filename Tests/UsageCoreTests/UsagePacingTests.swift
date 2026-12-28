import Foundation
import Testing
import AppKit
import UsageUI
@testable import UsageCore

private let pacingNow = Date(timeIntervalSince1970: 1_790_000_000)

private func pacingSnapshot(remaining: Int = 65, secondsLeft: Double = 302_400) -> UsageSnapshot {
    var snapshot = UsageSnapshot()
    snapshot.accept(UsageReading(weekly: WeeklyUsage(remainingPercent: remaining,
                            resetsAt: pacingNow.addingTimeInterval(secondsLeft))), at: pacingNow)
    return snapshot
}

struct UsagePacingTests {
    @MainActor @Test func menuShieldIsWhiteNotTemplate() throws {
        let image = try #require(ValhallaTheme.menuShieldImage())
        #expect(!image.isTemplate)
        let data = try #require(image.tiffRepresentation)
        let bitmap = try #require(NSBitmapImageRep(data: data))
        var visiblePixels = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                if color.alphaComponent > 0.5 {
                    visiblePixels += 1
                    #expect(color.redComponent > 0.95 && color.greenComponent > 0.95 && color.blueComponent > 0.95)
                }
            }
        }
        #expect(visiblePixels > 0)
    }

    @Test func sharedStatusColors() {
        for difference in [-5.0, 0, 5.0] {
            #expect(ValhallaTheme.nativePacingColor(UsagePacing(difference: difference)) == NSColor.systemGray)
        }
        #expect(ValhallaTheme.nativePacingColor(UsagePacing(difference: 5.001)) == NSColor.systemGreen)
        #expect(ValhallaTheme.nativePacingColor(UsagePacing(difference: -5.001)) == NSColor.systemRed)
        #expect(ValhallaTheme.nativePacingColor(nil) == NSColor.systemGray)
        let stale = pacingSnapshot().pacing(at: pacingNow.addingTimeInterval(1800))
        #expect(ValhallaTheme.nativePacingColor(stale) == NSColor.systemGray)
        let reset = pacingSnapshot(secondsLeft: 0).pacing(at: pacingNow)
        #expect(ValhallaTheme.nativePacingColor(reset) == NSColor.systemGray)
    }

    @Test(arguments: [(65, 15.0, UsagePacing.Classification.below), (50, 0.0, .on), (35, -15.0, .above)])
    func halfway(example: (Int, Double, UsagePacing.Classification)) throws {
        let pace = try #require(pacingSnapshot(remaining: example.0).pacing(at: pacingNow))
        #expect(pace.difference == example.1)
        #expect(pace.classification == example.2)
    }

    @Test(arguments: [(-5.001, UsagePacing.Classification.above), (-5.0, .on), (-4.999, .on),
                      (4.999, .on), (5.0, .on), (5.001, .below)])
    func thresholds(example: (Double, UsagePacing.Classification)) throws {
        let snapshot = pacingSnapshot(remaining: 50, secondsLeft: (50 - example.0) * 6048)
        let pace = try #require(snapshot.pacing(at: pacingNow))
        #expect(abs(pace.difference - example.0) < 0.000001)
        #expect(pace.classification == example.1)
    }

    @Test(arguments: [(12.0, "12 points to spare"), (-8.0, "8 points over"), (0.0, "Balanced"),
                      (1.0, "1 point to spare"), (-1.0, "1 point over"), (1.5, "≈2 points to spare"),
                      (-1.5, "≈2 points over"), (1.1, "≈1 point to spare"), (0.4, "<1 point to spare"),
                      (-0.4, "<1 point over"), (5.001, "≈5 points to spare")])
    func formatting(example: (Double, String)) {
        #expect(UsagePacing(difference: example.0).detail() == example.1)
    }

    @Test func compactAndAccessibleFormatting() {
        #expect(UsagePacing(difference: 12.3).detail(compact: true) == "≈12 pts to spare")
        #expect(UsagePacing(difference: -1).detail(compact: true) == "1 pt over")
        #expect(UsagePacing(difference: 0.2).detail(compact: true) == "<1 pt to spare")
        #expect(UsagePacing(difference: 12.3).accessibilityLabel == "Below pace, about 12 percentage points to spare")
        #expect(UsagePacing(difference: -0.1).accessibilityLabel == "On pace, less than 1 percentage point over")
        #expect(UsagePacing(difference: 0).accessibilityLabel == "On pace, Balanced")
    }

    @Test func clampsBeginningAndHandlesAllowanceExtremes() {
        #expect(pacingSnapshot(remaining: 100, secondsLeft: 604_800).pacing(at: pacingNow)?.difference == 0)
        #expect(pacingSnapshot(remaining: 100, secondsLeft: 700_000).pacing(at: pacingNow)?.difference == 0)
        #expect(pacingSnapshot(remaining: 0).pacing(at: pacingNow)?.difference == -50)
        #expect(pacingSnapshot(remaining: 100).pacing(at: pacingNow)?.difference == 50)
    }

    @Test func freshnessAndFailures() {
        var snapshot = pacingSnapshot()
        #expect(snapshot.pacing(at: pacingNow.addingTimeInterval(1799)) != nil)
        #expect(snapshot.pacing(at: pacingNow.addingTimeInterval(1800)) == nil)
        snapshot.fail(.timeout)
        #expect(snapshot.pacing(at: pacingNow) != nil)
        snapshot.fail(.authentication)
        #expect(snapshot.pacing(at: pacingNow) == nil)
        snapshot.accept(UsageReading(weekly: pacingSnapshot().weekly!), at: pacingNow)
        #expect(snapshot.pacing(at: pacingNow)?.difference == 15)
        snapshot.lastSuccess = pacingNow.addingTimeInterval(61)
        #expect(snapshot.pacing(at: pacingNow) == nil)
    }

    @Test func invalidSnapshotsHaveNoPacing() {
        #expect(UsageSnapshot().pacing(at: pacingNow) == nil)
        var snapshot = pacingSnapshot()
        snapshot.formatVersion = 99
        #expect(snapshot.pacing(at: pacingNow) == nil)
        snapshot = pacingSnapshot(); snapshot.lastSuccess = nil
        #expect(snapshot.pacing(at: pacingNow) == nil)
        snapshot = pacingSnapshot(); snapshot.lastSuccess = Date(timeIntervalSince1970: .nan)
        #expect(snapshot.pacing(at: pacingNow) == nil)
        snapshot = pacingSnapshot(remaining: 101)
        #expect(snapshot.pacing(at: pacingNow) == nil)
        snapshot = pacingSnapshot()
        snapshot.weekly = WeeklyUsage(remainingPercent: 65, resetsAt: pacingNow.addingTimeInterval(100), windowDurationMins: 300)
        #expect(snapshot.pacing(at: pacingNow) == nil)
        snapshot = pacingSnapshot(secondsLeft: .infinity)
        #expect(snapshot.pacing(at: pacingNow) == nil)
        #expect(pacingSnapshot().pacing(at: Date(timeIntervalSince1970: .nan)) == nil)
    }

    @Test func resetAndRecovery() {
        var snapshot = pacingSnapshot(secondsLeft: 10)
        #expect(snapshot.pacing(at: pacingNow.addingTimeInterval(9)) != nil)
        #expect(snapshot.pacing(at: pacingNow.addingTimeInterval(10)) == nil)
        #expect(snapshot.pacing(at: pacingNow.addingTimeInterval(11)) == nil)
        let refreshedAt = pacingNow.addingTimeInterval(12)
        snapshot.accept(UsageReading(weekly: WeeklyUsage(remainingPercent: 100,
            resetsAt: refreshedAt.addingTimeInterval(604_800))), at: refreshedAt)
        #expect(snapshot.pacing(at: refreshedAt)?.difference == 0)
    }

    @Test func absoluteTimeNotCalendarDays() throws {
        let formatter = ISO8601DateFormatter()
        let chicago = try #require(formatter.date(from: "2026-11-01T01:30:00-05:00"))
        let utc = try #require(formatter.date(from: "2026-11-01T06:30:00Z"))
        var snapshot = UsageSnapshot()
        snapshot.accept(UsageReading(weekly: WeeklyUsage(remainingPercent: 65,
            resetsAt: chicago.addingTimeInterval(302_400))), at: chicago)
        #expect(snapshot.pacing(at: chicago) == snapshot.pacing(at: utc))
        #expect(snapshot.pacing(at: utc)?.difference == 15)
    }

    @Test func timelineDoesNotForecastAndLateRenderingCannotRevivePace() throws {
        let snapshot = pacingSnapshot(secondsLeft: 713)
        let encodedBefore = try JSONEncoder().encode(snapshot)
        let dates = snapshot.timelineDates(from: pacingNow)
        #expect(dates.contains(pacingNow.addingTimeInterval(1800)))
        #expect(dates.contains(pacingNow.addingTimeInterval(713)))
        for date in dates where date >= pacingNow.addingTimeInterval(1800) {
            #expect(snapshot.pacing(at: date) == nil)
            #expect(snapshot.weekly?.remainingPercent == 65)
        }
        let late = UsageSnapshot.widgetEvaluationDate(entryDate: pacingNow, renderedAt: pacingNow.addingTimeInterval(1801))
        #expect(snapshot.pacing(at: late) == nil)
        let future = UsageSnapshot.widgetEvaluationDate(entryDate: pacingNow.addingTimeInterval(713), renderedAt: pacingNow)
        #expect(snapshot.pacing(at: future) == nil)
        let decoded = try JSONDecoder().decode(UsageSnapshot.self, from: encodedBefore)
        #expect(decoded.formatVersion == 1)
        #expect(decoded == snapshot)
        #expect(decoded.pacing(at: pacingNow) == snapshot.pacing(at: pacingNow))
        #expect(!String(decoding: encodedBefore, as: UTF8.self).contains("pacing"))
    }
}
