// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LaravelMobileKit",
    platforms: [
        .iOS(.v15),
        .macOS(.v12),
        .tvOS(.v15),
        .watchOS(.v8),
    ],
    products: [
        .library(name: "LaravelMobileKitCore", targets: ["LaravelMobileKitCore"]),
        .library(name: "LaravelMobileKitLaravel", targets: ["LaravelMobileKitLaravel"]),
        .library(name: "LaravelMobileKitAuth", targets: ["LaravelMobileKitAuth"]),
        .library(name: "LaravelMobileKitUploads", targets: ["LaravelMobileKitUploads"]),
        .library(name: "LaravelMobileKit", targets: ["LaravelMobileKit"]),
        .library(name: "LaravelMobileKitOpenAPI", targets: ["LaravelMobileKitOpenAPI"]),
    ],
    dependencies: [
        // Only LaravelMobileKitOpenAPI uses these; the generator itself is pinned
        // in Tools/, so depending on the kit never builds it.
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.8.0"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.0.0"),
    ],
    targets: [
        .target(
            name: "LaravelMobileKitCore",
            path: "Sources/Core"
        ),
        .target(
            name: "LaravelMobileKitLaravel",
            dependencies: ["LaravelMobileKitCore"],
            path: "Sources/Laravel"
        ),
        .target(
            name: "LaravelMobileKitAuth",
            dependencies: ["LaravelMobileKitCore"],
            path: "Sources/Auth"
        ),
        .target(
            name: "LaravelMobileKitUploads",
            dependencies: ["LaravelMobileKitCore"],
            path: "Sources/Uploads"
        ),
        .target(
            name: "LaravelMobileKit",
            dependencies: [
                "LaravelMobileKitCore",
                "LaravelMobileKitLaravel",
                "LaravelMobileKitAuth",
                "LaravelMobileKitUploads",
            ],
            path: "Sources/LaravelMobileKit"
        ),
        // Not in the umbrella: an app that does not generate a client should not
        // have to resolve the OpenAPI runtime.
        .target(
            name: "LaravelMobileKitOpenAPI",
            dependencies: [
                "LaravelMobileKitCore",
                "LaravelMobileKitLaravel",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            path: "Sources/OpenAPI"
        ),
        .testTarget(
            name: "LaravelMobileKitTests",
            dependencies: ["LaravelMobileKit", "LaravelMobileKitOpenAPI"],
            path: "Tests/LaravelMobileKitTests"
        ),
        // Runs against the Laravel fixture in TestApp/. Every suite is skipped
        // unless LARAVEL_TEST_URL points at a running instance.
        .testTarget(
            name: "LaravelMobileKitIntegrationTests",
            dependencies: ["LaravelMobileKit"],
            path: "Tests/LaravelMobileKitIntegrationTests"
        ),
        // The client swift-openapi-generator writes from the fixture's OpenAPI
        // document (TestApp/scripts/generate-client.sh), compiled here and run
        // against it. The live suite is skipped unless LARAVEL_TEST_URL points
        // at a running instance.
        .testTarget(
            name: "LaravelMobileKitGeneratedClientTests",
            dependencies: [
                "LaravelMobileKit",
                "LaravelMobileKitOpenAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
            path: "Tests/LaravelMobileKitGeneratedClientTests",
            exclude: ["openapi.json", "openapi-generator-config.yaml"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
