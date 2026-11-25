//
//  UserDTO.swift
//  ArchLearning
//
//  Data Transfer Objects matching the JSON shape returned by
//  https://reqres.in/api/users?page=2. Kept separate from the domain
//  entity so this file is where API schema changes (renamed keys, new or
//  missing fields) are absorbed, in every architecture style.
//
//  Decoding is deliberately tolerant: one malformed user record is dropped
//  instead of failing the whole list, and fields the app does not use are
//  optional. Only a missing `data` array fails the response.
//

import Foundation

struct UsersResponseDTO: Decodable {
    let page: Int?
    let perPage: Int?
    let total: Int?
    let totalPages: Int?
    let data: [UserDTO]

    enum CodingKeys: String, CodingKey {
        case page
        case perPage = "per_page"
        case total
        case totalPages = "total_pages"
        case data
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        page = try? container.decodeIfPresent(Int.self, forKey: .page)
        perPage = try? container.decodeIfPresent(Int.self, forKey: .perPage)
        total = try? container.decodeIfPresent(Int.self, forKey: .total)
        totalPages = try? container.decodeIfPresent(Int.self, forKey: .totalPages)
        data = try container
            .decode([LossyDecodable<UserDTO>].self, forKey: .data)
            .compactMap(\.value)
    }
}

/// Decodes `T`, or `nil` if this single element is malformed, so a bad
/// element doesn't fail the array that contains it.
private struct LossyDecodable<T: Decodable>: Decodable {
    let value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

struct UserDTO: Decodable {
    let id: Int
    let email: String
    let firstName: String
    let lastName: String
    let avatar: String?

    enum CodingKeys: String, CodingKey {
        case id, email, avatar
        case firstName = "first_name"
        case lastName = "last_name"
    }
}

extension UserDTO {
    /// Maps the networking-shaped DTO into the architecture-agnostic domain entity.
    func toEntity() -> UserEntity {
        UserEntity(
            id: id,
            email: email,
            firstName: firstName,
            lastName: lastName,
            avatarURL: avatar.flatMap(URL.init(string:))
        )
    }
}
