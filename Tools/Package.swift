// swift-tools-version: 6.0
import PackageDescription

// Pins the generator the repository's scripts run, apart from the SDK's own
// manifest so that depending on the kit never fetches it.
let package = Package(
    name: "Tools",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", exact: "1.14.4"),
    ]
)
