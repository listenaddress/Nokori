//
//  ContentView.swift
//  Nokori
//

import SwiftUI
import UIKit

struct ContentView: View {
    @StateObject private var viewModel = AppViewModel()
    @State private var toastText: String?
    @State private var toastDismissTask: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch viewModel.selectedTab {
            case .capture:
                CaptureView(viewModel: viewModel)
            case .roll:
                RollView(viewModel: viewModel)
            }

            if let toastText {
                toast(toastText)
                    .transition(
                        reduceMotion
                        ? .opacity
                        : .move(edge: .top).combined(with: .opacity)
                    )
            }
        }
        .defaultAppStorage(viewModel.store.userDefaults)
        .preferredColorScheme(.light)
        .onChange(of: viewModel.toastMessage) { _, _ in
            guard let next = viewModel.consumeToastMessage() else { return }
            presentToast(next)
        }
        .onChange(of: viewModel.photoLibraryLoadFailed) { _, didFail in
            guard didFail else { return }
            presentToast("Your roll couldn’t be loaded. Try again.")
        }
        .onDisappear {
            toastDismissTask?.cancel()
        }
    }

    private func toast(_ text: String) -> some View {
        VStack {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 360)
                .background(NokoriTheme.ink.opacity(0.90), in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                .padding(.horizontal, 20)
                .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
    }

    private func presentToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: reduceMotion ? 0.12 : 0.20)) {
            toastText = message
        }
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: message)
        }

        toastDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(2.4))
            } catch {
                return
            }
            guard !Task.isCancelled, toastText == message else { return }
            withAnimation(.easeOut(duration: 0.16)) {
                toastText = nil
            }
        }
    }
}
