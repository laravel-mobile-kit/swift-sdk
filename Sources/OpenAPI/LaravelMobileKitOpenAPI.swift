import LaravelMobileKitCore

/// Runs clients written by Apple's `swift-openapi-generator` through the kit.
///
/// The generator turns any OpenAPI 3.0 or 3.1 document — Scramble's, or one
/// written by hand — into typed operations. ``LaravelClientTransport`` sends
/// them through a ``LaravelClient``, so authentication, token refresh, retries
/// and middleware apply to generated calls exactly as to hand-written ones.
public enum LaravelMobileKitOpenAPI {
    /// Semantic version of the OpenAPI module.
    public static let version = LaravelMobileKitCore.version
}
