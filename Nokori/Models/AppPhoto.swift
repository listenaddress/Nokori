//
//  AppPhoto.swift
//  Nokori
//

import Foundation

struct AppPhoto: Identifiable, Codable, Equatable, Sendable {
    enum SourceType: String, Codable, Sendable {
        case captured
        case imported
    }

    let id: UUID
    let createdAt: Date
    let sourceType: SourceType
    let filename: String
}
