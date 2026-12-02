import Foundation

/// An error that stands for another one — the generated client's
/// `ClientError` around what ``LaravelClient`` threw, for instance.
///
/// The kit looks through it wherever the cause decides what happens next: an
/// `AuthSession` that fails to load the user ends the session only when the
/// error underneath says the credential was rejected.
public protocol WrappedError: Error {
    /// The error this one stands for.
    var underlyingError: any Error { get }
}
