import AppKit
import SwiftUI
import UsageCore
import UsageUI

@main struct AIUsageApp: App {
    @NSApplicationDelegateAdaptor(Controller.self) var controller
    var body: some Scene { Settings { EmptyView() } }
}

@MainActor final class Controller: NSObject, NSApplicationDelegate {
    let store = UsageStore()
    private var items = [String: NSStatusItem]()
    private let panel = NSPopover()

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel.behavior = .transient
        store.redraw = { [weak self] in self?.update() }
        store.start()
        if store.enabled.isEmpty, let button = items["setup"]?.button { show(button) }
    }

    func update() {
        let keys = store.enabled.isEmpty ? ["setup"] : store.enabled.map(\.rawValue).sorted()
        for key in Array(items.keys) where !keys.contains(key) {
            panel.close()
            if let old = items.removeValue(forKey: key) { NSStatusBar.system.removeStatusItem(old) }
        }
        for key in keys {
            let item = items[key] ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            items[key] = item
            guard let button = item.button else { continue }
            button.identifier = .init(key)
            button.target = self
            button.action = #selector(show(_:))
            guard let p = Provider(rawValue: key) else { button.title = "AI Usage"; continue }
            let snapshot = store.values[p] ?? UsageSnapshot()
            let now = Date()
            let percent = snapshot.resetPassed(at: now) ? nil : snapshot.weekly?.remainingPercent
            let label = p.title + " " + (percent.map { "\($0)%" } ?? "—")
                + (snapshot.isStale(at: now) ? " ⏱" : "")
            let color = snapshot.pacing(at: now).map { ValhallaTheme.nativePacingColor($0) } ?? .labelColor
            button.attributedTitle = NSAttributedString(string: label,
                attributes: [.font: ValhallaTheme.menuFont, .foregroundColor: color])
            button.toolTip = snapshot.failure?.explanation ?? snapshot.statusText(at: now) ?? p.title
        }
    }

    @objc func show(_ sender: NSStatusBarButton) {
        if panel.isShown { panel.close(); return }
        let p = sender.identifier.flatMap { Provider(rawValue: $0.rawValue) }
        let controller = NSHostingController(rootView: Panel(store: store, provider: p))
        controller.sizingOptions = [.preferredContentSize]
        panel.contentViewController = controller
        panel.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
    }
}

struct Panel: View {
    @ObservedObject var store: UsageStore
    let provider: Provider?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let p = provider {
                let snapshot = store.values[p] ?? UsageSnapshot()
                TimelineView(.periodic(from: .now, by: 30)) { tick in
                    UsageCard(provider: p, snapshot: snapshot, date: tick.date)
                        .padding(16).background(ValhallaSurface()).environment(\.colorScheme, .dark)
                }
                if snapshot.failure != nil || snapshot.weekly == nil || p == .claude || p == .custom {
                    Text(p.setup).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let error = snapshot.failure {
                    Text(error.explanation).font(.caption).fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    if let time = snapshot.lastSuccess { Text(time, style: .relative).font(.caption); Text("ago").font(.caption) }
                    Spacer()
                    Button(store.pending[p] == nil ? "Refresh" : "Updating…") { store.refresh(p) }
                        .disabled(store.pending[p] != nil)
                }
                Divider()
            } else {
                Text("AI Usage").font(.title2.bold())
                Text("Choose a subscription to start. Add more from any usage menu.")
            }
            Text("Menu bar subscriptions").font(.headline)
            ForEach(Provider.allCases, id: \.self) { p in
                Toggle(isOn: Binding(get: { store.enabled.contains(p) }, set: { _ in store.toggle(p) })) {
                    Text(p == .grok ? "Grok · experimental" : p.title)
                }.help(p.setup)
            }
            if store.storageWarning { Text("Couldn’t clear saved usage. Check shared storage.").foregroundStyle(.orange) }
            Divider()
            HStack {
                Text("Checks every 15 minutes").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
            }
        }.padding(16).frame(width: 340).fixedSize(horizontal: false, vertical: true)
    }
}
