import Foundation
import CoreGraphics
import CoreText
import ImageIO
import Vision

enum ClinicAlbumOCR {
    // Serialize Vision requests, but only give interactive imports user-initiated priority.
    private static let queue = DispatchQueue(label: "org.horosproject.clinic-ocr")
    private static let warmup = Warmup(
        build: ProcessInfo.processInfo.operatingSystemVersionString,
        marker: URL.cachesDirectory.appending(path: Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName,
                                             directoryHint: .isDirectory)
            .appending(path: "ClinicAlbumOCR.warmed"))

    enum Failure: LocalizedError {
        case invalidImage
        case recognitionFailed

        var errorDescription: String? {
            switch self {
            case .invalidImage:
                return "The clipboard image could not be read. Copy the screenshot again and try importing it."
            case .recognitionFailed:
                return "Text recognition could not read this image. Try reading it again, or add patients manually."
            }
        }
    }

    private static func accurateRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        request.automaticallyDetectsLanguage = false
        return request
    }

    static func enqueueWarmup() {
        queue.async(qos: .utility, flags: .enforceQoS) {
            autoreleasepool { warmup.runIfNeeded() }
        }
    }

    struct Warmup {
        let build: String
        let marker: URL

        var completed: Bool {
            (try? String(contentsOf: marker, encoding: .utf8)) == build
        }

        func recordSuccess() {
            try? FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? build.write(to: marker, atomically: true, encoding: .utf8)
        }

        // A blank image may only exercise detection, not the Latin text recognizer.
        func runIfNeeded(perform: (CGImage, VNRecognizeTextRequest) throws -> Bool = { image, request in
            try VNImageRequestHandler(cgImage: image).perform([request])
            return request.results?.isEmpty == false
        }) {
            guard !completed,
                  let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: 380, height: 160, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return }
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, 30, nil),
                .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
            ]
            for (index, name) in ["Example, Alice", "Sample, Bob"].enumerated() {
                context.textPosition = CGPoint(x: 24, y: 100 - 56 * index)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: attributes)), context)
            }
            guard let image = context.makeImage() else { return }
            // Best effort only. A failed warm-up must not disable a real import.
            if (try? perform(image, ClinicAlbumOCR.accurateRequest())) == true {
                recordSuccess()
            }
        }
    }

    static func recognize(_ data: Data) async throws -> [ClinicName] {
        let job = Job()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let names = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[ClinicName], Error>) in
                // A closed preview must finish cancelling before another request starts.
                queue.async(qos: .userInitiated) {
                    do {
                        let names = try autoreleasepool { try job.recognize(data) }
                        // A real import may have finished before the delayed warm-up.
                        if !names.isEmpty, !warmup.completed { warmup.recordSuccess() }
                        continuation.resume(returning: names)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
            try Task.checkCancellation()
            return names
        } onCancel: {
            job.cancel()
        }
    }

    final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        private var activeRequest: VNRecognizeTextRequest?

        func cancel() {
            let request = lock.withLock {
                cancelled = true
                return activeRequest
            }
            request?.cancel()
        }

        private func checkCancellation() throws {
            if lock.withLock({ cancelled }) { throw CancellationError() }
        }

        func recognize(_ data: Data,
            perform: (CGImage, VNRecognizeTextRequest) throws -> Void = { image, request in
                try VNImageRequestHandler(cgImage: image).perform([request])
            }) throws -> [ClinicName] {
            try checkCancellation()
            let image = try ClinicAlbumOCR.preparedImage(data)
            for cpuOnly in [false, true] {
                try checkCancellation()
                do {
                    let request = ClinicAlbumOCR.accurateRequest()
                    try lock.withLock {
                        if cancelled { throw CancellationError() }
                        activeRequest = request
                    }
                    defer { lock.withLock { activeRequest = nil } }
                    if cpuOnly {
                        for (stage, devices) in try request.supportedComputeStageDevices {
                            guard let cpu = devices.first(where: {
                                if case .cpu = $0 { return true }
                                return false
                            }) else { throw Failure.recognitionFailed }
                            request.setComputeDevice(cpu, for: stage)
                        }
                    }
                    try checkCancellation()
                    try perform(image, request)
                    try checkCancellation()
                    return ClinicAlbumOCR.recognizedNames(request.results ?? [])
                } catch {
                    try checkCancellation()
                    if error is CancellationError { throw error }
                    // Let Vision choose hardware first. Retry only a reader initialization failure on CPU.
                    if !cpuOnly && ClinicAlbumOCR.isReaderInitializationFailure(error as NSError) { continue }
                    throw Failure.recognitionFailed
                }
            }
            throw Failure.recognitionFailed
        }
    }

    static func preparedImage(_ data: Data) throws -> CGImage {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 3000
              ] as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw Failure.invalidImage
        }
        // Give Vision owned, decoded RGB pixels, not a lazy image with a display
        // profile or an unusual clipboard pixel format. Composite transparency on white.
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.draw(image, in: bounds)
        guard let prepared = context.makeImage() else { throw Failure.invalidImage }
        return prepared
    }

    private static func isReaderInitializationFailure(_ error: NSError) -> Bool {
        var current = error
        for _ in 0..<8 {
            if current.domain == "TextRecognition.CRImageReaderError", current.code == 1 { return true }
            guard let underlying = current.userInfo[NSUnderlyingErrorKey] as? NSError else { return false }
            current = underlying
        }
        return false
    }

    private static func recognizedNames(_ observations: [VNRecognizedTextObservation]) -> [ClinicName] {
        // Join OCR fragments on the same baseline before pairing names with age/sex lines.
        let ordered = observations.sorted { $0.boundingBox.midY > $1.boundingBox.midY }
        var lines: [[VNRecognizedTextObservation]] = []
        for observation in ordered {
            if let last = lines.last, let first = last.first,
               abs(first.boundingBox.midY - observation.boundingBox.midY) < min(first.boundingBox.height, observation.boundingBox.height) * 0.45 {
                lines[lines.count - 1].append(observation)
            } else { lines.append([observation]) }
        }
        return ClinicAlbumMatching.names(from: lines.map { line in
            let texts = line.sorted { $0.boundingBox.minX < $1.boundingBox.minX }.compactMap { $0.topCandidates(1).first }
            return (texts.map(\.string).joined(separator: " "), texts.map(\.confidence).min() ?? 0)
        })
    }
}
