// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SnapshotPerf",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "SnapshotPerf"),
    ]
)
