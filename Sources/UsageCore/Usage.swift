import Foundation

public enum UsageFailure: String, Codable, Sendable, Error {
    case unavailable, authentication, incompatible, missingExecutable, timeout, storage

    public var explanation: String {
        switch self {
        case .unavailable: "Couldn’t update usage. Check your connection and try again."
        case .authentication: "Sign in with the provider, then refresh."
        case .incompatible: "No supported weekly quota. Check your plan and provider setup."
        case .missingExecutable: "Set up the provider reader using the installation guide."
        case .timeout: "The reader took too long to respond. The next refresh will try again."
        case .storage: "Shared widget storage is unavailable. Check the app’s signing setup."
        }
    }

    public var clearsUsage: Bool {
        self == .authentication || self == .incompatible || self == .missingExecutable
    }
}

public struct WeeklyUsage: Codable, Equatable, Sendable {
    public let remainingPercent: Int
    public let resetsAt: Date?
    public let windowDurationMins: Int

    public init(remainingPercent: Int, resetsAt: Date?, windowDurationMins: Int = 10_080) {
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
        self.windowDurationMins = windowDurationMins
    }
}

public enum CreditBalance: Codable, Equatable, Sendable {
    case amount(Decimal)
    case unlimited

    public var label: String {
        switch self {
        case .amount(let amount):
            "\(amount.formatted(.number.precision(.fractionLength(0...2)))) credits left"
        case .unlimited:
            "Unlimited credits"
        }
    }
}

public struct UsageReading: Sendable, Equatable {
    public let weekly: WeeklyUsage
    public let credits: CreditBalance?
    public let fiveHour: WeeklyUsage?

    public init(weekly: WeeklyUsage, credits: CreditBalance? = nil, fiveHour: WeeklyUsage? = nil) {
        self.weekly = weekly
        self.credits = credits
        self.fiveHour = fiveHour
    }

    public static func decode(_ data: Data) throws -> UsageReading {
        struct Bucket: Decodable {
            let id: String
            let remaining_fraction: Double?
            let reset_time: String?
        }
        struct Group: Decodable { let buckets: [Bucket] }
        struct Command: Decodable {
            struct Payload: Decodable { let groups: [Group] }
            let name: String
            let data: Payload
        }
        struct Response: Decodable {
            let status: String
            let command: Command?
        }
        do {
            let response = try JSONDecoder().decode(Response.self, from: data)
            guard response.status == "SUCCESS" else {
                throw UsageFailure.unavailable
            }
            guard let command = response.command, command.name == "usage" else {
                throw UsageFailure.incompatible
            }
            let buckets = command.data.groups.flatMap(\.buckets)
            func window(_ id: String, duration: Int) throws -> WeeklyUsage? {
                let matches = buckets.filter { $0.id == id }
                guard matches.count <= 1 else { throw UsageFailure.incompatible }
                guard let bucket = matches.first else { return nil }
                guard let fraction = bucket.remaining_fraction, fraction.isFinite,
                      (0...1).contains(fraction) else { throw UsageFailure.incompatible }
                // A full unused quota may have no reset date until first use.
                let reset: Date?
                if let text = bucket.reset_time {
                    reset = ISO8601DateFormatter().date(from: text)
                    guard let reset, reset.timeIntervalSince1970 > 0,
                          reset.timeIntervalSince1970 < 253_402_300_800 else {
                        throw UsageFailure.incompatible
                    }
                } else {
                    guard fraction == 1 else { throw UsageFailure.incompatible }
                    reset = nil
                }
                return WeeklyUsage(remainingPercent: Int((fraction * 100).rounded()),
                    resetsAt: reset, windowDurationMins: duration)
            }
            guard let weekly = try window("gemini-weekly", duration: 10_080) else {
                throw UsageFailure.incompatible
            }
            return UsageReading(weekly: weekly,
                fiveHour: try window("gemini-5h", duration: 300))
        } catch let failure as UsageFailure {
            throw failure
        } catch { throw UsageFailure.incompatible }
    }

}

public struct UsageSnapshot: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let refreshInterval: TimeInterval = 900
    public static let staleInterval: TimeInterval = 2 * refreshInterval
    public var formatVersion: Int = currentVersion
    public var weekly: WeeklyUsage?
    public var credits: CreditBalance?
    public var fiveHour: WeeklyUsage?
    public var lastSuccess: Date?
    public var failure: UsageFailure?

    public init() {}

    public mutating func accept(_ reading: UsageReading, at now: Date) {
        // Replacing the entire reading avoids carrying quota data between accounts.
        weekly = reading.weekly
        credits = reading.credits
        fiveHour = reading.fiveHour
        lastSuccess = now
        failure = nil
    }

    public mutating func fail(_ error: UsageFailure) {
        failure = error
        if error.clearsUsage {
            weekly = nil
            credits = nil
            fiveHour = nil
            lastSuccess = nil
        }
    }

    public func isStale(at date: Date) -> Bool {
        guard weekly != nil, let lastSuccess else { return false }
        return date.timeIntervalSince(lastSuccess) >= Self.staleInterval
            || date.timeIntervalSince(lastSuccess) < -60
    }

    public func resetPassed(at date: Date) -> Bool {
        weekly?.resetsAt.map { date >= $0 } ?? false
    }

    public func statusText(at date: Date) -> String? {
        guard weekly != nil else {
            return failure == .authentication ? "Sign in required" : "Usage unavailable"
        }
        if resetPassed(at: date) { return "Awaiting updated limit" }
        return isStale(at: date) ? "Update delayed" : nil
    }

    public func remainingLabel(at date: Date) -> String {
        guard let weekly, !resetPassed(at: date) else { return "—" }
        return "\(weekly.remainingPercent)% left"
    }

    public static func countdown(to date: Date, from now: Date) -> String {
        let seconds = min(253_402_300_800, max(0, date.timeIntervalSince(now)))
        guard seconds > 0 else { return "Awaiting updated limit" }
        let minutes = Int(seconds / 60)
        if minutes >= 1440 { return "Resets in \(minutes / 1440)d \((minutes % 1440) / 60)h" }
        if minutes >= 60 { return "Resets in \(minutes / 60)h \(minutes % 60)m" }
        return minutes > 0 ? "Resets in \(minutes)m" : "Resets in <1m"
    }

    /// Timeline dates are display transitions, never forecasts of future consumption.
    public func timelineDates(from now: Date) -> [Date] {
        var dates = [now]
        for step in 1...96 { dates.append(now.addingTimeInterval(Double(step) * Self.refreshInterval)) }
        if let lastSuccess {
            let staleAt = lastSuccess.addingTimeInterval(Self.staleInterval)
            if staleAt > now { dates.append(staleAt) }
        }
        for reset in [weekly?.resetsAt, fiveHour?.resetsAt].compactMap({ $0 }) where reset > now &&
           reset <= now.addingTimeInterval(86_400) { dates.append(reset) }
        return Array(Set(dates)).sorted()
    }

    public func validated() throws -> UsageSnapshot {
        guard formatVersion == Self.currentVersion else { throw UsageFailure.storage }
        if let weekly {
            guard (0...100).contains(weekly.remainingPercent), weekly.windowDurationMins == 10_080,
                  lastSuccess != nil else {
                throw UsageFailure.storage
            }
        } else if lastSuccess != nil || credits != nil { throw UsageFailure.storage }
        for window in [weekly, fiveHour].compactMap({ $0 }) {
            guard (0...100).contains(window.remainingPercent),
                  [300, 10_080].contains(window.windowDurationMins) else { throw UsageFailure.storage }
            if let reset = window.resetsAt {
                guard reset.timeIntervalSince1970.isFinite, reset.timeIntervalSince1970 > 0,
                      reset.timeIntervalSince1970 < 253_402_300_800 else { throw UsageFailure.storage }
            } else if window.remainingPercent != 100 { throw UsageFailure.storage }
        }
        if let fiveHour, fiveHour.windowDurationMins != 300 || weekly == nil {
            throw UsageFailure.storage
        }
        if case .amount(let amount) = credits, amount.isNaN || amount < 0 {
            throw UsageFailure.storage
        }
        return self
    }
}
