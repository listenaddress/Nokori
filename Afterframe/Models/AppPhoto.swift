//
//  AppPhoto.swift
//  Afterframe
//

import Foundation

struct AppPhoto: Identifiable, Codable, Equatable {
    enum SourceType: String, Codable {
        case captured
        case imported
    }

    let id: UUID
    let createdAt: Date
    let sourceType: SourceType
    let filename: String
}
