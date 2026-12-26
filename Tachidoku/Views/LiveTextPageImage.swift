//
//  LiveTextPageImage.swift
//  Tachidoku
//
//  A reader page with the system's Live Text on it: press and hold to highlight and select
//  text directly on the page, with the standard copy, look up and translate actions.
//

import SwiftUI
import UIKit
import VisionKit

struct LiveTextPageImage: UIViewRepresentable {
    let image: UIImage
    var liveTextEnabled = true

    func makeUIView(context: Context) -> LiveTextImageView {
        let view = LiveTextImageView()
        view.setImage(image, liveTextEnabled: liveTextEnabled)
        return view
    }

    func updateUIView(_ view: LiveTextImageView, context: Context) {
        view.setImage(image, liveTextEnabled: liveTextEnabled)
    }

    static func dismantleUIView(_ view: LiveTextImageView, coordinator: ()) {
        view.cancelAnalysis()
    }
}

/// Runs at most a couple of page analyses at once: webtoon pages can fill the screen quickly,
/// and running the text recognizer on every one of them together is what ran the app short of
/// memory and time.
private actor LiveTextAnalysisGate {
    static let shared = LiveTextAnalysisGate()

    private var available = 2
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if available > 0 {
            available -= 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if let next = waiters.first {
            waiters.removeFirst()
            next.resume()
        } else {
            available += 1
        }
    }
}

/// The UIImageView Live Text attaches to, kept apart from SwiftUI so the interaction
/// covers the image itself and not the surrounding page space.
final class LiveTextImageView: UIView {
    private let imageView = UIImageView()
    private let interaction = ImageAnalysisInteraction()
    private var currentImage: UIImage?
    private var analysisTask: Task<Void, Never>?
    private var liveTextOn = true
    private var generation = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = true

        imageView.contentMode = .scaleAspectFit
        imageView.backgroundColor = .clear
        imageView.isUserInteractionEnabled = true
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)
        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        interaction.preferredInteractionTypes = .textSelection
        // No Live Text button in the corner: the page itself takes the long press.
        interaction.isSupplementaryInterfaceHidden = true
        interaction.allowLongPressForDataDetectorsInTextMode = false
        imageView.addInteraction(interaction)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startAnalysisIfNeeded()
        } else {
            // Off screen: no need to spend the recognizer on a page no one is looking at.
            cancelInFlight()
        }
    }

    func setImage(_ image: UIImage, liveTextEnabled: Bool) {
        let enabled = liveTextEnabled && ImageAnalyzer.isSupported
        if currentImage !== image {
            currentImage = image
            imageView.image = image
            interaction.analysis = nil
            cancelInFlight()
        }
        liveTextOn = enabled
        interaction.preferredInteractionTypes = enabled ? .textSelection : []
        startAnalysisIfNeeded()
    }

    private func startAnalysisIfNeeded() {
        guard liveTextOn, window != nil, let image = currentImage else { return }
        guard interaction.analysis == nil, analysisTask == nil else { return }
        let requestGeneration = generation
        analysisTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let prepared = await Task.detached(priority: .utility) {
                Self.downscaledForAnalysis(image)
            }.value
            guard !Task.isCancelled else { return }

            await LiveTextAnalysisGate.shared.acquire()
            guard !Task.isCancelled else {
                await LiveTextAnalysisGate.shared.release()
                return
            }
            let analyzer = ImageAnalyzer()
            let configuration = ImageAnalyzer.Configuration(.text)
            let analysis = try? await analyzer.analyze(prepared, configuration: configuration)
            await LiveTextAnalysisGate.shared.release()

            guard !Task.isCancelled else { return }
            guard self.currentImage === image,
                  self.generation == requestGeneration,
                  self.liveTextOn
            else { return }
            if let analysis {
                self.interaction.analysis = analysis
            }
            self.analysisTask = nil
        }
    }

    /// The system's recognizer is happiest with a page around a few thousand pixels across;
    /// a very long webtoon strip is scaled down to that for analysis.
    private nonisolated static func downscaledForAnalysis(_ image: UIImage) -> UIImage {
        let maxDimension: CGFloat = 4096
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(
            width: max(floor(size.width * scale), 1),
            height: max(floor(size.height * scale), 1)
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    private func cancelInFlight() {
        analysisTask?.cancel()
        analysisTask = nil
        generation += 1
    }

    func cancelAnalysis() {
        cancelInFlight()
        interaction.analysis = nil
    }
}
