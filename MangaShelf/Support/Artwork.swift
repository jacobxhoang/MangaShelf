//
//  Artwork.swift
//  MangaShelf
//
//  Covers and reader pages drawn with Core Graphics, so the app has real
//  imagery without shipping any assets or needing a server.
//

import UIKit

// MARK: - Deterministic randomness

struct SeededRandom {
    private var state: UInt64

    init(seed: Int) {
        state = UInt64(bitPattern: Int64(seed)) | 1
    }

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }

    mutating func double(in range: ClosedRange<Double>) -> Double {
        let unit = Double(next() % 10_000) / 10_000
        return range.lowerBound + unit * (range.upperBound - range.lowerBound)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        guard range.upperBound >= range.lowerBound else { return range.lowerBound }
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }
}

// MARK: - Covers

enum CoverArt {
    static func make(seed: Int, title: String) -> UIImage {
        let size = CGSize(width: 512, height: 768)
        let renderer = UIGraphicsImageRenderer(size: size)

        return renderer.image { context in
            let cg = context.cgContext
            let base = UIColor(hue: hue(for: seed), saturation: 0.48, brightness: 0.42, alpha: 1)
            cg.setFillColor(base.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))

            // Disc motif
            let accent = UIColor(hue: hue(for: seed + 40), saturation: 0.58, brightness: 0.78, alpha: 0.92)
            cg.setFillColor(accent.cgColor)
            let disc = size.width * 0.60
            cg.fillEllipse(in: CGRect(
                x: size.width * 0.30,
                y: size.height * 0.09,
                width: disc,
                height: disc
            ))

            // Thin rules
            cg.setStrokeColor(UIColor.white.withAlphaComponent(0.30).cgColor)
            cg.setLineWidth(2)
            for line in 0..<3 {
                let y = size.height * 0.26 + CGFloat(line) * 13
                cg.move(to: CGPoint(x: size.width * 0.14, y: y))
                cg.addLine(to: CGPoint(x: size.width * 0.52, y: y))
                cg.strokePath()
            }

            // Scrim for the title
            cg.setFillColor(UIColor.black.withAlphaComponent(0.22).cgColor)
            cg.fill(CGRect(x: 0, y: size.height * 0.54, width: size.width, height: size.height * 0.46))

            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 46, weight: .bold),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            (title as NSString).draw(
                in: CGRect(x: 34, y: size.height * 0.58, width: size.width - 68, height: size.height * 0.34),
                withAttributes: attributes
            )
        }
    }

    private static func hue(for seed: Int) -> CGFloat {
        let value = abs(seed) % 360
        return CGFloat(value) / 360
    }
}

// MARK: - Reader pages

enum PageArt {
    private static let phrases = [
        "So it begins.", "Wait—", "Not this time.", "Keep moving.",
        "I knew it.", "Look at that.", "Hold on.", "Then we go.",
        "It's quiet.", "Almost there.", "You came back.", "Two more.",
    ]

    private static let captions = [
        "The road out of the valley", "Three days later", "Before the bell",
        "Somewhere north", "The last quiet hour", "What was left",
    ]

    static func make(seed: Int, pageIndex: Int, title: String, chapterName: String) -> UIImage {
        let size = CGSize(width: 1000, height: 1500)
        let renderer = UIGraphicsImageRenderer(size: size)

        return renderer.image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))

            var rng = SeededRandom(seed: seed)

            if pageIndex == 0 {
                drawTitlePage(in: size, cg: cg, title: title, chapterName: chapterName)
                return
            }

            let bounds = CGRect(x: 46, y: 56, width: size.width - 92, height: size.height - 150)
            let panels = layout(variant: rng.int(in: 0...3), in: bounds)

            for (panelIndex, panel) in panels.enumerated() {
                drawPanel(panel, cg: cg, rng: &rng)
                if panelIndex == panels.count - 1 || (rng.int(in: 0...5) == 0) {
                    drawBubble(in: panel, cg: cg, rng: &rng, text: phrases[rng.int(in: 0...(phrases.count - 1))])
                }
            }

            drawFooter(in: size, cg: cg, pageNumber: pageIndex + 1)
        }
    }

    // MARK: Panels

    private static func layout(variant: Int, in bounds: CGRect) -> [CGRect] {
        let gap: CGFloat = 18

        switch variant % 4 {
        case 0:
            let height = (bounds.height - gap) / 2
            return [
                CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: height),
                CGRect(x: bounds.minX, y: bounds.minY + height + gap, width: bounds.width, height: height),
            ]
        case 1:
            let top = bounds.height * 0.52
            let bottom = bounds.height - top - gap
            let half = (bounds.width - gap) / 2
            return [
                CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: top),
                CGRect(x: bounds.minX, y: bounds.minY + top + gap, width: half, height: bottom),
                CGRect(x: bounds.minX + half + gap, y: bounds.minY + top + gap, width: half, height: bottom),
            ]
        case 2:
            let third = (bounds.height - gap * 2) / 3
            return [
                CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: third),
                CGRect(x: bounds.minX, y: bounds.minY + third + gap, width: bounds.width, height: third),
                CGRect(x: bounds.minX, y: bounds.minY + (third + gap) * 2, width: bounds.width, height: third),
            ]
        default:
            let left = (bounds.width - gap) / 2
            let topHeight = bounds.height * 0.60
            return [
                CGRect(x: bounds.minX, y: bounds.minY, width: left, height: topHeight),
                CGRect(x: bounds.minX + left + gap, y: bounds.minY, width: left, height: topHeight),
                CGRect(x: bounds.minX, y: bounds.minY + topHeight + gap, width: bounds.width, height: bounds.height - topHeight - gap),
            ]
        }
    }

    private static func drawPanel(_ rect: CGRect, cg: CGContext, rng: inout SeededRandom) {
        let tone = CGFloat(rng.double(in: 0.90...0.98))
        cg.setFillColor(UIColor(white: tone, alpha: 1).cgColor)
        cg.fill(rect)

        cg.saveGState()
        cg.clip(to: rect)
        drawScenery(in: rect, cg: cg, rng: &rng)
        cg.restoreGState()

        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(4)
        cg.stroke(rect)
    }

    private static func drawScenery(in rect: CGRect, cg: CGContext, rng: inout SeededRandom) {
        switch rng.int(in: 0...3) {
        case 0:
            // Horizon with a low sun
            let horizon = rect.maxY - rect.height * 0.30
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(3)
            cg.move(to: CGPoint(x: rect.minX, y: horizon))
            cg.addLine(to: CGPoint(x: rect.maxX, y: horizon))
            cg.strokePath()

            let radius = min(rect.width, rect.height) * 0.16
            cg.setFillColor(UIColor(white: 0.18, alpha: 0.92).cgColor)
            cg.fillEllipse(in: CGRect(
                x: rect.midX - radius,
                y: horizon - radius * 1.5,
                width: radius * 2,
                height: radius * 2
            ))

        case 1:
            // Skyline
            var x = rect.minX + rect.width * 0.04
            while x < rect.maxX - rect.width * 0.06 {
                let width = rect.width * CGFloat(rng.double(in: 0.06...0.16))
                let height = rect.height * CGFloat(rng.double(in: 0.18...0.62))
                cg.setFillColor(UIColor(white: CGFloat(rng.double(in: 0.10...0.35)), alpha: 0.94).cgColor)
                cg.fill(CGRect(x: x, y: rect.maxY - height, width: width, height: height))
                x += width + rect.width * 0.015
            }

        case 2:
            // Hatching
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.28).cgColor)
            cg.setLineWidth(2)
            var y = rect.minY + 6
            while y < rect.maxY {
                cg.move(to: CGPoint(x: rect.minX, y: y))
                cg.addLine(to: CGPoint(x: rect.maxX, y: y))
                y += 11
            }
            cg.strokePath()

        default:
            // A figure against the panel edge
            let width = rect.width * 0.26
            cg.setFillColor(UIColor(white: 0.10, alpha: 0.92).cgColor)
            cg.fillEllipse(in: CGRect(
                x: rect.midX - width * 0.34,
                y: rect.midY - width * 0.95,
                width: width * 0.68,
                height: width * 0.68
            ))
            cg.fill(CGRect(
                x: rect.midX - width * 0.5,
                y: rect.midY - width * 0.22,
                width: width,
                height: rect.height * 0.42
            ))
        }
    }

    // MARK: Bubbles and furniture

    private static func drawBubble(in rect: CGRect, cg: CGContext, rng: inout SeededRandom, text: String) {
        let width = rect.width * CGFloat(rng.double(in: 0.44...0.62))
        let height = rect.height * CGFloat(rng.double(in: 0.16...0.24))
        let originX = rect.minX + rect.width * CGFloat(rng.double(in: 0.05...0.24))
        let originY = rect.minY + rect.height * CGFloat(rng.double(in: 0.05...0.22))
        let bubble = CGRect(x: originX, y: originY, width: width, height: height)

        cg.setFillColor(UIColor.white.cgColor)
        cg.fillEllipse(in: bubble)
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(3)
        cg.strokeEllipse(in: bubble)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 24, weight: .medium),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph,
        ]
        (text as NSString).draw(in: bubble.insetBy(dx: 16, dy: 24), withAttributes: attributes)
    }

    private static func drawFooter(in size: CGSize, cg: CGContext, pageNumber: Int) {
        let caption = captions[pageNumber % captions.count]
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 19, weight: .regular),
            .foregroundColor: UIColor(white: 0.45, alpha: 1),
        ]
        (caption as NSString).draw(at: CGPoint(x: 48, y: size.height - 72), withAttributes: attributes)

        let numberAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 19, weight: .medium),
            .foregroundColor: UIColor(white: 0.35, alpha: 1),
        ]
        let number = "\(pageNumber)" as NSString
        let numberSize = number.size(withAttributes: numberAttributes)
        number.draw(
            at: CGPoint(x: size.width - 48 - numberSize.width, y: size.height - 72),
            withAttributes: numberAttributes
        )
    }

    private static func drawTitlePage(in size: CGSize, cg: CGContext, title: String, chapterName: String) {
        let bounds = CGRect(origin: .zero, size: size)

        cg.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
        cg.fill(bounds)

        cg.setFillColor(UIColor.black.cgColor)
        cg.fill(CGRect(x: 74, y: size.height * 0.36, width: 4, height: size.height * 0.22))

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping

        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 68, weight: .heavy),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph,
        ]
        (title as NSString).draw(
            in: CGRect(x: 110, y: size.height * 0.34, width: size.width - 200, height: size.height * 0.26),
            withAttributes: titleAttributes
        )

        let chapterAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30, weight: .regular),
            .foregroundColor: UIColor(white: 0.30, alpha: 1),
            .paragraphStyle: paragraph,
        ]
        (chapterName as NSString).draw(
            in: CGRect(x: 110, y: size.height * 0.60, width: size.width - 200, height: size.height * 0.16),
            withAttributes: chapterAttributes
        )

        let footerAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 20, weight: .medium),
            .foregroundColor: UIColor(white: 0.55, alpha: 1),
        ]
        ("Drawn on device by MangaShelf" as NSString).draw(
            at: CGPoint(x: 110, y: size.height - 90),
            withAttributes: footerAttributes
        )
    }
}
