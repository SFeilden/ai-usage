import Foundation

extension UsageReading {
    public static func codex(_ data: Data) throws -> UsageReading {
        struct Window: Decodable {
            let usedPercent: Double?
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
        struct Bucket: Decodable {
            let limitId: String?
            let primary: Window?
            let secondary: Window?

            private enum CodingKeys: String, CodingKey { case limitId, primary, secondary, credits }

            let credits: CreditBalance?

            init(from decoder: Decoder) throws {
                struct Credits: Decodable {
                    let hasCredits: Bool
                    let unlimited: Bool
                    let balance: String?

                    var value: CreditBalance? {
                        if unlimited { return .unlimited }
                        if let balance, balance.wholeMatch(of: /[0-9]+(\.[0-9]+)?/) != nil,
                           let amount = Decimal(string: balance, locale: Locale(identifier: "en_US_POSIX")) {
                            return .amount(amount)
                        }
                        return balance == nil && !hasCredits ? .amount(0) : nil
                    }
                }

                let container = try decoder.container(keyedBy: CodingKeys.self)
                limitId = try container.decodeIfPresent(String.self, forKey: .limitId)
                primary = try container.decodeIfPresent(Window.self, forKey: .primary)
                secondary = try container.decodeIfPresent(Window.self, forKey: .secondary)
                credits = (try? container.decode(Credits.self, forKey: .credits))?.value
            }
        }
        struct Response: Decodable {
            let rateLimitsByLimitId: [String: Bucket]?
            let rateLimits: Bucket?
        }
        do {
            let response = try JSONDecoder().decode(Response.self, from: data)
            let bucket: Bucket?
            if let multiple = response.rateLimitsByLimitId {
                // An existing multi-bucket response is authoritative, including an empty map.
                bucket = multiple["codex"]
            } else {
                bucket = response.rateLimits
            }
            guard let bucket, bucket.limitId == nil || bucket.limitId == "codex" else {
                throw UsageFailure.incompatible
            }
            let weekly = [bucket.primary, bucket.secondary].compactMap { $0 }
                .filter { $0.windowDurationMins == 10_080 }
            guard weekly.count == 1, let window = weekly.first,
                  let used = window.usedPercent, used.isFinite, (0...100).contains(used),
                  let reset = window.resetsAt, reset.isFinite, reset > 0,
                  reset < 253_402_300_800 else {
                throw UsageFailure.incompatible
            }
            let remaining = Int(min(100, max(0, 100 - used)).rounded())
            return UsageReading(weekly: WeeklyUsage(remainingPercent: remaining,
                                    resetsAt: Date(timeIntervalSince1970: reset)),
                credits: bucket.credits)
        } catch {
            throw UsageFailure.incompatible
        }
    }
}
