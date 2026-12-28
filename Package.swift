// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIUsage",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "UsageCore", targets: ["UsageCore"]),
        .library(name: "UsageClient", targets: ["UsageClient"]),
        .library(name: "UsageUI", targets: ["UsageUI"]),
        .executable(name: "usage-check", targets: ["UsageCheck"]),
        .executable(name: "usage-preview", targets: ["UsagePreview"])
    ],
    targets: [
        .target(name: "UsageCore"),
        .target(name: "UsageClient", dependencies: ["UsageCore"], resources: [.copy("grok.py")]),
        .target(name: "UsageUI", dependencies: ["UsageCore"]),
        .executableTarget(name: "UsageCheck", dependencies: ["UsageCore", "UsageClient"]),
        .executableTarget(name: "UsagePreview", dependencies: ["UsageCore", "UsageUI"]),
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore", "UsageClient", "UsageUI"])
    ]
)
