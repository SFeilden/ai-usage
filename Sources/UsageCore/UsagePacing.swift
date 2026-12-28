import Foundation

/// A linear budget comparison, not a forecast of future consumption.
public struct UsagePacing: Equatable, Sendable {
    public enum Classification: Equatable, Sendable {
        case below, on, above

        public var label: String {
            switch self {
            case .below: "Below pace"
            case .on: "On pace"
            case .above: "Above pace"
            }
        }
    }

    public let difference: Double
    public var classification: Classification {
        if difference > 5 { return .below }
        if difference < -5 { return .above }
        return .on
    }

    // Constructed only from bounded, validated snapshot values.
    init(difference: Double) { self.difference = difference }

    public func detail(compact: Bool = false, accessible: Bool = false) -> String {
        guard difference != 0 else { return "Balanced" }
        let magnitude = abs(difference)
        let suffix = difference > 0 ? "to spare" : "over"
        if magnitude < 1 {
            let amount = accessible ? "less than 1 percentage point" : (compact ? "<1 pt" : "<1 point")
            return "\(amount) \(suffix)"
        }
        let rounded = magnitude.rounded(.toNearestOrAwayFromZero)
        let approximate = magnitude != rounded
        let prefix = approximate ? (accessible ? "about " : "≈") : ""
        let number = Int(rounded)
        let unit: String
        if accessible { unit = number == 1 ? "percentage point" : "percentage points" }
        else if compact { unit = number == 1 ? "pt" : "pts" }
        else { unit = number == 1 ? "point" : "points" }
        return "\(prefix)\(number) \(unit) \(suffix)"
    }

    public var accessibilityLabel: String {
        "\(classification.label), \(detail(accessible: true))"
    }
}

extension UsageSnapshot {
    public func pacing(at date: Date) -> UsagePacing? {
        guard date.timeIntervalSince1970.isFinite,
              (try? validated()) != nil,
              let weekly, let lastSuccess,
              lastSuccess.timeIntervalSince1970.isFinite,
              failure?.clearsUsage != true,
              !isStale(at: date), !resetPassed(at: date) else { return nil }
        guard let resetsAt = weekly.resetsAt else { return nil }
        let seconds = resetsAt.timeIntervalSince(date)
        let timeRemaining = min(100, max(0, 100 * seconds / 604_800))
        return UsagePacing(difference: Double(weekly.remainingPercent) - timeRemaining)
    }

    /// Late rendering must not make a past timeline entry appear fresh again.
    public static func widgetEvaluationDate(entryDate: Date, renderedAt: Date) -> Date {
        max(entryDate, renderedAt)
    }
}
