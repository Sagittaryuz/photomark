import AVFoundation
import CoreVideo
import Foundation
import XCTest
@testable import Momentra

final class BusinessMovieValidationMacTests: XCTestCase {
    private func movie(at url: URL, duration: Double) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var pixel: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32ARGB, nil, &pixel) == kCVReturnSuccess,
              let pixel else { throw CocoaError(.fileWriteUnknown) }
        for time in [0.0, duration] {
            for _ in 0..<100 where !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 10_000_000) }
            guard input.isReadyForMoreMediaData,
                  adaptor.append(pixel, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
        }
        input.markAsFinished()
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            writer.finishWriting {
                if writer.status == .completed { continuation.resume() }
                else { continuation.resume(throwing: writer.error ?? CocoaError(.fileWriteUnknown)) }
            }
        }
    }

    func testGeneratedMovieAndMatchingExportAreAcceptedButCorruptOrTruncatedFilesAreNot() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source.mov")
        let matching = root.appendingPathComponent("matching.mov")
        let shorter = root.appendingPathComponent("shorter.mov")
        let corrupt = root.appendingPathComponent("corrupt.mov")
        try await movie(at: source, duration: 2)
        try await movie(at: matching, duration: 2)
        try await movie(at: shorter, duration: 0.5)
        try Data([1, 2, 3]).write(to: corrupt)
        try await BusinessMovieValidation.validate(source: source)
        try await BusinessMovieValidation.validate(source: source, output: matching)
        do { try await BusinessMovieValidation.validate(source: source, output: shorter); XCTFail("Duration mismatch") } catch {}
        do { try await BusinessMovieValidation.validate(source: corrupt); XCTFail("Invalid movie") } catch {}
    }
}
