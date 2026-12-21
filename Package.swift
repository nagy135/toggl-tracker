// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "TogglTracker",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "toggl-tracker", targets: ["Tracker"])],
    targets: [.executableTarget(name: "Tracker"), .testTarget(name: "TrackerTests", dependencies: ["Tracker"])]
)
