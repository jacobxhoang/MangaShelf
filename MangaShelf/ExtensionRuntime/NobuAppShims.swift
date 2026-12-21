//
//  NobuAppShims.swift
//  MangaShelf
//
//  The few pieces Nobuyomi's extension runtime asks of the app that MangaShelf
//  keeps its own, smaller versions of: the cookies a browser check sets (ExtensionStore),
//  the view that asks for a tap (CloudflareView), and the image a JavaScript
//  extension loads (ExtensionImage).
//

import Foundation
import SwiftUI
import WebKit

/// The page of a check that wants a tap, in a web view. The clearance cookie is
/// watched for; once the site sets it the check is solved and the view closes.
struct CloudflareView: View {
    let url: URL
    let onSolved: () -> Void
    let close: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            CloudflarePage(url: url)
                .navigationTitle("Verify you are human")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { close() }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { close() }
                    }
                }
        }
        .task(id: url) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                let cookies = await ExtensionStore.shared.webViewCookies(for: url)
                if cookies.contains(where: \.isSiteClearance) {
                    onSolved()
                    dismiss()
                    return
                }
            }
        }
    }
}

private struct CloudflarePage: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = ExtensionStore.shared.userAgent
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}

/// An image a JavaScript extension loaded, handed to the host as a file on disk.
nonisolated struct ExtensionImage: Codable, Sendable {
    let path: String
    let contentType: String?
    let size: Int64
}
