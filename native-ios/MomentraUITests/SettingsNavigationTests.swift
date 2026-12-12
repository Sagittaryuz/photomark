import XCTest
import UIKit

final class SettingsNavigationTests: XCTestCase {
    func testStampEditorHeaderDoesNotOverlapProfileControlsAtEitherDetent() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-stamp-editor-layout"]
        app.launch()

        for size in ["médio", "grande"] {
            let launch = app.buttons["Carimbos \(size)"]
            XCTAssertTrue(launch.waitForExistence(timeout: 8))
            launch.tap()
            let back = app.descendants(matching: .any).matching(identifier: "stamp.editor.back").firstMatch.buttons["Voltar"]
            let save = app.descendants(matching: .any).matching(identifier: "stamp.editor.save").firstMatch.buttons["Salvar"]
            let profile = app.descendants(matching: .any).matching(identifier: "stamp.editor.profile").firstMatch
            let addProfile = app.buttons["stamp.editor.create"]
            for control in [back, save, profile, addProfile] {
                XCTAssertTrue(control.waitForExistence(timeout: 8))
                XCTAssertTrue(control.isHittable)
                XCTAssertGreaterThanOrEqual(control.frame.height, 44)
            }
            XCTAssertGreaterThanOrEqual(min(profile.frame.minY, addProfile.frame.minY)
                - max(back.frame.maxY, save.frame.maxY), 4)
            XCTAssertEqual(profile.frame.midY, addProfile.frame.midY, accuracy: 1)
            XCTAssertEqual(back.frame.height, save.frame.height, accuracy: 1)
            XCTAssertFalse(profile.frame.intersects(addProfile.frame))
            let scroll = app.scrollViews["stamp.editor.scroll"]
            XCTAssertTrue(scroll.exists)
            let qrSize = app.sliders["Tamanho do QR Code"]
            for _ in 0..<3 where !qrSize.isHittable { scroll.swipeUp() }
            XCTAssertTrue(qrSize.isHittable)
            XCTAssertTrue(back.isHittable)
            XCTAssertTrue(save.isHittable)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.name = "Editor Carimbos \(size), sem sobreposição"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            back.tap()
            XCTAssertTrue(launch.waitForExistence(timeout: 8))
            XCTAssertTrue(launch.isHittable, "Voltar deve fechar o editor")
            launch.tap()
            XCTAssertTrue(save.waitForExistence(timeout: 8))
            XCTAssertTrue(save.isHittable)
            save.tap()
            XCTAssertTrue(launch.waitForExistence(timeout: 8))
            XCTAssertTrue(launch.isHittable, "Salvar deve fechar o editor")
        }
    }

    func testLongPressOnMapShowsNearbyPhotosThatCanBeOpened() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-map-overlap"]
        app.launch()
        let marker = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery.map.marker.")).firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.70, dy: 0.50)).press(forDuration: 1.4)
        XCTAssertTrue(app.buttons["Fechar fotos da região"].waitForExistence(timeout: 8))
        let photo = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery.map.nearby.photo.")).firstMatch
        guard photo.waitForExistence(timeout: 8) else {
            return XCTFail("Nearby filmstrip did not expose a photo.")
        }
        guard let suffix = photo.identifier.split(separator: ".").last,
              let captureID = UUID(uuidString: String(suffix)) else {
            return XCTFail("Missing capture ID in nearby photo.")
        }
        photo.tap()
        XCTAssertTrue(app.staticTexts["Selecionada \(captureID.uuidString)"].waitForExistence(timeout: 8))
    }
    func testLiveStyleRendersSyntheticFrameOnGPU() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-style-preview"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Quadro apresentado"].waitForExistence(timeout: 20))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Prévia de estilo em tempo real"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testOverlappingMapPhotosRemainAccessible() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-map-overlap"]
        app.launch()
        let marker = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "gallery.map.marker.")).firstMatch
        XCTAssertTrue(marker.waitForExistence(timeout: 15))
        let mapStyle = app.buttons["Tipo de mapa"]
        XCTAssertTrue(mapStyle.waitForExistence(timeout: 5))
        XCTAssertEqual(mapStyle.value as? String, "Híbrido")
        let search = app.buttons["Pesquisar lugar"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        let ready = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: search)
        wait(for: [ready], timeout: 15)
        search.tap()
        guard app.textFields["Endereço ou lugar"].waitForExistence(timeout: 15) else {
            return XCTFail("A busca do mapa não abriu após o toque.")
        }
        app.buttons["Fechar"].tap()
        XCTAssertTrue(marker.waitForExistence(timeout: 5))
        XCTAssertFalse(app.scrollViews["gallery.map.photos"].exists)
        marker.tap()
        let first = app.buttons["gallery.map.photo.00000000-0000-4000-8000-000000000008"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        XCTAssertTrue(app.staticTexts["Selecionada 00000000-0000-4000-8000-000000000008"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Fotos sobrepostas no mapa"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        marker.tap()
        let last = app.buttons["gallery.map.photo.00000000-0000-4000-8000-000000000001"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        XCTAssertTrue(last.isHittable)
        last.tap()
        XCTAssertTrue(app.staticTexts["Selecionada 00000000-0000-4000-8000-000000000001"].waitForExistence(timeout: 5))
    }

    func testSettingsRowsAndCameraSwitchRespond() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "-lastPresentedVersion", "0.1.71"]
        addUIInterruptionMonitor(withDescription: "Permissões do iOS") { alert in
            for title in ["Permitir", "Permitir ao Usar o App", "OK", "Allow", "Allow While Using App"] {
                let button = alert.buttons[title]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()
        let settings = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Configurações")).firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 30))
        settings.tap()

        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Configurações principais"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        for title in ["Câmera", "Layout e perfis", "Armazenamento", "Preferências", "Sobre"] {
            let row = app.buttons[title]
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Linha ausente: \(title)")
            row.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "Linha não abriu: \(title)")
            let submenuScreenshot = XCTAttachment(screenshot: app.screenshot())
            submenuScreenshot.name = "Configurações - \(title)"
            submenuScreenshot.lifetime = .keepAlways
            add(submenuScreenshot)
            if title == "Sobre" {
                XCTAssertTrue(app.staticTexts["Novidades desta versão"].waitForExistence(timeout: 5))
                let firstNews = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "1. ")).firstMatch
                XCTAssertTrue(firstNews.waitForExistence(timeout: 5), "A primeira novidade deve aparecer numerada.")
            }
            if title == "Câmera" {
                let label = app.buttons["Grade"]
                XCTAssertTrue(label.waitForExistence(timeout: 5))
                // The style exposes a named label button and a nested native switch.
                // Scope to the row so the test cannot toggle a different option.
                let row = app.cells.containing(.button, identifier: "Grade").firstMatch
                let grid = row.switches.element(boundBy: 1)
                XCTAssertTrue(grid.waitForExistence(timeout: 5))
                let before = grid.value as? String
                grid.tap()
                let after = before == "1" ? "0" : "1"
                let changed = expectation(for: NSPredicate(format: "value == %@", after), evaluatedWith: grid)
                wait(for: [changed], timeout: 5)
                label.tap()
                if let before {
                    let restored = expectation(for: NSPredicate(format: "value == %@", before), evaluatedWith: grid)
                    wait(for: [restored], timeout: 5)
                }
            }
            if title == "Armazenamento" {
                let sync = app.buttons["Sincronização"]
                XCTAssertTrue(sync.waitForExistence(timeout: 5))
                sync.tap()
                XCTAssertTrue(app.navigationBars["Sincronização"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.buttons["Tentar envios novamente"].waitForExistence(timeout: 5))
                app.navigationBars.buttons.element(boundBy: 0).tap()
                let cache = app.buttons["Uso do cache"]
                XCTAssertTrue(cache.waitForExistence(timeout: 5))
                cache.tap()
                XCTAssertTrue(app.navigationBars["Uso do cache"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.buttons["Limpar cache descartável"].waitForExistence(timeout: 5))
                app.navigationBars.buttons.element(boundBy: 0).tap()
                let addAccount = app.buttons["Adicionar Conta"]
                XCTAssertTrue(addAccount.waitForExistence(timeout: 5))
                addAccount.tap()
                XCTAssertTrue(app.buttons["Google Drive"].waitForExistence(timeout: 5))
                XCTAssertTrue(app.buttons["OneDrive"].exists)
                let providerScreenshot = XCTAttachment(screenshot: app.screenshot())
                providerScreenshot.name = "Adicionar conta"
                providerScreenshot.lifetime = .keepAlways
                add(providerScreenshot)
                app.navigationBars.buttons.element(boundBy: 0).tap()
                XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        }
    }

    func testProfileNameIsVisibleAndCenteredAboveItsButton() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "-lastPresentedVersion", "0.1.89"]
        app.launch()

        let profile = app.buttons["camera.profile.select"]
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
        let badge = app.descendants(matching: .any).matching(identifier: "camera.profile.name").firstMatch
        XCTAssertTrue(badge.waitForExistence(timeout: 8))
        guard let name = profile.value as? String, !name.isEmpty else {
            return XCTFail("O botão do perfil deve informar o nome inteiro.")
        }
        XCTAssertTrue(badge.label.contains(name))
        XCTAssertEqual(badge.frame.midX, profile.frame.midX, accuracy: 2)
        // The accessibility frame differs from the visible capsule edge on iOS 26.
        // Measure the actual pixels, so neither a larger hit area nor an AX inset
        // can make an overlapping ring appear safe.
        let gap = try? visibleCapsuleRingGap(app: app, profile: profile)
        XCTAssertNotNil(gap, "A cápsula e o aro amarelo devem estar visíveis")
        if let gap {
            XCTAssertGreaterThanOrEqual(gap, 2, "A cápsula não pode cobrir o aro")
            XCTAssertLessThanOrEqual(gap, 15, "A cápsula deve ficar próxima do aro")
        }
        XCTAssertTrue(profile.isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Nome do perfil centralizado"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    private func visibleCapsuleRingGap(app: XCUIApplication, profile: XCUIElement) throws -> CGFloat {
        let image = try XCTUnwrap(app.screenshot().image.cgImage)
        let width = image.width, height = image.height
        let screen = app.windows.firstMatch.frame
        let sx = CGFloat(width) / screen.width, sy = CGFloat(height) / screen.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let i = (y * width + x) * 4
            return (Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2]))
        }
        let x = Int((profile.frame.midX - screen.minX) * sx)
        let centreY = (profile.frame.midY - screen.minY) * sy
        let firstY = max(0, Int(centreY - 50 * sy)), lastY = min(height - 1, Int(centreY + 5 * sy))
        let dx = max(1, Int(3 * sx))
        let ringTop = try XCTUnwrap((firstY...lastY).first { y in
            (max(0, x - dx)...min(width - 1, x + dx)).contains { px in
                let (r, g, b) = pixel(px, y)
                return r > 170 && g > 110 && b < 110
            }
        })
        guard ringTop > firstY + 1 else { throw NSError(domain: "ProfileBadgePixels", code: 1) }
        let capsuleBottom = try XCTUnwrap(stride(from: ringTop - 2, through: firstY, by: -1).first { y in
            let (r, g, b) = pixel(x, y)
            return r >= 12 && abs(r - g) <= 6 && abs(g - b) <= 6
        })
        return CGFloat(ringTop - capsuleBottom - 1) / sy
    }

    func testHoldingProfileOpensMenuWithoutChangingProfile() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "-lastPresentedVersion", "0.1.95"]
        app.launch()

        let button = app.buttons["camera.profile.select"]
        XCTAssertTrue(button.waitForExistence(timeout: 20))
        let menuAction = app.buttons["camera.profile.location"]
        button.tap()
        XCTAssertFalse(menuAction.exists)
        let afterTap = button.value as? String
        XCTAssertNotNil(afterTap)
        button.press(forDuration: 0.65)
        XCTAssertTrue(menuAction.waitForExistence(timeout: 5))
        XCTAssertEqual(button.value as? String, afterTap)
    }

    func testCameraOptionsTrayAndMap() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "-lastPresentedVersion", "0.1.71"]
        addUIInterruptionMonitor(withDescription: "Permissões do iOS") { alert in
            for title in ["Permitir", "Permitir ao Usar o App", "OK", "Allow", "Allow While Using App"] {
                let button = alert.buttons[title]
                if button.exists { button.tap(); return true }
            }
            return false
        }
        app.launch()
        let options = app.buttons["camera.options.open"]
        XCTAssertTrue(options.waitForExistence(timeout: 30))
        options.tap()
        let grid = app.buttons["camera.options.grid"]
        if !grid.waitForExistence(timeout: 5) {
            // A simulator has no camera and can show this app alert after the
            // initial tap; dismiss only that known alert and retry the action.
            let cameraUnavailable = app.alerts["Photomark"]
            if cameraUnavailable.staticTexts["Câmera indisponível neste aparelho."].exists {
                cameraUnavailable.buttons["OK"].tap()
                options.tap()
            }
        }
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        let original = grid.value as? String
        XCTAssertTrue(original == "Ativada" || original == "Desativada")
        if original == "Ativada" {
            grid.tap()
            let deactivated = expectation(for: NSPredicate(format: "value == %@", "Desativada"), evaluatedWith: grid)
            wait(for: [deactivated], timeout: 5)
        }
        grid.tap()
        let activated = expectation(for: NSPredicate(format: "value == %@", "Ativada"), evaluatedWith: grid)
        wait(for: [activated], timeout: 5)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Bandeja da câmera"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Fechar"].firstMatch.tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertEqual(options.value as? String, "Ajustes ativos")
        options.tap()
        let styles = app.buttons["camera.options.styles"]
        XCTAssertTrue(styles.waitForExistence(timeout: 5))
        styles.tap()
        let customize = app.buttons["camera.styles.customize"]
        XCTAssertTrue(customize.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["camera.styles.shutter"].exists)
        customize.tap()
        XCTAssertTrue(app.sliders["Paleta"].waitForExistence(timeout: 5))
        let stylesScreenshot = XCTAttachment(screenshot: app.screenshot())
        stylesScreenshot.name = "Personalização dos estilos"
        stylesScreenshot.lifetime = .keepAlways
        add(stylesScreenshot)
        let styleBack = app.buttons["camera.styles.back"]
        XCTAssertTrue(styleBack.waitForExistence(timeout: 5))
        styleBack.tap()
        XCTAssertTrue(customize.waitForExistence(timeout: 5))
        let disabledStyle = app.buttons["camera.style.Desativado"]
        XCTAssertTrue(disabledStyle.waitForExistence(timeout: 5))
        disabledStyle.tap()
        XCTAssertFalse(customize.exists)
        let naturalStyle = app.buttons["camera.style.Natural"]
        XCTAssertTrue(naturalStyle.waitForExistence(timeout: 5))
        naturalStyle.tap()
        XCTAssertTrue(customize.waitForExistence(timeout: 5))
        styleBack.tap()
        app.buttons["camera.options.map"].tap()
        XCTAssertTrue(app.navigationBars["Mapa"].waitForExistence(timeout: 10))
        let mapStyle = app.buttons["Tipo de mapa"]
        XCTAssertTrue(mapStyle.waitForExistence(timeout: 5))
        XCTAssertEqual(mapStyle.value as? String, "Híbrido")
        app.buttons["Pesquisar lugar"].tap()
        XCTAssertTrue(app.textFields["Endereço ou lugar"].waitForExistence(timeout: 5))
        app.buttons["Fechar"].firstMatch.tap()
        app.buttons["Fechar"].firstMatch.tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.tap()
        XCTAssertTrue(app.buttons["camera.options.grid"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.25)).tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["camera.options.grid"].exists)
        options.tap()
        app.buttons["camera.options.styles"].tap()
        XCTAssertTrue(app.buttons["camera.styles.shutter"].waitForExistence(timeout: 5))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.25)).tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["camera.styles.customize"].exists)
        options.tap()
        app.buttons["camera.options.map"].tap()
        XCTAssertTrue(app.navigationBars["Mapa"].waitForExistence(timeout: 10))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.25)).tap()
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Mapa"].exists)
    }
}
