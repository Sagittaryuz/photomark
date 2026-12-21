import AVFoundation
import CoreImage
import UIKit

private final class AVVideoExportSession: VideoExportSessionProtocol {
    private let exporter: AVAssetExportSession
    init(_ exporter: sending AVAssetExportSession) { self.exporter = exporter }
    func start(completion: @escaping @Sendable () -> Void) { exporter.exportAsynchronously(completionHandler: completion) }
    func cancel() { exporter.cancelExport() }
    func checkResult() throws {
        guard exporter.status == .completed else { throw exporter.error ?? VideoStampRenderer.Failure.incomplete }
    }
}

enum VideoStampRenderer {
    enum Failure: Error { case missingVideo, invalidSize, overlay, exporter, outputExists, incomplete }

    static func previewComposition(asset: AVAsset, snapshot: StampSnapshot,
                                   map: UIImage?, address: String?) async throws -> AVVideoComposition {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.missingVideo }
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rect = CGRect(origin: .zero, size: natural).applying(transform).standardized
        let size = CGSize(width: abs(rect.width).rounded(), height: abs(rect.height).rounded())
        guard size.width > 0, size.height > 0, size.width <= 10000, size.height <= 10000 else { throw Failure.invalidSize }
        guard let image = StampRenderer.overlay(size: size, snapshot: snapshot, map: map, address: address),
              let cgImage = image.cgImage else { throw Failure.overlay }
        let stamp = CIImage(cgImage: cgImage)
        return AVVideoComposition(asset: asset, applyingCIFiltersWithHandler: { request in
            let extent = request.sourceImage.extent
            let overlay = stamp.transformed(by: CGAffineTransform(translationX: extent.minX, y: extent.minY))
            request.finish(with: overlay.composited(over: request.sourceImage).cropped(to: extent), context: nil)
        })
    }

    /// The source is never removed. A completed output is published only after
    /// checking duration, video and audio track presence.
    static func export(source: URL, destination: URL, snapshot: StampSnapshot,
                       map: UIImage?, address: String?) async throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw Failure.outputExists }
        let asset = AVURLAsset(url: source)
        let composition = try await previewComposition(asset: asset, snapshot: snapshot, map: map, address: address)
        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality),
              exporter.supportedFileTypes.contains(.mov) else { throw Failure.exporter }
        let directory = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let temporary = directory.appendingPathComponent("." + UUID().uuidString + ".partial.mov")
        defer { try? FileManager.default.removeItem(at: temporary) }
        exporter.outputURL = temporary
        exporter.outputFileType = .mov
        exporter.videoComposition = composition
        if snapshot.forecast != nil, snapshot.layout.showsInformation {
            let credit = AVMutableMetadataItem()
            credit.identifier = .commonIdentifierDescription
            credit.value = "https://momentra-camera.vercel.app/privacidade.html#creditos" as NSString
            exporter.metadata = ((try? await asset.load(.metadata)) ?? []) + [credit]
        }
        try Task.checkCancellation()
        try await VideoExportOperation.perform(session: AVVideoExportSession(exporter))
        try Task.checkCancellation()
        let finished = AVURLAsset(url: temporary)
        let sourceDuration = try await asset.load(.duration)
        let outputDuration = try await finished.load(.duration)
        let inputAudio = try await asset.loadTracks(withMediaType: .audio)
        let outputAudio = try await finished.loadTracks(withMediaType: .audio)
        let outputVideo = try await finished.loadTracks(withMediaType: .video)
        guard !outputVideo.isEmpty, (inputAudio.isEmpty || !outputAudio.isEmpty),
              sourceDuration.seconds.isFinite, outputDuration.seconds.isFinite,
              abs(sourceDuration.seconds - outputDuration.seconds) < 0.25 else { throw Failure.incomplete }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: destination)
        try? (destination as NSURL).setResourceValue(URLFileProtection.completeUntilFirstUserAuthentication,
                                                    forKey: .fileProtectionKey)
    }
}
