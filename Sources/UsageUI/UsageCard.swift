import SwiftUI
import UsageCore

public struct UsageCard: View {
    public let provider: Provider
    public let snapshot: UsageSnapshot
    public let date: Date
    public let compact: Bool

    public init(provider: Provider, snapshot: UsageSnapshot, date: Date, compact: Bool = false) {
        self.provider = provider
        self.snapshot = snapshot; self.date = date; self.compact = compact
    }

    public var body: some View {
        // Keep the small widgets aligned even when the credit row is absent.
        VStack(alignment: .leading, spacing: compact ? 4 : 12) {
            if compact {
                title.lineLimit(1).minimumScaleFactor(0.85).frame(height: 14)
                Text(snapshot.remainingLabel(at: date))
                    .font(.system(size: 24, weight: .semibold, design: .serif))
                    .foregroundStyle(pacingColor)
                    .monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                HStack {
                    title
                    Spacer(minLength: 12)
                    Text(snapshot.remainingLabel(at: date))
                        .font(.system(.subheadline, design: .serif, weight: .semibold))
                        .monospacedDigit().foregroundStyle(pacingColor)
                }
            }
            if let usage = snapshot.weekly, !snapshot.resetPassed(at: date) {
                Text(usage.resetsAt.map { UsageSnapshot.countdown(to: $0, from: date) } ?? "Full allowance available")
                    .font(.caption).monospacedDigit().foregroundStyle(ValhallaTheme.secondaryText)
                    .lineLimit(1).minimumScaleFactor(0.8)
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 2).fill(ValhallaTheme.ink)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(pacingColor)
                            .frame(width: geometry.size.width * Double(usage.remainingPercent) / 100)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 2)
                            .strokeBorder(pacingColor.opacity(0.45), lineWidth: 0.5)
                    }
                }
                .frame(height: 8)
                .accessibilityLabel("Weekly allowance remaining")
                .accessibilityValue("\(usage.remainingPercent) percent")
            }
            if let pacing = snapshot.pacing(at: date) {
                PacingIndicator(pacing: pacing, compact: compact)
            }
            if let window = snapshot.fiveHour, !compact || snapshot.statusText(at: date) == nil {
                let expired = window.resetsAt.map { date >= $0 } ?? false
                VStack(alignment: .leading, spacing: 2) {
                    Text(expired ? "5-hour · Awaiting update" : "5-hour · \(window.remainingPercent)% left")
                    if let reset = window.resetsAt, !expired, !compact {
                        Text(UsageSnapshot.countdown(to: reset, from: date))
                    }
                }
                .font(.caption).monospacedDigit()
                .foregroundStyle(ValhallaTheme.secondaryText)
                .lineLimit(1).minimumScaleFactor(0.75)
            }
            if let credits = snapshot.credits, !compact || (snapshot.fiveHour == nil && snapshot.statusText(at: date) == nil) {
                Text(credits.label)
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(ValhallaTheme.secondaryText)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            if let status = snapshot.statusText(at: date) {
                Label(status, systemImage: snapshot.weekly == nil ? "info.circle" : "clock")
                    .font(.caption).foregroundStyle(ValhallaTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: compact ? .infinity : nil, alignment: .topLeading)
        .accessibilityElement(children: .combine)
    }

    private var pacingColor: Color {
        ValhallaTheme.pacingColor(snapshot.pacing(at: date))
    }

    private var title: some View {
        HStack(spacing: 6) {
            ValhallaMark().stroke(ValhallaTheme.gold, style: StrokeStyle(lineWidth: 1.2, lineCap: .square))
                .frame(width: 8, height: 12).accessibilityHidden(true)
            Text(compact ? provider.title : provider.title + " · Weekly")
                .font(.system(compact ? .subheadline : .headline, design: .serif, weight: .semibold))
                .foregroundStyle(ValhallaTheme.gold)
        }
    }
}

private struct PacingIndicator: View {
    let pacing: UsagePacing
    let compact: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "circle.fill")
                .font(.system(size: 7))
                .foregroundStyle(ValhallaTheme.pacingColor(pacing))
                .accessibilityHidden(true)
            if compact {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pacing.classification.label)
                    Text(pacing.detail(compact: true)).monospacedDigit()
                }
            } else {
                Text("\(pacing.classification.label) · \(pacing.detail())")
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(ValhallaTheme.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pacing.accessibilityLabel)
    }
}
