//
//  MediaLayoutSpec.swift
//  Nokori
//

import CoreGraphics

enum MediaLayoutSpec {
    // Shared portrait 3:2 framing used across capture, roll, overlays, and exports.
    static let standardPortraitAspectRatio: CGFloat = 2.0 / 3.0
    static let reelExportLongEdge: CGFloat = 1920
    static let gifExportLongEdge: CGFloat = 1200
    static let stageCornerRadius: CGFloat = 20
}
