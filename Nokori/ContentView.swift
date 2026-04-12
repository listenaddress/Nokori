//
//  ContentView.swift
//  Nokori
//
//  Created by Thomas O'Brien on 4/11/26.
//

import SwiftUI

struct ContentView: View {
    @StateObject private var viewModel = AppViewModel()
    @State private var toastText: String?
    private let rollTopInsetSpacing: CGFloat = 12
    private let captureTopInsetSpacing: CGFloat = 4

    var body: some View {
        ZStack {
            Group {
                switch viewModel.selectedTab {
                case .capture:
                    CaptureView(viewModel: viewModel)
                case .roll:
                    RollView(viewModel: viewModel)
                }
            }
            .safeAreaInset(edge: .top) {
                if viewModel.selectedTab == .roll {
                    topTabs
                        .padding(.top, rollTopInsetSpacing)
                } else if viewModel.selectedTab == .capture {
                    topTabs
                        .padding(.top, captureTopInsetSpacing)
                } else {
                    Color.clear
                        .frame(height: 0)
                }
            }

            if let toastText {
                VStack {
                    Spacer()
                    Text(toastText)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.72), in: Capsule())
                        .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onChange(of: viewModel.toastMessage) { _, _ in
            guard let next = viewModel.consumeToastMessage() else { return }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) {
                toastText = next
            }
            Task {
                try? await Task.sleep(for: .seconds(2))
                await MainActor.run {
                    withAnimation(.easeOut(duration: 0.2)) {
                        toastText = nil
                    }
                }
            }
        }
    }

    private var topTabs: some View {
        HStack(spacing: 8) {
            tabButton(
                title: "Capture",
                tab: .capture,
                activeTint: Color(red: 0.70, green: 0.93, blue: 0.77)
            )
            tabButton(
                title: "Roll",
                tab: .roll,
                activeTint: Color(red: 0.86, green: 0.82, blue: 0.97)
            )
        }
        .padding(8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private func tabButton(title: String, tab: AppViewModel.Tab, activeTint: Color) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.20)) {
                viewModel.selectedTab = tab
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.black.opacity(0.78))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    viewModel.selectedTab == tab
                    ? AnyShapeStyle(activeTint)
                    : AnyShapeStyle(Color.clear)
                )
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
