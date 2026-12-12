import XCTest
import UIKit
@testable import Momentra

final class StampPositionRenderTests: XCTestCase {
    func testEditorPreviewMatchesExportForOriginalAndFixedLayouts() throws {
        let size = StampEditorPreviewRenderer.size
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let white = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }
        let input = try XCTUnwrap(white.jpegData(compressionQuality: 1))
        let logo = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 40), format: format).image { context in
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 80, height: 40))
        }
        let map = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format).image { context in
            UIColor.green.setFill(); context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        func pixels(_ image: UIImage) throws -> [UInt8] {
            let cg = try XCTUnwrap(image.cgImage)
            var bytes = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let context = try XCTUnwrap(CGContext(data: &bytes, width: cg.width, height: cg.height, bitsPerComponent: 8,
                bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return bytes
        }
        for mode in 0..<3 {
            var layout = StampLayout()
            layout.showsMap = true; layout.showsLogo = true; layout.showsInformation = true
            if mode == 1 { layout.mode = .separate }
            if mode == 2 { layout.selectTemplate(.workReport) }
            let snapshot = StampEditorPreviewRenderer.snapshot(layout: layout, logo: logo, extraLogos: [], date: Date(timeIntervalSince1970: 1_700_000_000))
            let overlay = try XCTUnwrap(StampEditorPreviewRenderer.overlay(snapshot: snapshot, map: map))
            let preview = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                white.draw(in: CGRect(origin: .zero, size: size))
                overlay.draw(in: CGRect(origin: .zero, size: size))
            }
            let exported = try XCTUnwrap(StampRenderer.render(input, aspect: nil, snapshot: snapshot, map: map, address: StampEditorPreviewRenderer.address))
            let actual = try XCTUnwrap(UIImage(data: exported))
            let expectedBytes = try pixels(preview), actualBytes = try pixels(actual)
            XCTAssertEqual(expectedBytes.count, actualBytes.count)
            let total = zip(expectedBytes, actualBytes).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) }
            XCTAssertLessThan(total / Double(expectedBytes.count), 5, "JPEG compression may differ slightly, but layout must match")
        }
    }

    func testStampCanAlignLeftOrRightWithoutLeavingImage() throws {
        let size = CGSize(width: 400, height: 600)
        let left = try XCTUnwrap(StampRenderer.stampBox(imageSize: size, height: 100, margin: 10, horizontal: "left", position: "top"))
        let right = try XCTUnwrap(StampRenderer.stampBox(imageSize: size, height: 100, margin: 10, horizontal: "right", position: "bottom"))
        let full = try XCTUnwrap(StampRenderer.stampBox(imageSize: size, height: 100, margin: 10, horizontal: "auto", position: "bottom"))
        XCTAssertEqual(left.minX, 10)
        XCTAssertEqual(left.minY, 10)
        XCTAssertEqual(right.maxX, 390)
        XCTAssertEqual(right.maxY, 590)
        XCTAssertLessThan(left.width, full.width)
        XCTAssertEqual(full.width, 380)
    }

    func testLongStampShrinksInsteadOfBeingClipped() throws {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let text = String(repeating: "Endereço com informações completas de localização e data. ", count: 8) as NSString
        let layout = try XCTUnwrap(StampRenderer.fitText(text, width: 150, maxHeight: 200, initialSize: 24, style: "system", paragraph: paragraph))
        XCTAssertLessThan(layout.font.pointSize, 24)
        XCTAssertLessThanOrEqual(layout.height, 200)
        XCTAssertNil(StampRenderer.fitText(String(repeating: "dados ", count: 10_000) as NSString,
            width: 20, maxHeight: 10, initialSize: 12, style: "system", paragraph: paragraph))
    }

    func testHorizontalAlignmentChangesRenderedPhoto() throws {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        let base = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 600), format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        }
        let input = try XCTUnwrap(base.jpegData(compressionQuality: 1))
        func darkCounts(_ horizontal: String) throws -> (Int, Int) {
            let snapshot = StampSnapshot(capturedAt: Date(), gpsEnabled: false, horizontal: horizontal, location: nil, heading: nil)
            let data = try XCTUnwrap(StampRenderer.render(input, aspect: .standard, snapshot: snapshot))
            let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            func count(_ x: Int) -> Int {
                (0..<image.height).filter { y in
                    let p = (y * image.width + x) * 4
                    return pixels[p] < 150 && pixels[p+1] < 150 && pixels[p+2] < 150
                }.count
            }
            return (count(20), count(380))
        }
        let left = try darkCounts("left")
        let right = try darkCounts("right")
        XCTAssertGreaterThan(left.0, left.1 + 10)
        XCTAssertGreaterThan(right.1, right.0 + 10)
    }

    func testRenderedStampMovesBetweenTopAndBottom() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let size = CGSize(width: 400, height: 600)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill(); context.fill(CGRect(origin: .zero, size: size))
            UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 40, width: 400, height: 8))
        }
        let input = try XCTUnwrap(image.jpegData(compressionQuality: 1))
        func counts(_ position: String) throws -> (red: [Int], dark: [Int]) {
            let snapshot = StampSnapshot(capturedAt: Date(), gpsEnabled: false, position: position, location: nil, heading: nil)
            let data = try XCTUnwrap(StampRenderer.render(input, aspect: .standard, snapshot: snapshot))
            let cg = try XCTUnwrap(UIImage(data: data)?.cgImage)
            var pixels = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let context = try XCTUnwrap(CGContext(data: &pixels, width: cg.width, height: cg.height, bitsPerComponent: 8,
                bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            var red = [0, 0], dark = [0, 0]
            for y in 0..<cg.height {
                let half = y < cg.height / 2 ? 0 : 1
                for x in 0..<cg.width {
                    let p = (y * cg.width + x) * 4
                    if pixels[p] > 180 && pixels[p+1] < 80 && pixels[p+2] < 80 { red[half] += 1 }
                    if pixels[p] < 150 && pixels[p+1] < 150 && pixels[p+2] < 150 { dark[half] += 1 }
                }
            }
            return (red, dark)
        }
        let top = try counts("top")
        let bottom = try counts("bottom")
        let topHalf = top.red[0] > top.red[1] ? 0 : 1
        let bottomHalf = 1 - topHalf
        XCTAssertGreaterThan(top.red[topHalf], 100)
        XCTAssertGreaterThan(top.dark[topHalf], top.dark[bottomHalf] + 500)
        XCTAssertGreaterThan(bottom.dark[bottomHalf], bottom.dark[topHalf] + 500)
    }
}
