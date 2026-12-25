//
//  PageUpscaler.swift
//  Yomu
//
//  On-device neural upscaling for the reader's pages: waifu2x and WaifuXL, run as
//  Core ML models over tiles of the page. Waifu2x is the waifu2x upconv_7 2× model;
//  WaifuXL is the Real-ESRGAN x2 model WaifuXL is built on.
//

import CoreML
import UIKit

final class PageUpscaler: @unchecked Sendable {
    static let shared = PageUpscaler()

    private struct ModelInfo {
        let model: MLModel
        let inputName: String
        let outputName: String
        let inputShape: [Int]
        let blockSize: Int
        let shrink: Int
        let scale: Int
        let outputBlockSize: Int
    }

    private enum UpscaleError: Error {
        case missingModel
        case unexpectedModel
    }

    private let lock = NSLock()
    private var models: [UpscaleQualityOption: ModelInfo] = [:]
    private var unavailable: Set<UpscaleQualityOption> = []

    private init() {}

    /// Whether the quality is one of the neural models handled here.
    static func handles(_ quality: UpscaleQualityOption) -> Bool {
        quality == .waifu2x || quality == .waifuXL
    }

    /// Upscales one page with the chosen model. One page runs at a time so a chapter's
    /// prefetch does not hold several large models' buffers at once.
    func upscale(_ image: UIImage, quality: UpscaleQualityOption) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }
        lock.lock()
        defer { lock.unlock() }

        if models[quality] == nil {
            guard !unavailable.contains(quality) else { return nil }
            do {
                models[quality] = try loadModel(for: quality)
            } catch {
                unavailable.insert(quality)
                return nil
            }
        }
        guard let info = models[quality], let output = process(cgImage, info: info) else { return nil }
        return UIImage(cgImage: output)
    }

    // MARK: - The models

    private func loadModel(for quality: UpscaleQualityOption) throws -> ModelInfo {
        switch quality {
        case .waifu2x:
            let url = try Self.waifu2xModelURL()
            let model = try MLModel(contentsOf: url)
            return try Self.info(for: model, shrink: 7)
        case .waifuXL:
            let url = try Self.waifuXLModelURL()
            let model = try MLModel(contentsOf: url)
            return try Self.info(for: model, shrink: 0)
        default:
            throw UpscaleError.unexpectedModel
        }
    }

    /// The bundled waifu2x model, compiled by the build when it is a model source and
    /// compiled once at runtime when it was only copied into the bundle.
    private static func waifu2xModelURL() throws -> URL {
        let bundle = Bundle.main
        for directory in [nil, "Resources"] as [String?] {
            if let compiled = bundle.url(
                forResource: "Waifu2xModel",
                withExtension: "mlmodelc",
                subdirectory: directory
            ) {
                return compiled
            }
        }
        let base = try modelCacheDirectory()
        let cached = base.appendingPathComponent("Waifu2xModel.mlmodelc", isDirectory: true)
        if FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        for directory in [nil, "Resources"] as [String?] {
            if let original = bundle.url(
                forResource: "Waifu2xModel",
                withExtension: "mlmodel",
                subdirectory: directory
            ) {
                return try compile(original, cachedAs: "Waifu2xModel.mlmodelc", in: base)
            }
        }
        throw UpscaleError.missingModel
    }

    private static func modelCacheDirectory() throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw UpscaleError.missingModel
        }
        let base = support.appendingPathComponent("UpscaleModels", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    /// The bundled WaifuXL package is stored zipped and extracted and compiled on first use,
    /// then kept in the app's folder so later launches open it straight away.
    private static func waifuXLModelURL() throws -> URL {
        let fileManager = FileManager.default
        let base = try modelCacheDirectory()

        let compiled = base.appendingPathComponent("WaifuXLModel.mlmodelc", isDirectory: true)
        if fileManager.fileExists(atPath: compiled.path) {
            return compiled
        }

        let candidates: [URL?] = [
            Bundle.main.url(forResource: "WaifuXLModel", withExtension: "zip"),
            Bundle.main.url(forResource: "WaifuXLModel", withExtension: "zip", subdirectory: "Resources"),
        ]
        guard let zipURL = candidates.compactMap({ $0 }).first else {
            throw UpscaleError.missingModel
        }
        let archive = try ZipArchive(data: try Data(contentsOf: zipURL))
        guard let rootName = archive.entries.compactMap({ entry -> String? in
            let first = entry.name.split(separator: "/").first.map(String.init)
            return first?.hasSuffix(".mlpackage") == true ? first : nil
        }).first else {
            throw UpscaleError.unexpectedModel
        }

        let package = base.appendingPathComponent(rootName, isDirectory: true)
        if fileManager.fileExists(atPath: package.path) {
            try? fileManager.removeItem(at: package)
        }
        for entry in archive.entries where !entry.name.hasSuffix("/") && entry.name.hasPrefix(rootName + "/") {
            let destination = base.appendingPathComponent(entry.name)
            try fileManager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try archive.data(for: entry).write(to: destination, options: .atomic)
        }

        let url = try compile(package, cachedAs: "WaifuXLModel.mlmodelc", in: base)
        try? fileManager.removeItem(at: package)
        return url
    }

    private static func compile(_ source: URL, cachedAs name: String, in directory: URL) throws -> URL {
        let fileManager = FileManager.default
        let destination = directory.appendingPathComponent(name, isDirectory: true)
        let compiled = try MLModel.compileModel(at: source)
        if fileManager.fileExists(atPath: destination.path) {
            try? fileManager.removeItem(at: destination)
        }
        do {
            try fileManager.moveItem(at: compiled, to: destination)
            return destination
        } catch {
            try fileManager.copyItem(at: compiled, to: destination)
            return destination
        }
    }

    private static func info(for model: MLModel, shrink: Int) throws -> ModelInfo {
        let description = model.modelDescription
        guard let input = description.inputDescriptionsByName.first,
              let inputConstraint = input.value.multiArrayConstraint,
              let output = description.outputDescriptionsByName.first,
              inputConstraint.dataType == .float32
        else { throw UpscaleError.unexpectedModel }

        let shape = inputConstraint.shape.map(\.intValue)
        guard shape.count >= 2 else { throw UpscaleError.unexpectedModel }
        let height = shape[shape.count - 2]
        let width = shape[shape.count - 1]
        let blockSize = min(height, width)
        guard blockSize > 0 else { throw UpscaleError.unexpectedModel }
        let tileSize = blockSize - shrink * 2
        guard tileSize > 0 else { throw UpscaleError.unexpectedModel }

        var scale = 2
        if let outputConstraint = output.value.multiArrayConstraint {
            let outShape = outputConstraint.shape.map(\.intValue)
            if outShape.count >= 2 {
                let spatial = min(outShape[outShape.count - 2], outShape[outShape.count - 1])
                if spatial > 0, spatial % tileSize == 0 {
                    scale = spatial / tileSize
                }
            }
        }
        guard scale >= 2 else { throw UpscaleError.unexpectedModel }

        return ModelInfo(
            model: model,
            inputName: input.key,
            outputName: output.key,
            inputShape: shape,
            blockSize: blockSize,
            shrink: shrink,
            scale: scale,
            outputBlockSize: tileSize * scale
        )
    }

    // MARK: - Running a page through the model

    private func process(_ image: CGImage, info: ModelInfo) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0,
              let source = Self.rgba(from: image)
        else { return nil }

        let outWidth = width * info.scale
        let outHeight = height * info.scale
        guard outWidth > 0, outHeight > 0, outWidth * outHeight <= 80_000_000 else { return nil }

        let pixels = source.pixels
        let grayscale = Self.grayscaleMask(pixels, width: width, height: height)
        var output = [UInt8](repeating: 255, count: outWidth * outHeight * 4)

        guard let input = try? MLMultiArray(
            shape: info.inputShape.map { NSNumber(value: $0) },
            dataType: .float32
        ) else { return nil }
        let inputPointer = input.dataPointer.assumingMemoryBound(to: Float32.self)

        if info.shrink > 0 {
            guard runShrinkTiles(
                info: info,
                input: input,
                inputPointer: inputPointer,
                pixels: pixels,
                width: width,
                height: height,
                output: &output,
                outWidth: outWidth,
                outHeight: outHeight
            ) else { return nil }
        } else {
            guard runOverlapTiles(
                info: info,
                input: input,
                inputPointer: inputPointer,
                pixels: pixels,
                width: width,
                height: height,
                output: &output,
                outWidth: outWidth,
                outHeight: outHeight
            ) else { return nil }
        }

        Self.applyGrayscale(
            grayscale,
            to: &output,
            width: outWidth,
            height: outHeight,
            sourceWidth: width,
            scale: info.scale
        )
        return Self.makeCGImage(from: output, width: outWidth, height: outHeight)
    }

    /// Models that take a border around each tile (waifu2x's 7 pixels) map their output to the
    /// tile's interior, so blocks sit side by side with the border as context.
    private func runShrinkTiles(
        info: ModelInfo,
        input: MLMultiArray,
        inputPointer: UnsafeMutablePointer<Float32>,
        pixels: [UInt8],
        width: Int,
        height: Int,
        output: inout [UInt8],
        outWidth: Int,
        outHeight: Int
    ) -> Bool {
        let block = info.blockSize
        let shrink = info.shrink
        let tile = block - shrink * 2
        let inArea = block * block
        let outBlock = info.outputBlockSize
        let outArea = outBlock * outBlock
        let scale = info.scale
        let eta: Float32 = 0.001_960_784_11

        let xStarts = Self.shrinkTileStarts(length: width, tile: tile)
        let yStarts = Self.shrinkTileStarts(length: height, tile: tile)

        for originY in yStarts {
            for originX in xStarts {
                for iy in 0..<block {
                    let sy = originY + iy - shrink
                    let cy = min(max(sy, 0), height - 1)
                    let insideY = sy >= 0 && sy < height
                    for ix in 0..<block {
                        let sx = originX + ix - shrink
                        let cx = min(max(sx, 0), width - 1)
                        let offset = (cy * width + cx) * 4
                        let inside = insideY && sx >= 0 && sx < width
                        let add: Float32 = inside ? eta : 0
                        let index = iy * block + ix
                        inputPointer[index] = Float32(pixels[offset]) / 255 + add
                        inputPointer[index + inArea] = Float32(pixels[offset + 1]) / 255 + add
                        inputPointer[index + inArea * 2] = Float32(pixels[offset + 2]) / 255 + add
                    }
                }

                guard let prediction = predict(input: input, info: info),
                      prediction.dataType == .float32
                else { return false }
                let pointer = prediction.dataPointer.assumingMemoryBound(to: Float32.self)

                output.withUnsafeMutableBufferPointer { destination in
                    let originOutX = originX * scale
                    let originOutY = originY * scale
                    for oy in 0..<outBlock {
                        let dy = originOutY + oy
                        if dy >= outHeight { break }
                        for ox in 0..<outBlock {
                            let dx = originOutX + ox
                            if dx >= outWidth { break }
                            let destinationIndex = (dy * outWidth + dx) * 4
                            let sourceIndex = oy * outBlock + ox
                            destination[destinationIndex] = Self.byte(pointer[sourceIndex])
                            destination[destinationIndex + 1] = Self.byte(pointer[sourceIndex + outArea])
                            destination[destinationIndex + 2] = Self.byte(pointer[sourceIndex + outArea * 2])
                            destination[destinationIndex + 3] = 255
                        }
                    }
                }
            }
        }
        return true
    }

    /// Models with no border blend overlapping tiles into one page, row by row, so only a
    /// couple of tile rows are held in memory at a time.
    private func runOverlapTiles(
        info: ModelInfo,
        input: MLMultiArray,
        inputPointer: UnsafeMutablePointer<Float32>,
        pixels: [UInt8],
        width: Int,
        height: Int,
        output: inout [UInt8],
        outWidth: Int,
        outHeight: Int
    ) -> Bool {
        let block = info.blockSize
        let inArea = block * block
        let scale = info.scale
        let outBlock = info.outputBlockSize
        let outArea = outBlock * outBlock
        let overlap = min(16, max(1, block / 4))
        let outOverlap = overlap * scale
        let stride = block - overlap
        var ramp = [Float32](repeating: 0, count: outOverlap)
        for index in 0..<outOverlap {
            let position = Double(index * 2 + 1) / Double(outOverlap * 2)
            ramp[index] = Float32(0.5 - 0.5 * cos(.pi * position))
        }

        let xStarts = Self.paddedTileStarts(length: width, block: block, stride: stride)
        let yStarts = Self.paddedTileStarts(length: height, block: block, stride: stride)
        var rowData = [UInt8](repeating: 0, count: outWidth * outBlock * 4)

        for (rowIndex, originY) in yStarts.enumerated() {
            rowData.withUnsafeMutableBytes { buffer in
                guard let base = buffer.baseAddress else { return }
                memset(base, 0, buffer.count)
            }

            for (columnIndex, originX) in xStarts.enumerated() {
                for iy in 0..<block {
                    let cy = min(max(originY + iy, 0), height - 1)
                    for ix in 0..<block {
                        let cx = min(max(originX + ix, 0), width - 1)
                        let offset = (cy * width + cx) * 4
                        let index = iy * block + ix
                        inputPointer[index] = Float32(pixels[offset]) / 255
                        inputPointer[index + inArea] = Float32(pixels[offset + 1]) / 255
                        inputPointer[index + inArea * 2] = Float32(pixels[offset + 2]) / 255
                    }
                }

                guard let prediction = predict(input: input, info: info),
                      prediction.dataType == .float32
                else { return false }
                let pointer = prediction.dataPointer.assumingMemoryBound(to: Float32.self)
                let originOutX = originX * scale

                rowData.withUnsafeMutableBufferPointer { row in
                    for oy in 0..<outBlock {
                        let rowOffset = oy * outWidth * 4
                        for ox in 0..<outBlock {
                            let dx = originOutX + ox
                            if dx >= outWidth { break }
                            let destinationIndex = rowOffset + dx * 4
                            let sourceIndex = oy * outBlock + ox
                            let red = Self.byte(pointer[sourceIndex])
                            let green = Self.byte(pointer[sourceIndex + outArea])
                            let blue = Self.byte(pointer[sourceIndex + outArea * 2])
                            if columnIndex > 0 && ox < outOverlap {
                                let weight = ramp[ox]
                                row[destinationIndex] = Self.blend(row[destinationIndex], red, weight)
                                row[destinationIndex + 1] = Self.blend(row[destinationIndex + 1], green, weight)
                                row[destinationIndex + 2] = Self.blend(row[destinationIndex + 2], blue, weight)
                            } else {
                                row[destinationIndex] = red
                                row[destinationIndex + 1] = green
                                row[destinationIndex + 2] = blue
                            }
                            row[destinationIndex + 3] = 255
                        }
                    }
                }
            }

            let originOutY = originY * scale
            output.withUnsafeMutableBufferPointer { destination in
                rowData.withUnsafeBufferPointer { row in
                    for oy in 0..<outBlock {
                        let dy = originOutY + oy
                        if dy >= outHeight { break }
                        let rowOffset = oy * outWidth * 4
                        let destOffset = dy * outWidth * 4
                        if rowIndex > 0 && oy < outOverlap {
                            let weight = ramp[oy]
                            for x in 0..<outWidth {
                                let sourceIndex = rowOffset + x * 4
                                let destIndex = destOffset + x * 4
                                destination[destIndex] = Self.blend(destination[destIndex], row[sourceIndex], weight)
                                destination[destIndex + 1] = Self.blend(destination[destIndex + 1], row[sourceIndex + 1], weight)
                                destination[destIndex + 2] = Self.blend(destination[destIndex + 2], row[sourceIndex + 2], weight)
                                destination[destIndex + 3] = 255
                            }
                        } else {
                            for index in 0..<(outWidth * 4) {
                                destination[destOffset + index] = row[rowOffset + index]
                            }
                        }
                    }
                }
            }
        }
        return true
    }

    private func predict(input: MLMultiArray, info: ModelInfo) -> MLMultiArray? {
        do {
            let provider = try MLDictionaryFeatureProvider(
                dictionary: [info.inputName: MLFeatureValue(multiArray: input)]
            )
            let output = try info.model.prediction(from: provider)
            return output.featureValue(for: info.outputName)?.multiArrayValue
        } catch {
            return nil
        }
    }

    // MARK: - Helpers

    private static func shrinkTileStarts(length: Int, tile: Int) -> [Int] {
        guard length > tile else { return [0] }
        var starts: [Int] = []
        var position = 0
        while position + tile <= length {
            starts.append(position)
            position += tile
        }
        if position < length {
            let last = length - tile
            if starts.last != last {
                starts.append(last)
            }
        }
        return starts.isEmpty ? [0] : starts
    }

    private static func paddedTileStarts(length: Int, block: Int, stride: Int) -> [Int] {
        var starts = [0]
        guard length > block else { return starts }
        var position = 0
        while position + block < length {
            position += stride
            starts.append(position)
        }
        return starts
    }

    private static func rgba(from image: CGImage) -> (pixels: [UInt8], width: Int, height: Int)? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let base = buffer.baseAddress,
                  let context = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: width * 4,
                      space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                          | CGBitmapInfo.byteOrder32Big.rawValue
                  )
            else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? (pixels, width, height) : nil
    }

    private static func makeCGImage(from pixels: [UInt8], width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue)
            .union(.byteOrder32Big)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private static func grayscaleMask(_ pixels: [UInt8], width: Int, height: Int) -> [UInt8]? {
        var mask = [UInt8](repeating: 0, count: width * height)
        var hasGray = false
        for index in 0..<mask.count {
            let offset = index * 4
            let red = Int(pixels[offset])
            let green = Int(pixels[offset + 1])
            let blue = Int(pixels[offset + 2])
            let high = max(red, max(green, blue))
            let low = min(red, min(green, blue))
            if high - low <= 2 {
                mask[index] = 1
                hasGray = true
            }
        }
        return hasGray ? mask : nil
    }

    private static func applyGrayscale(
        _ mask: [UInt8]?,
        to image: inout [UInt8],
        width: Int,
        height: Int,
        sourceWidth: Int,
        scale: Int
    ) {
        guard let mask else { return }
        for y in 0..<height {
            let sourceRow = (y / scale) * sourceWidth
            for x in 0..<width {
                guard mask[sourceRow + x / scale] != 0 else { continue }
                let index = (y * width + x) * 4
                let red = Int(image[index])
                let green = Int(image[index + 1])
                let blue = Int(image[index + 2])
                let luminance = UInt8((54 * red + 183 * green + 19 * blue + 128) >> 8)
                image[index] = luminance
                image[index + 1] = luminance
                image[index + 2] = luminance
            }
        }
    }

    @inline(__always)
    private static func byte(_ value: Float32) -> UInt8 {
        let scaled = value * 255
        if scaled <= 0 { return 0 }
        if scaled >= 255 { return 255 }
        return UInt8(scaled.rounded())
    }

    @inline(__always)
    private static func blend(_ previous: UInt8, _ value: UInt8, _ weight: Float32) -> UInt8 {
        let mixed = Float32(previous) * (1 - weight) + Float32(value) * weight
        if mixed <= 0 { return 0 }
        if mixed >= 255 { return 255 }
        return UInt8(mixed.rounded())
    }
}
