import XCTest
import UIKit
@testable import Momentra

final class GalleryPhotoReaderTests: XCTestCase {
    private func jpeg() throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40), format: format).image { context in
            UIColor.systemBlue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 40))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
    }

    @MainActor func testLatePhotoFromPreviousOwnerCannotReplaceCurrentPhoto() async throws {
        let bytes = try jpeg()
        let reader = GalleryPhotoReader()
        let old = GalleryPhotoReader.Request(storage: "photo", version: "1", destinations: [], owner: "owner-a", retry: 0)
        let current = GalleryPhotoReader.Request(storage: "photo", version: "1", destinations: [], owner: "owner-b", retry: 0)
        let slow = Task { @MainActor in
            await reader.load(old) {
                try await Task.sleep(for: .milliseconds(150))
                return try await GalleryOpenedPhoto.decode(bytes, name: "old.jpg", variant: nil, availability: .cloud)
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        await reader.load(current) {
            try await GalleryOpenedPhoto.decode(bytes, name: "current.jpg", variant: nil, availability: .cloud)
        }
        await slow.value
        XCTAssertEqual(reader.request, current)
        XCTAssertEqual(reader.loaded?.filename, "current.jpg")
    }

    @MainActor func testRemovingAccessCancelsTheVisibleResultEvenIfReadFinishesLate() async throws {
        let bytes = try jpeg()
        let reader = GalleryPhotoReader()
        let request = GalleryPhotoReader.Request(storage: "photo", version: "1", destinations: [], owner: "owner-a", retry: 0)
        let slow = Task { @MainActor in
            await reader.load(request) {
                try await Task.sleep(for: .milliseconds(120))
                return try await GalleryOpenedPhoto.decode(bytes, name: "old.jpg", variant: nil, availability: .cloud)
            }
        }
        try await Task.sleep(for: .milliseconds(15))
        await reader.load(nil) { throw CancellationError() }
        await slow.value
        XCTAssertNil(reader.request)
        XCTAssertNil(reader.loaded)
    }
}
