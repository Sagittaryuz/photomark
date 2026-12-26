import XCTest

final class PhotoInformationLocalizationTests: XCTestCase {
    func testInformationRemainsPortugueseWithEnglishDeviceAndCanBeReopened() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-photo-info-ptbr", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let lens = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "câmera frontal")).firstMatch
        XCTAssertTrue(lens.waitForExistence(timeout: 30))
        XCTAssertTrue(lens.label.contains("2,715 mm"))
        let date = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "dezembro")).firstMatch
        XCTAssertTrue(date.exists)
        XCTAssertFalse(date.label.lowercased().contains("december"))
        XCTAssertTrue(app.staticTexts["12 MP • 4032 × 3024 • 2,7 MB"].exists)

        let screen = XCTAttachment(screenshot: app.screenshot())
        screen.name = "Informações sintéticas em português"
        screen.lifetime = .keepAlways
        add(screen)
        app.swipeUp()
        app.swipeDown()
        let close = app.buttons["Fechar informações"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        let open = app.buttons["Abrir informações"]
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.tap()
        XCTAssertTrue(lens.waitForExistence(timeout: 5))
    }
}
