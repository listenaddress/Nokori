//
//  NokoriDesignSystem.swift
//  Nokori
//

import SwiftUI

enum NokoriTheme {
    static let canvas = Color(red: 0.96, green: 0.95, blue: 0.92)
    static let canvasHighlight = Color(red: 0.99, green: 0.985, blue: 0.97)
    static let canvasShadow = Color(red: 0.89, green: 0.91, blue: 0.91)
    static let ink = Color(red: 0.11, green: 0.12, blue: 0.13)
    static let secondaryInk = ink.opacity(0.62)
    static let mint = Color(red: 0.70, green: 0.93, blue: 0.77)
    static let lavender = Color(red: 0.86, green: 0.82, blue: 0.97)
    static let surface = Color.white.opacity(0.96)
    static let hairline = ink.opacity(0.09)

    static let pageInset: CGFloat = 16
    static let controlCornerRadius: CGFloat = 16
    static let cardCornerRadius: CGFloat = 22
    static let minimumTapTarget: CGFloat = 44

    static var canvasGradient: LinearGradient {
        LinearGradient(
            colors: [canvasHighlight, canvasShadow],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

struct NokoriPressableButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var pressedScale: CGFloat = 0.97

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1)
            .opacity(isEnabled ? 1 : 0.48)
            .animation(
                reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.14),
                value: configuration.isPressed
            )
    }
}

struct NokoriIconButton: View {
    let systemName: String
    let accessibilityLabel: String
    var accessibilityHint: String?
    var tint: Color = NokoriTheme.ink
    var isSelected = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint.opacity(0.82))
                .frame(width: NokoriTheme.minimumTapTarget, height: NokoriTheme.minimumTapTarget)
                .nokoriControlSurface(cornerRadius: 15, isSelected: isSelected)
        }
        .buttonStyle(NokoriPressableButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(accessibilityHint ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct NokoriWordmark: View {
    var body: some View {
        Text("Nokori")
            .font(.system(.largeTitle, design: .rounded, weight: .bold))
            .foregroundStyle(NokoriTheme.ink.opacity(0.88))
            .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func nokoriControlSurface(
        cornerRadius: CGFloat = NokoriTheme.controlCornerRadius,
        isSelected: Bool = false,
        shadow: Bool = true
    ) -> some View {
        background(
            isSelected ? NokoriTheme.lavender : NokoriTheme.surface,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(NokoriTheme.hairline, lineWidth: 1)
        }
        .shadow(
            color: shadow ? NokoriTheme.ink.opacity(0.10) : .clear,
            radius: shadow ? 8 : 0,
            y: shadow ? 4 : 0
        )
    }

    func nokoriCapsuleSurface(isSelected: Bool = false, shadow: Bool = true) -> some View {
        background(
            isSelected ? NokoriTheme.lavender : NokoriTheme.surface,
            in: Capsule()
        )
        .overlay {
            Capsule()
                .stroke(NokoriTheme.hairline, lineWidth: 1)
        }
        .shadow(
            color: shadow ? NokoriTheme.ink.opacity(0.10) : .clear,
            radius: shadow ? 8 : 0,
            y: shadow ? 4 : 0
        )
    }
}
