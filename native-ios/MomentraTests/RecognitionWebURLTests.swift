import XCTest
@testable import Momentra

final class RecognitionWebURLTests: XCTestCase {
    func testOnlyExplicitWebAddressesOpenAsLinks() {
        for value in ["https://example.test/path?q=a%20b&b=2#target", "http://sub.example.test:8080/",
                      "https://EXAMPLE.test/a%2Fb?x=1&x=2", "https://192.0.2.1/", "https://[2001:db8::1]/",
                      "https://example.test/" + String(repeating: "q", count: 2100) + "?end=yes"] {
            XCTAssertEqual(RecognitionWebURL.parse(value)?.absoluteString, value)
        }
        XCTAssertEqual(RecognitionWebURL("https://WWW.example.test/path?q=test#fragment")?.domain, "www.example.test")
        for value in ["www.example.test", "//example.test", "javascript:alert(1)", "file:///a",
                      "mailto:test@example.test", "https://user:password@example.test", "https://@example.test",
                      "https://", "https:///abc", "https://a..test", "https://-a.test/",
                      "https://a-.test", "https://bad_host.test", "https://wrong.test:65536",
                      "http://bad.test:0", "https://bad.test:", "https://bad.test:a", "https://x.test/a b",
                      "https://bad.test/%zz", "https://a.test\\@b.test", "https://a.test/\nmore",
                      " https://a.test", "https://a%2etest", "https://127.1", "https://0x7f000001",
                      "https://[:::1]", "https://999.0.0.1", "texto detectado", "WIFI:S:example;;"] {
            XCTAssertNil(RecognitionWebURL.parse(value), value)
        }
    }

    func testDismissAndSwitchWithoutOpeningAnotherCode() {
        var tracker = LiveQRTracker()
        let first = LiveQRHit(value: "https://a.test/x", rect: CGRect(x: 1, y: 1, width: 40, height: 40))
        let second = LiveQRHit(value: "https://b.test/y", rect: CGRect(x: 1, y: 1, width: 20, height: 20))
        XCTAssertNil(tracker.destination(for: first.value))
        tracker.update([second, first])
        XCTAssertEqual(tracker.destination(for: first.value)?.absoluteString, first.value)
        tracker.dismiss(first.value)
        XCTAssertNil(tracker.destination(for: first.value))
        XCTAssertTrue(tracker.suppressesText)
        tracker.update([first])
        tracker.update([])
        tracker.update([first])
        XCTAssertNil(tracker.current)
        tracker.update([second])
        tracker.dismiss(first.value)
        XCTAssertEqual(tracker.current, second)
        XCTAssertNil(tracker.destination(for: first.value))
        tracker.update([])
        tracker.update([])
        tracker.update([])
        XCTAssertNil(tracker.current)
        tracker.update([first])
        tracker.dismiss(first.value)
        for _ in 0..<3 { tracker.update([]) }
        tracker.update([first])
        XCTAssertEqual(tracker.current, first)
        let note = LiveQRHit(value: "Anotação", rect: first.rect)
        tracker.update([note])
        XCTAssertEqual(tracker.current?.value, note.value)
        XCTAssertNil(tracker.destination(for: note.value))
    }

    func testVisionPreviewMapping() {
        let box = CGRect(x: 0.2, y: 0.6, width: 0.2, height: 0.2)
        let size = CGSize(width: 400, height: 600)
        for (rotation, x, y): (CGFloat, CGFloat, CGFloat) in [(0,120,180), (90,420,120), (180,280,420), (270,180,280)] {
            let target = rotation == 90 || rotation == 270 ? CGSize(width: 600, height: 400) : size
            for mirror in [true, false] {
                let rect = LiveQRGeometry.project(box, buffer: size, preview: target, rotation: rotation, mirror: mirror)
                XCTAssertEqual(rect?.midX ?? -1, mirror ? target.width - x : x, accuracy: 0.001)
                XCTAssertEqual(rect?.midY ?? -1, y, accuracy: 0.001)
            }
        }
        let square = CGSize(width: 400, height: 400)
        let cropped = LiveQRGeometry.project(box, buffer: size, preview: square, rotation: 0, mirror: false)
        XCTAssertEqual(cropped?.midY ?? -1, 80, accuracy: 0.001)
        XCTAssertNil(LiveQRGeometry.project(CGRect(x: 0, y: 0, width: 0.1, height: 0.1),
            buffer: size, preview: square, rotation: 0, mirror: false))
        for width: CGFloat in [320, 390, 402, 440] {
            for ratio: CGFloat in [1, 4.0 / 3, 16.0 / 9] {
                let preview = CGRect(x: 0, y: 60, width: width, height: width * ratio)
                for zoom in [true, false] {
                    let point = LiveQRGeometry.capsuleCenter(preview: preview, shutterTop: preview.maxY, hasZoom: zoom)
                    XCTAssertEqual(point.x, preview.midX)
                    XCTAssertTrue(point.y + 22 <= preview.maxY - (zoom ? 70 : 16))
                    XCTAssertTrue(point.y - 22 >= preview.minY)
                }
            }
        }
    }
}
