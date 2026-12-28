import Foundation

public enum Provider: String, CaseIterable, Codable, Sendable {
    case codex, gemini, grok, claude, custom
    public var title: String { rawValue.capitalized }
    public var setup: String {
        switch self {
        case .codex: "Sign in to Codex in the ChatGPT or Codex Mac app."
        case .gemini: "Install the Antigravity CLI and sign in with Google."
        case .grok: "Experimental · Requires Grok CLI with a weekly unified allowance."
        case .claude: "Connect the Claude Code status line. Updates depend on activity."
        case .custom: "Connect a weekly quota file using the README instructions."
        }
    }
}

extension UsageReading {
    public static func grok(_ data: Data, now: Date = Date()) throws -> Self {
        struct Billing: Decodable {
            let provider, source: String
            let usedPercent, periodStart, resetsAt, observedAt: Double
            let windowMinutes: Int
            let unified: Bool
        }
        let bill = try JSONDecoder().decode(Billing.self, from: data)
        guard bill.provider == "grok", bill.source == "official-cli", bill.unified,
              bill.windowMinutes == 10080, (0...100).contains(bill.usedPercent),
              (-5...120).contains(now.timeIntervalSince1970 - bill.observedAt),
              bill.periodStart <= bill.observedAt + 60, bill.resetsAt > now.timeIntervalSince1970,
              abs(bill.resetsAt - bill.periodStart - 604800) <= 60 else { throw UsageFailure.incompatible }
        return Self(weekly: .init(remainingPercent: Int((100-bill.usedPercent).rounded()),
            resetsAt: Date(timeIntervalSince1970: bill.resetsAt)))
    }

    public static func claude(_ data: Data) throws -> Self {
        struct Window: Decodable {
            let used_percentage: Double
            let resets_at: Double
            func quota(_ minutes: Int) throws -> WeeklyUsage {
                guard (0...100).contains(used_percentage), (1..<253402300800).contains(resets_at)
                else { throw UsageFailure.incompatible }
                return WeeklyUsage(remainingPercent: Int((100-used_percentage).rounded()),
                    resetsAt: Date(timeIntervalSince1970: resets_at), windowDurationMins: minutes)
            }
        }
        struct Limits: Decodable { let seven_day: Window; let five_hour: Window? }
        struct Input: Decodable { let rate_limits: Limits }
        let limits = try JSONDecoder().decode(Input.self, from: data).rate_limits
        return try Self(weekly: limits.seven_day.quota(10080),
                        fiveHour: limits.five_hour?.quota(300))
    }
}
