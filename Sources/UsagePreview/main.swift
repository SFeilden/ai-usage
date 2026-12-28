import SwiftUI
import UsageCore
import UsageUI

@main struct Preview {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        let now = Date(timeIntervalSince1970: 1800000000)
        let samples: [(Provider, Int)] = [(.codex, 72), (.gemini, 49), (.claude, 32)]
        let canvas = HStack(spacing: 16) {
            ForEach(samples, id: \.0) { provider, percent in
                let snapshot = sample(percent, now)
                VStack {
                    Text("\(provider.title) \(percent)%")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(ValhallaTheme.pacingColor(snapshot.pacing(at: now)))
                    UsageCard(provider: provider, snapshot: snapshot, date: now, compact: true)
                        .padding(15).frame(width: 170, height: 170).background(ValhallaSurface())
                }
            }
        }.padding(22).background(Color(white: 0.09)).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw UsageFailure.unavailable }
        try png.write(to: URL(fileURLWithPath: "docs/preview.png"))
    }

    static func sample(_ percent: Int, _ now: Date) -> UsageSnapshot {
        var snapshot = UsageSnapshot()
        snapshot.accept(.init(weekly: .init(remainingPercent: percent,
            resetsAt: now.addingTimeInterval(302400))), at: now)
        return snapshot
    }
}
