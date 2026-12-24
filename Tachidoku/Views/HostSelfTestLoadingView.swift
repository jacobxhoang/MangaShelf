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
            SealMark(size: 86)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)

            VStack(spacing: Space.tight) {
                Text("Tachidoku")
                    .font(TypeScale.display)
                    .foregroundStyle(Palette.ink)
                Text("Starting the extension host")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.muted)
            }

            ProgressView()
                .controlSize(.regular)
                .tint(Palette.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ScreenBackground())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Tachidoku is starting")
        .accessibilityValue("Starting the extension host")
    }
}

#Preview {
    HostSelfTestLoadingView()
}
