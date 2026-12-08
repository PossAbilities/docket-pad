import ImageIO
import UIKit
import Vision

/// Reads the writing in photos or scans of paper notes: with Claude when an API key is set
/// in Settings, otherwise on the device with Vision.
enum PhotoTextReader {
    static func readLines(from images: [UIImage]) async throws -> [String] {
        if ClaudePhotoReader.isConfigured {
            return try await ClaudePhotoReader.readLines(from: images)
        }
        return try await readOnDevice(images)
    }

    static func readOnDevice(_ images: [UIImage]) async throws -> [String] {
        var all: [String] = []
        for (index, image) in images.enumerated() {
            let lines = try await readLines(from: image)
            if index > 0, !lines.isEmpty, !all.isEmpty { all.append("") }
            all.append(contentsOf: lines)
        }
        return all
    }

    static func readLines(from image: UIImage) async throws -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["en-GB", "en-US"]
            try VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:]).perform([request])
            let observations = request.results ?? []
            return PhotoTextReader.order(observations.compactMap { observation in
                observation.topCandidates(1).first.map { (box: observation.boundingBox, text: $0.string) }
            })
        }.value
    }

    /// Top to bottom; pieces on the same line join left to right, and a bigger gap
    /// than usual between lines becomes a blank line (a new paragraph).
    static func order(_ pieces: [(box: CGRect, text: String)]) -> [String] {
        guard !pieces.isEmpty else { return [] }
        // Vision's origin is bottom-left.
        let sorted = pieces.sorted { $0.box.midY > $1.box.midY }
        var rows: [[(box: CGRect, text: String)]] = []
        for piece in sorted {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < min(last.box.height, piece.box.height) * 0.5 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        let heights = rows.compactMap { $0.first?.box.height }.sorted()
        let typical = heights[heights.count / 2]

        var lines: [String] = []
        var previousMidY: CGFloat?
        for row in rows {
            let text = row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
            let midY = row[0].box.midY
            if let previous = previousMidY, previous - midY > typical * 2.4 { lines.append("") }
            lines.append(text)
            previousMidY = midY
        }
        return lines
    }
}

extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
