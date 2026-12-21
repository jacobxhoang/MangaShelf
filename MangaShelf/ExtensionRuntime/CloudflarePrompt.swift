import SwiftUI
import UIKit

/// Shows a Cloudflare check that the hidden web view couldn't pass, usually because it wants a tap,
/// over the screen that asked for it. Calls for the same site wait for the one check.
@MainActor
final class CloudflarePrompt {
    static let shared = CloudflarePrompt()

    /// Set for calls the user isn't waiting on (library updates, downloads): a check that wants a tap
    /// fails them instead of showing over whatever is open.
    @TaskLocal static var isQuiet = false

    private var shown: (host: String, task: Task<Bool, Never>)?
    /// Sites whose check the user closed, and when: they aren't asked again for a while.
    private var declined: [String: Date] = [:]
    private static let askAgainAfter: TimeInterval = 90

    /// Shows the check for `url` and returns whether it passed.
    func ask(_ url: URL) async -> Bool {
        guard !Self.isQuiet, UIApplication.shared.applicationState == .active, let host = url.host() else {
            return false
        }
        if let shown { return shown.host == host ? await shown.task.value : false }
        if let closed = declined[host], Date().timeIntervalSince(closed) < Self.askAgainAfter { return false }
        let task = Task { await present(url) }
        shown = (host, task)
        let passed = await task.value
        shown = nil
        declined[host] = passed ? nil : Date()
        return passed
    }

    private func present(_ url: URL) async -> Bool {
        guard let top = Self.topController() else { return false }
        let outcome = Outcome()
        return await withCheckedContinuation { continuation in
            outcome.continuation = continuation
            let holder = ControllerHolder()
            let view = CloudflareView(
                url: url,
                onSolved: { outcome.finish(true) },
                close: {
                    holder.controller?.dismiss(animated: true)
                    outcome.finish(false)
                }
            )
            let controller = UIHostingController(rootView: view)
            // Closing goes through Cancel or Done, so the outcome is always known.
            controller.isModalInPresentation = true
            holder.controller = controller
            top.present(controller, animated: true)
        }
    }

    /// The view controller on top: a check opened from the reader or player shows over it.
    private static func topController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private final class Outcome {
        var continuation: CheckedContinuation<Bool, Never>?

        func finish(_ passed: Bool) {
            continuation?.resume(returning: passed)
            continuation = nil
        }
    }

    private final class ControllerHolder {
        weak var controller: UIViewController?
    }
}
