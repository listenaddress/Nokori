//
//  MediaLayoutSpec.swift
//  Nokori
//

import CoreGraphics

enum MediaLayoutSpec {
    // Keep capture and reel media aligned to a single portrait format.
    static let standardPortraitAspectRatio: CGFloat = 9.0 / 16.0
    static let reelExportLongEdge: CGFloat = 1920
    static let stageHorizontalPadding: CGFloat = 0
    static let stageVerticalReserve: CGFloat = 140
    static let stageCornerRadius: CGFloat = 20
}
