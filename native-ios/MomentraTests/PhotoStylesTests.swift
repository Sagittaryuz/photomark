import XCTest
import UIKit
import CoreImage
@testable import Momentra

final class PhotoStylesTests: XCTestCase {
    func testOrderRestoresValidPresetsAndAppendsNewOnesOnce() {
        let order = PhotoStyleOrder.resolve("Noite|Obra|Noite|Removido|Natural")
        XCTAssertEqual(Array(order.prefix(3)), [.night, .jobsite, .natural])
        XCTAssertEqual(Set(order.map(\.rawValue)), Set(MomentraPhotoStyle.allCases.map(\.rawValue)))
        XCTAssertEqual(order.count, MomentraPhotoStyle.allCases.count)
        XCTAssertEqual(PhotoStyleOrder.resolve(PhotoStyleOrder.store(order)), order)
    }

    func testProfessionalGradesMaintainEndpointsAndBoundedColors() {
        let grades = [PhotomarkGrade.night, .jobsite, .cinema, .portrait]
        for grade in grades {
            XCTAssertEqual(grade.color(.zero), .zero)
            XCTAssertEqual(grade.color(SIMD3(repeating: 1)), SIMD3(repeating: 1))
            var previous: Float = -1
            for step in 0...256 {
                let l = grade.tone(Float(step) / 256)
                XCTAssertGreaterThanOrEqual(l, previous - 0.000001)
                XCTAssertTrue(l.isFinite && l >= 0 && l <= 1)
                previous = l
            }
            let saturatedSamples: [SIMD3<Float>] = [
                SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1),
                SIMD3(0.7, 0.3, 0.15), SIMD3(0.96, 0.97, 0.99)
            ]
            for sample in saturatedSamples {
                let result = grade.color(sample)
                for k in 0..<3 {
                    XCTAssertTrue(result[k].isFinite && result[k] >= -0.000001 && result[k] <= 1.000001)
                }
            }
        }
        XCTAssertGreaterThan(PhotomarkGrade.night.tone(0.14), 0.16)
        let gray = PhotomarkGrade.jobsite.color(SIMD3(repeating: 0.35))
        XCTAssertEqual(gray.x, gray.z, accuracy: 0.000001)
    }

    func testUsageRanksActualCapturesAndHonorsManualOrder() {
        let date = Date(timeIntervalSince1970: 100)
        var usage = PhotoStyleOrder.recording(.night, at: date, in: Data())
        usage = PhotoStyleOrder.recording(.portrait, at: date.addingTimeInterval(1), in: usage)
        XCTAssertEqual(PhotoStyleOrder.resolve("", usage: usage).first, .portrait)
        usage = PhotoStyleOrder.recording(.night, at: date.addingTimeInterval(2), in: usage)
        XCTAssertEqual(Array(PhotoStyleOrder.resolve("", usage: usage).prefix(2)), [.night, .portrait])
        XCTAssertEqual(PhotoStyleOrder.resolve("Obra|Retrato", usage: usage).first, .jobsite)
        XCTAssertEqual(PhotoStyleOrder.recording(.disabled, at: date, in: usage), usage)
    }

    func testColorPresetsKeepBlackAndMakeBoundedChanges() {
        let bounds = CGRect(x: 0, y: 0, width: 2, height: 1)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let color = CIImage(color: CIColor(red: 0.35, green: 0.23, blue: 0.15)).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
        let source = color.composited(over: black)
        let context = CIContext(options: [.cacheIntermediates: false])
        func pixels(_ image: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 8)
            bytes.withUnsafeMutableBytes { buffer in
                guard let address = buffer.baseAddress else { return }
                context.render(image, toBitmap: address, rowBytes: 8, bounds: bounds,
                               format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
            return bytes
        }
        let baseline = pixels(source)
        for style in [MomentraPhotoStyle.brilliance, .vivid, .soft, .dramatic, .warm] {
            let result = pixels(style.apply(to: source))
            for channel in 0..<3 {
                XCTAssertLessThanOrEqual(result[channel], 3, "Black level: \(style.rawValue)")
                XCTAssertLessThanOrEqual(abs(Int(result[4 + channel]) - Int(baseline[4 + channel])), 50, "Color: \(style.rawValue)")
            }
            XCTAssertNotEqual(Array(result[4..<7]), Array(baseline[4..<7]), "Style should remain visible: \(style.rawValue)")
        }
        let mono = pixels(MomentraPhotoStyle.mono.apply(to: source))
        XCTAssertLessThanOrEqual(abs(Int(mono[4]) - Int(mono[5])), 1)
        XCTAssertLessThanOrEqual(abs(Int(mono[5]) - Int(mono[6])), 1)
    }

    func testLiveRecipeMatchesCapturedStyle() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 10))
        let source = renderer.image { context in
            UIColor(red: 0.7, green: 0.3, blue: 0.2, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 10))
        }
        let input = try XCTUnwrap(CIImage(image: source))
        let context = CIContext(options: [.cacheIntermediates: false])
        let adjustments = PhotoStyleAdjustments(tone: -25, color: 20, palette: 85)
        for style in MomentraPhotoStyle.allCases {
            let live = style.apply(to: input, adjustments: adjustments)
            let captured = style.apply(to: source, adjustments: adjustments)
            if style == .disabled {
                XCTAssertTrue(live === input)
                XCTAssertTrue(captured === source)
                continue
            }
            let liveImage = try XCTUnwrap(context.createCGImage(live, from: input.extent))
            let liveData = try XCTUnwrap(UIImage(cgImage: liveImage, scale: source.scale, orientation: source.imageOrientation).pngData())
            XCTAssertEqual(liveData, captured.pngData(), "Style \(style.rawValue)")
        }
    }

    func testPreviewFitMirrorsAndFillsTheRequestedBounds() {
        let red = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let blue = CIImage(color: CIColor(red: 0, green: 0, blue: 1)).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
        let image = blue.composited(over: red)
        let mirrored = CameraStylePreviewRenderer.fit(image, to: CGSize(width: 2, height: 1), rotation: 0, mirror: true)
        XCTAssertEqual(mirrored.extent, CGRect(x: 0, y: 0, width: 2, height: 1))
        var bytes = [UInt8](repeating: 0, count: 8)
        bytes.withUnsafeMutableBytes { buffer in
            guard let address = buffer.baseAddress else { return }
            CIContext().render(mirrored, toBitmap: address, rowBytes: 8, bounds: mirrored.extent,
                               format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        }
        XCTAssertGreaterThan(bytes[2], 240)
        XCTAssertGreaterThan(bytes[4], 240)
        let rotated = CameraStylePreviewRenderer.fit(image, to: CGSize(width: 1, height: 2), rotation: 90, mirror: false)
        XCTAssertEqual(rotated.extent, CGRect(x: 0, y: 0, width: 1, height: 2))
    }

    func testNaturalPreservesTheSourceImage() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let source = renderer.image { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        XCTAssertTrue(MomentraPhotoStyle.natural.apply(to: source) === source)
    }

    func testDisabledStyleBypassesSavedAdjustmentsForLiveAndCapturedImages() throws {
        let source = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.darkGray.setFill(); context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let input = try XCTUnwrap(CIImage(image: source))
        let adjustments = PhotoStyleAdjustments(tone: 80, color: -30, palette: 40)
        XCTAssertFalse(MomentraPhotoStyle.disabled.requiresRendering(adjustments: adjustments))
        XCTAssertTrue(MomentraPhotoStyle.disabled.apply(to: input, adjustments: adjustments) === input)
        XCTAssertTrue(MomentraPhotoStyle.disabled.apply(to: source, adjustments: adjustments) === source)
        XCTAssertFalse(CameraStylePreviewRenderer().configure(style: .disabled, adjustments: adjustments, enabled: true))
        XCTAssertTrue(MomentraPhotoStyle.natural.requiresRendering(adjustments: adjustments))
    }

    func testPositiveToneKeepsBlackBlackWhileLighteningMidtones() {
        let extent = CGRect(x: 0, y: 0, width: 2, height: 1)
        let black = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let mid = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25)).cropped(to: CGRect(x: 1, y: 0, width: 1, height: 1))
        let source = mid.composited(over: black)
        let adjusted = MomentraPhotoStyle.natural.apply(to: source, adjustments: .init(tone: 100, color: 0, palette: 100))
        let context = CIContext(options: [.cacheIntermediates: false])
        func pixels(_ image: CIImage) -> [UInt8] {
            var bytes = [UInt8](repeating: 0, count: 8)
            bytes.withUnsafeMutableBytes { buffer in
                guard let address = buffer.baseAddress else { return }
                context.render(image, toBitmap: address, rowBytes: 8, bounds: extent,
                               format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            }
            return bytes
        }
        let baseline = pixels(source), result = pixels(adjusted)
        XCTAssertLessThanOrEqual(result[0], 1)
        XCTAssertLessThanOrEqual(result[1], 1)
        XCTAssertLessThanOrEqual(result[2], 1)
        XCTAssertGreaterThan(result[4], baseline[4])
    }

    func testStylesProduceImagesAtOriginalDimensions() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 10))
        let source = renderer.image { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 12, height: 10)) }
        for style in MomentraPhotoStyle.allCases {
            let output = style.apply(to: source)
            XCTAssertEqual(output.size, source.size, "Style \(style.rawValue)")
            XCTAssertNotNil(output.cgImage)
        }
    }

    func testCustomToneAndPaletteAreAppliedToNaturalStyle() throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8))
        let source = renderer.image { context in
            UIColor(red: 0.7, green: 0.3, blue: 0.1, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        let edited = MomentraPhotoStyle.natural.apply(to: source, adjustments: .init(tone: -60, color: 0, palette: 50))
        XCTAssertEqual(edited.size, source.size)
        XCTAssertNotEqual(try XCTUnwrap(edited.pngData()), try XCTUnwrap(source.pngData()))
    }
}
