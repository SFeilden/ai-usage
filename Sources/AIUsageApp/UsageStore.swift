import AppKit
import Network
import UsageClient
import UsageCore
import WidgetKit

@MainActor final class UsageStore: ObservableObject {
    @Published private(set) var enabled = Set((UserDefaults.standard.stringArray(forKey: "enabled") ?? [])
        .compactMap(Provider.init(rawValue:)))
    @Published private(set) var values = [Provider: UsageSnapshot]()
    @Published private(set) var pending = [Provider: UUID]()
    private let network = NWPathMonitor()
    private var offline = false
    private var lastAttempt = [Provider: Date]()
    var redraw: (() -> Void)?

    func start() {
        for p in enabled { values[p] = try? SnapshotStore.shared(p).load() }
        redraw?()
        refreshDue()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(refreshDue),
            name: NSWorkspace.didWakeNotification, object: nil)
        network.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                if connected && self.offline {
                    for p in self.enabled where self.values[p]?.failure != nil { self.refresh(p) }
                }
                self.offline = !connected
            }
        }
        network.start(queue: DispatchQueue(label: "reachability"))
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDue() }
        }
    }

    @objc private func refreshDue() {
        for p in enabled where Date().timeIntervalSince(lastAttempt[p] ?? .distantPast) >= UsageSnapshot.refreshInterval {
            refresh(p)
        }
        redraw?()
    }

    func toggle(_ p: Provider) {
        if enabled.contains(p) {
            enabled.remove(p)
            pending[p] = nil
            values[p] = nil
            do {
                try SnapshotStore.shared(p).save(UsageSnapshot())
                if p == .claude || p == .custom {
                    try SnapshotStore(directory: Readers.inputs.appendingPathComponent(p.rawValue)).save(UsageSnapshot())
                }
            } catch { storageWarning = true }
            WidgetCenter.shared.reloadTimelines(ofKind: "AIUsage")
        } else {
            enabled.insert(p)
            refresh(p)
        }
        UserDefaults.standard.set(enabled.map(\.rawValue).sorted(), forKey: "enabled")
        redraw?()
    }

    @Published var storageWarning = false

    func refresh(_ p: Provider) {
        guard enabled.contains(p), pending[p] == nil else { return }
        let id = UUID()
        pending[p] = id
        lastAttempt[p] = Date()
        Task {
            var value = values[p] ?? UsageSnapshot()
            do { value = try await Readers.read(p) }
            catch { value.fail(error as? UsageFailure ?? .unavailable) }
            guard pending[p] == id else { return }
            pending[p] = nil
            do { try SnapshotStore.shared(p).save(value) }
            catch { value.fail(.storage) }
            values[p] = value
            WidgetCenter.shared.reloadTimelines(ofKind: "AIUsage")
            redraw?()
        }
    }
}
