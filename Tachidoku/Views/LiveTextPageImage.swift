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

    func setImage(_ image: UIImage, liveTextEnabled: Bool) {
        let enabled = liveTextEnabled && ImageAnalyzer.isSupported
        if currentImage !== image {
            currentImage = image
            imageView.image = image
            interaction.analysis = nil
            analysisTask?.cancel()
            analysisTask = nil
            generation += 1
        }
        liveTextOn = enabled
        interaction.preferredInteractionTypes = enabled ? .textSelection : []
        guard enabled, interaction.analysis == nil, analysisTask == nil else { return }
        startAnalysis(for: image, generation: generation)
    }

    private func startAnalysis(for image: UIImage, generation requestGeneration: Int) {
        analysisTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let analyzer = ImageAnalyzer()
            let configuration = ImageAnalyzer.Configuration(.text)
            let analysis = try? await analyzer.analyze(image, configuration: configuration)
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

    func cancelAnalysis() {
        analysisTask?.cancel()
        analysisTask = nil
        interaction.analysis = nil
    }
}
