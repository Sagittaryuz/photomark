import CoreGraphics
import XCTest
@testable import Momentra

final class GalleryVisualSearchTests: XCTestCase {
    func testBrazilianVocabularyAndExactTokens() {
        XCTAssertEqual(GalleryVisualVocabulary.query("CAMINHÃO de concreto, despejando concreto"),
                       ["caminhao", "concreto", "despejando"])
        XCTAssertEqual(GalleryVisualVocabulary.query("pickup truck BRANCA"), ["caminhonete", "branco"])
        let item = GalleryVisualFeatures(colors: ["amarelo"], labels: [["tractor"]].map {
            GalleryVisualVocabulary.query($0.joined())
        }, phrases: nil)
        XCTAssertTrue(item.matches(GalleryVisualVocabulary.query("tratores")))
        XCTAssertTrue(item.matches(GalleryVisualVocabulary.query("amarela")))
        XCTAssertFalse(item.matches(GalleryVisualVocabulary.query("trato")))
    }

    func testSameObjectMustHaveTheColorAndAction() {
        let phrases = ["trator amarelo", "árvore verde", "caminhonete branca",
                       "homem trabalhando na forma", "caminhão de concreto parado"]
        let item = GalleryVisualFeatures(colors: ["verde", "amarelo", "branco"],
                                         labels: [], phrases: phrases.map(GalleryVisualVocabulary.query))
        for query in ["trator amarelo", "caminhonete BRANCA", "homem trabalhando"] {
            XCTAssertTrue(item.matches(GalleryVisualVocabulary.query(query)), query)
        }
        for query in ["trator verde", "caminhão de concreto despejando concreto", "mulher trabalhando"] {
            XCTAssertFalse(item.matches(GalleryVisualVocabulary.query(query)), query)
        }
        let active = GalleryVisualFeatures(colors: [], labels: [],
                phrases: [GalleryVisualVocabulary.query("caminhão betoneira despejando concreto")])
        XCTAssertTrue(active.matches(GalleryVisualVocabulary.query("caminhão de concreto despejando concreto")))
    }

    func testUnavailableSemanticEngineDoesNotGuessRelations() {
        let item = GalleryVisualFeatures(colors: ["verde"], labels: [["trator"]], phrases: nil)
        let query = GalleryVisualVocabulary.query("trator verde")
        XCTAssertFalse(item.canAnswer(query))
        XCTAssertFalse(item.matches(query))
    }

    func testColorSamplingFindsAPatchButNotASinglePixel() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                             bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 0, green: 0.2, blue: 0.9, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        ctx.setFillColor(red: 1, green: 0.9, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 30, y: 30, width: 1, height: 1))
        XCTAssertEqual(GalleryVisualInspector.colors(in: try XCTUnwrap(ctx.makeImage()), stamped: false), ["azul"])
        ctx.fill(CGRect(x: 20, y: 20, width: 20, height: 20))
        XCTAssertEqual(GalleryVisualInspector.colors(in: try XCTUnwrap(ctx.makeImage()), stamped: true), ["azul", "amarelo"])
    }

    func testWeekOfSemanticPhotosWithNoVisionLabelsPersistsWithoutExclusiveAccessConflict() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let index = GalleryVisualIndex(cacheURL: url)
        let query = GalleryVisualVocabulary.query("homem trabalhando")
        let description = GalleryVisualVocabulary.query("homem trabalhando na forma")
        let oldLabels: [Set<String>] = [["pessoa"]]

        for day in 0..<7 {
            for photo in 0..<12 {
                let key = "\(day)/\(photo)"
                if photo == 0 {
                    await index.record(.init(colors: ["verde"], labels: oldLabels, phrases: nil), for: key)
                }
                await index.record(.init(colors: ["verde"], labels: nil, phrases: [description]), for: key)
            }
        }
        await index.flush()
        let reopened = GalleryVisualIndex(cacheURL: url)
        let cached = await reopened.snapshot()
        XCTAssertEqual(cached.count, 84)
        XCTAssertEqual(cached.values.filter { $0.matches(query) }.count, 84)
        XCTAssertEqual(cached["0/0"]?.labels, oldLabels)
        XCTAssertNil(cached["0/1"]?.labels)
    }

    func testCacheKeyScopesTheSameIDBySourceAndRevision() {
        XCTAssertNotEqual(GalleryVisualIndex.key(for: "local/a|v1"), GalleryVisualIndex.key(for: "cloud/a|v1"))
        XCTAssertNotEqual(GalleryVisualIndex.key(for: "cloud/a|v1"), GalleryVisualIndex.key(for: "cloud/a|v2"))
        XCTAssertEqual(GalleryVisualIndex.key(for: "local/a|v1").count, 64)
    }
}
