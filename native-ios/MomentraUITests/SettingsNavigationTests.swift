import XCTest

final class SettingsNavigationTests: XCTestCase {
    func testScreenAwakeWhileCameraVisibleAndRestoredInGallery() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-profile-cycle"]
        addUIInterruptionMonitor(withDescription: "Câmera do simulador") { alert in
            for title in ["Permitir", "Permitir ao Usar o App", "OK", "Allow", "Allow While Using App"] {
                if alert.buttons[title].exists { alert.buttons[title].tap(); return true }
            }
            return false
        }
        app.launch()
        let camera = app.otherElements["debug.camera.screen-awake"]
        XCTAssertTrue(camera.waitForExistence(timeout: 30))
        if app.alerts.buttons["OK"].waitForExistence(timeout: 3) { app.alerts.buttons["OK"].tap() }
        expectation(for: NSPredicate(format: "value == %@", "Ativa"), evaluatedWith: camera)
        waitForExpectations(timeout: 20)

        app.buttons["Abrir capturas"].tap()
        let gallery = app.otherElements["debug.gallery.screen-awake"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "value == %@", "Normal"), evaluatedWith: gallery)
        waitForExpectations(timeout: 10)

        app.buttons["Fechar galeria"].tap()
        XCTAssertTrue(camera.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "value == %@", "Ativa"), evaluatedWith: camera)
        waitForExpectations(timeout: 10)
    }

    func testLockedVideoRouteOpensVideoWithoutStartingRecording() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-profile-cycle", "--test-locked-video-route"]
        addUIInterruptionMonitor(withDescription: "Câmera do simulador") { alert in
            for title in ["Permitir", "Permitir ao Usar o App", "OK", "Allow", "Allow While Using App"] {
                if alert.buttons[title].exists { alert.buttons[title].tap(); return true }
            }
            return false
        }
        app.launch()
        if app.alerts.buttons["OK"].waitForExistence(timeout: 5) { app.alerts.buttons["OK"].tap() }
        XCTAssertTrue(app.buttons["Gravar vídeo"].waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["Parar gravação"].exists)
    }

    func testLockedSettingsRouteOpensTheSameSettingsAndReturnsToCamera() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-profile-cycle", "--test-locked-settings-route"]
        addUIInterruptionMonitor(withDescription: "Permissão da câmera") { alert in
            for title in ["Permitir", "Permitir ao Usar o App", "OK", "Allow", "Allow While Using App"] {
                if alert.buttons[title].exists { alert.buttons[title].tap(); return true }
            }
            return false
        }
        app.launch()
        if app.alerts.buttons["OK"].waitForExistence(timeout: 3) { app.alerts.buttons["OK"].tap() }
        XCTAssertTrue(app.navigationBars["Configurações"].waitForExistence(timeout: 30))
        let done = app.buttons["Concluído"]
        XCTAssertTrue(done.waitForExistence(timeout: 10))
        done.tap()
        XCTAssertTrue(app.buttons["camera.profile.select"].waitForExistence(timeout: 15))
    }

    func testLockedPhotoReviewCanCancelAndConfirmPersonalWithoutAStamp() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-locked-review"]
        app.launch()
        let capture = app.buttons["locked.review.item"]
        XCTAssertTrue(capture.waitForExistence(timeout: 20))
        capture.tap()
        let personal = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Padrão")).firstMatch
        XCTAssertTrue(personal.waitForExistence(timeout: 10))
        personal.tap()
        XCTAssertTrue(app.staticTexts["Somente neste aparelho"].waitForExistence(timeout: 5))
        let confirm = app.buttons["Confirmar perfil e destino"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 10))
        confirm.tap()
        app.buttons["Cancelar"].tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        let local = app.buttons["Confirmar neste aparelho"]
        XCTAssertTrue(local.waitForExistence(timeout: 5))
        local.tap()
        XCTAssertTrue(app.staticTexts["Nenhuma foto aguardando confirmação."].waitForExistence(timeout: 20))
    }

    func testCameraProfileTapCyclesAndHoldKeepsSelection() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-profile-cycle"]
        addUIInterruptionMonitor(withDescription: "Câmera do simulador") { alert in
            for title in ["Permitir", "Permitir ao Usar o App", "OK", "Allow", "Allow While Using App"] {
                if alert.buttons[title].exists { alert.buttons[title].tap(); return true }
            }
            return false
        }
        app.launch()
        let button = app.buttons["camera.profile.select"]
        XCTAssertTrue(button.waitForExistence(timeout: 30))
        if app.alerts.buttons["OK"].waitForExistence(timeout: 3) { app.alerts.buttons["OK"].tap() }
        let defaultValue = NSPredicate(format: "value == %@", "Padrão")
        expectation(for: defaultValue, evaluatedWith: button)
        waitForExpectations(timeout: 20)
        for name in ["Teste A", "Teste B", "Padrão"] {
            button.tap()
            expectation(for: NSPredicate(format: "value == %@", name), evaluatedWith: button)
            waitForExpectations(timeout: 8)
        }
        button.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["camera.profile.location"].waitForExistence(timeout: 8))
        XCTAssertEqual(button.value as? String, "Padrão")
    }
    func testCameraGalleryTapOpensAndReopens() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
        app.launch()
        let gallery = app.buttons["Abrir capturas"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 30))
        for _ in 0..<2 {
            XCTAssertTrue(gallery.isHittable)
            gallery.tap()
            let close = app.buttons["Fechar galeria"]
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Capturas"].exists)
            close.tap()
            XCTAssertTrue(gallery.waitForExistence(timeout: 10))
        }
    }

    func testCameraGalleryMatchesFlipButtonSize() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
        app.launch()
        let gallery = app.buttons["Abrir capturas"]
        let flip = app.buttons["Trocar câmera"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 30))
        XCTAssertTrue(flip.waitForExistence(timeout: 10))
        XCTAssertEqual(gallery.frame.width, flip.frame.width, accuracy: 2)
        XCTAssertEqual(gallery.frame.height, flip.frame.height, accuracy: 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Botões da galeria e inversão"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testHoldingEmptyCameraGalleryDoesNotOpenGalleryAndNextTapDoes() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
        app.launch()
        let gallery = app.buttons["Abrir capturas"]
        XCTAssertTrue(gallery.waitForExistence(timeout: 30))
        gallery.press(forDuration: 0.6)
        XCTAssertFalse(app.buttons["Fechar galeria"].exists)
        gallery.tap()
        XCTAssertTrue(app.buttons["Fechar galeria"].waitForExistence(timeout: 10))
    }
    func testStampEditorHeaderDoesNotOverlapProfileControlsAtEitherDetent() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-stamp-editor-layout"]
        app.launch()

        for size in ["médio", "grande"] {
            let launch = app.buttons["Carimbos \(size)"]
            XCTAssertTrue(launch.waitForExistence(timeout: 8))
            launch.tap()
            let back = app.buttons["Voltar"]
            let save = app.buttons["Salvar"]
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
    func testMapTodayMarkerOpensOlderPhotosOnlyInLocalHistory() {
        let app = XCUIApplication()
        app.launchArguments += ["--test-map-today-history"]
        app.launch()
        let todayID = "00000000-0000-4000-8000-000000000001"
        let oldID = "00000000-0000-4000-8000-000000000002"
        let marker = app.buttons["gallery.map.marker.\(todayID)"]
        XCTAssertTrue(marker.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["gallery.map.marker.\(oldID)"].exists)
        marker.press(forDuration: 1.4)
        let older = app.descendants(matching: .any)["gallery.map.nearby.photo.\(oldID)"]
        XCTAssertTrue(older.waitForExistence(timeout: 8))
        older.tap()
        XCTAssertTrue(app.staticTexts["Selecionada \(oldID)"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["gallery.map.marker.\(oldID)"].exists)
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
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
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
        // First-launch camera permission and the simulator's unavailable-camera
        // alert can consume the original tap while their monitors dismiss them.
        // Retry the same user action only when the app is still on the camera.
        if !app.navigationBars["Configurações"].waitForExistence(timeout: 3), settings.exists {
            settings.tap()
        }
        XCTAssertTrue(app.navigationBars["Configurações"].waitForExistence(timeout: 10))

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

    func testProfileButtonHasNoVisibleNameAndRemainsAccessible() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
        app.launch()

        let profile = app.buttons["camera.profile.select"]
        XCTAssertTrue(profile.waitForExistence(timeout: 20))
        if app.alerts.buttons["OK"].waitForExistence(timeout: 3) { app.alerts.buttons["OK"].tap() }
        let options = app.buttons["camera.options.open"]
        XCTAssertTrue(options.waitForExistence(timeout: 8))
        XCTAssertTrue(options.isHittable)
        XCTAssertLessThan(options.frame.maxX, app.frame.midX)
        XCTAssertGreaterThan(profile.frame.minX, app.frame.midX)
        XCTAssertEqual(profile.frame.midY, options.frame.midY, accuracy: 1)
        let badge = app.descendants(matching: .any).matching(identifier: "camera.profile.name").firstMatch
        XCTAssertFalse(badge.exists)
        guard let name = profile.value as? String, !name.isEmpty else {
            return XCTFail("O botão do perfil deve informar o nome inteiro.")
        }
        XCTAssertTrue(profile.isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Controles de câmera sem nome visível"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testHoldingProfileOpensMenuWithoutChangingProfile() {
        let app = XCUIApplication()
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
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
        app.launchArguments += ["-welcomeCompletedV1", "YES", "--test-skip-release-news"]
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
