import AVFoundation
import Foundation

/// An interrupted file must be readable before it can become an upload.
enum BusinessMovieValidation {
    static func validate(source: URL, output: URL? = nil) async throws {
        let input = AVURLAsset(url: source)
        let duration = try await input.load(.duration)
        let video = try await input.loadTracks(withMediaType: .video)
        guard duration.seconds.isFinite, duration.seconds > 0, !video.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        guard let output else { return }
        let rendered = AVURLAsset(url: output)
        let outputDuration = try await rendered.load(.duration)
        let outputVideo = try await rendered.loadTracks(withMediaType: .video)
        let inputAudio = try await input.loadTracks(withMediaType: .audio)
        let outputAudio = try await rendered.loadTracks(withMediaType: .audio)
        guard outputDuration.seconds.isFinite, abs(duration.seconds - outputDuration.seconds) < 0.25,
              !outputVideo.isEmpty, inputAudio.isEmpty || !outputAudio.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
    }
}
