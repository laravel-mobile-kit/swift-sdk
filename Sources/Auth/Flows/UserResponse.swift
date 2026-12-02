import Foundation

/// The signed-in user, as the user endpoint returns it.
///
/// Laravel's default `/api/user` returns the model itself, but an API Resource
/// wraps it in `data`, and so do response helpers that add `success` and
/// `message` around it. The user is read from `data` when that is an object it
/// decodes from, and from the top level otherwise — so a `User` type that has
/// a `data` field of its own still decodes.
struct UserResponse<User: Decodable & Sendable>: Decodable, Sendable {
    let user: User

    private enum CodingKeys: String, CodingKey {
        case data
    }

    init(from decoder: any Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           let user = try? container.decode(User.self, forKey: .data) {
            self.user = user
        } else {
            user = try User(from: decoder)
        }
    }
}
