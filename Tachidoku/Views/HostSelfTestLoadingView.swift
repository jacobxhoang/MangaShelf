//
//  HostSelfTestLoadingView.swift
//  Tachidoku
//
//  The screen shown while the extension host runs its self-test as the app starts.
//

import SwiftUI
import UIKit

struct HostSelfTestLoadingView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: Space.section) {
            Image(systemName: "cpu")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 88, height: 88)
                .background(
                    Color.accentColor.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)

            VStack(spacing: Space.tight) {
                Text("Tachidoku")
                    .font(.title2.weight(.semibold))
                Text("Starting the extension host")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            ProgressView()
                .controlSize(.regular)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tachidoku is starting")
        .accessibilityValue("Starting the extension host")
    }
}

#Preview {
    HostSelfTestLoadingView()
}
