import Foundation
import UsageCore
import UsageClient

@main struct Check {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count == 2, let provider = Provider(rawValue: args[1]) else {
            print("usage-check codex|gemini|grok|claude|custom")
            exit(2)
        }
        do {
            if provider == .claude || provider == .custom {
                let data = FileHandle.standardInput.readData(ofLength: 1048577)
                try Readers.ingest(provider, data: data)
                if provider == .claude { print("Claude · quota synced") }
            } else {
                let snapshot = try await Readers.read(provider)
                guard snapshot.statusText(at: Date()) == nil else { throw UsageFailure.incompatible }
                print("\(provider.title) · current weekly quota received")
            }
        } catch {
            print("\(provider.title) · \(error as? UsageFailure ?? .incompatible)")
            exit(1)
        }
    }
}
