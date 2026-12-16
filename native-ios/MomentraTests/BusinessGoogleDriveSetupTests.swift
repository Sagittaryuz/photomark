import XCTest
@testable import Momentra

final class BusinessGoogleDriveSetupTests: XCTestCase {
    private typealias Setup = BusinessGoogleDriveSetup
    private typealias Reply = (path: String, code: Int, json: String)
    private let active: Reply = ("google-drive/status", 200, #"{"state":"active"}"#)
    private let available: Reply = ("google-drive/status", 200, #"{"state":"available"}"#)
    private let linked: Reply = ("google-drive/status", 200, #"{"state":"linked"}"#)
    private let connect: Reply = ("google-drive/connect", 200, #"{"connected":true}"#)
    private let ready: Reply = ("google-drive/provision-owner", 200, #"{"ready":true}"#)
    private let pending: Reply = ("google-drive/provision-owner", 200, #"{"ready":false}"#)
    private let selected: Reply = ("select", 200, #"{"storageProvider":"googleDrive"}"#)

    private final class Script {
        var replies: [Reply]
        var hasAccess = true
        var revokeAfter: String?
        var delays: [Int] = []
        var phases: [Setup.Step] = []

        init(_ replies: [Reply]) { self.replies = replies }

        func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
            let reply = try XCTUnwrap(replies.first)
            replies.removeFirst()
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(url.absoluteString, "https://business.example/v1/organizations/org/storage/" + reply.path)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer session")
            let body = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
            switch reply.path {
            case "google-drive/connect": XCTAssertEqual(body, ["refreshToken": "synthetic"])
            case "select": XCTAssertEqual(body, ["storageProvider": "googleDrive"])
            default: XCTAssertTrue(body.isEmpty)
            }
            if revokeAfter == reply.path { hasAccess = false }
            if reply.code == 0 { throw URLError(.networkConnectionLost) }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: reply.code, httpVersion: nil, headerFields: nil))
            return (Data(reply.json.utf8), response)
        }

        @MainActor func run(_ action: Setup.Action) async throws -> Setup.State {
            let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example")), transport: send)
            let setup = Setup(api: client, organizationID: "org", token: "session", requireOwner: {
                if !self.hasAccess { throw BusinessAPIClient.Failure.unauthorized }
            }, pause: { self.delays.append($0) })
            return try await setup.run(action) { self.phases.append($0) }
        }
    }

    func testOpenReopenAndVerifyOnlyInspectEvenIfSetupIsIncomplete() async throws {
        let script = Script([active, active, linked, available, ("google-drive/status", 200, #"{"state":"disconnected"}"#)])
        for state in [Setup.State.active, .active, .linked, .available, .disconnected] {
            let value = try await script.run(.inspect)
            XCTAssertEqual(value, state)
        }
        XCTAssertTrue(script.replies.isEmpty)
        XCTAssertEqual(script.phases, Array(repeating: .check, count: 5))
    }

    func testReconnectToActiveDriveDoesNotSelectOrCreateAgain() async throws {
        let script = Script([connect, active])
        let state = try await script.run(.connect(refreshToken: "synthetic"))
        XCTAssertEqual(state, .active)
        XCTAssertEqual(script.phases, [.connect, .check])
        XCTAssertTrue(script.replies.isEmpty)
    }

    func testFailedCheckAfterConnectionDoesNotPromptAnotherWriteOrTrustOldState() async throws {
        let script = Script([active, connect, ("google-drive/status", 503, "{}"), active])
        _ = try await script.run(.inspect)
        do {
            _ = try await script.run(.connect(refreshToken: "synthetic"))
            XCTFail("Verification failure was ignored")
        } catch BusinessAPIClient.Failure.unavailable {}
        XCTAssertEqual(script.phases, [.check, .connect, .check])
        let verified = try await script.run(.inspect)
        XCTAssertEqual(verified, .active)
        XCTAssertTrue(script.replies.isEmpty)
    }

    func testOwnerRevokedWhilePreparingCannotSelectOrReuseConnection() async throws {
        let script = Script([linked, ready])
        script.revokeAfter = ready.path
        do {
            _ = try await script.run(.finish)
            XCTFail("Continued after losing owner scope")
        } catch BusinessAPIClient.Failure.unauthorized {}
        XCTAssertEqual(script.phases, [.check, .prepare])
        XCTAssertTrue(script.replies.isEmpty)
    }

    func testFirstConnectionConfirmsFolderBeforeSelectingAndCanResumeWithoutLogin() async throws {
        let script = Script([connect, linked, pending, ready, available, selected, available, selected])
        let first = try await script.run(.connect(refreshToken: "synthetic"))
        let next = try await script.run(.finish)
        XCTAssertEqual(first, .active)
        XCTAssertEqual(next, .active)
        XCTAssertTrue(script.replies.isEmpty)
        XCTAssertEqual(script.delays, [1])
        XCTAssertEqual(script.phases, [.connect, .check, .prepare, .check, .select, .check, .select])
    }

    func testSlowProvisioningStopsWithoutSwitchingOrReportingSuccess() async throws {
        let script = Script([linked, pending, pending, pending, pending])
        let value = try await script.run(.finish)
        XCTAssertEqual(value, .linked)
        XCTAssertEqual(script.delays, [1, 2, 4])
        XCTAssertTrue(script.replies.isEmpty)
    }

    func testLostSelectionReplyOnlyChecksOnceAndRequiresVerifiedActiveState() async throws {
        for status in [0, 503] {
            for result in [active, available] {
                let script = Script([available, ("select", status, "{}"), result])
                let state = try await script.run(.finish)
                XCTAssertEqual(state, result.json == active.json ? .active : .available)
                XCTAssertEqual(script.phases, [.check, .select, .check])
                XCTAssertTrue(script.replies.isEmpty)
            }
        }
    }

    func testRefusalAndInvalidProviderDoNotFallBackToPriorSuccess() async throws {
        for reply in [("select", 403, "{}"), ("select", 200, #"{"storageProvider":"oneDrive"}"#)] {
            let script = Script([available, reply])
            do {
                _ = try await script.run(.finish)
                XCTFail("Denied or different provider was accepted")
            } catch BusinessAPIClient.Failure.unauthorized { XCTAssertEqual(reply.1, 403) }
              catch BusinessAPIClient.Failure.invalidResponse { XCTAssertEqual(reply.1, 200) }
            XCTAssertEqual(script.phases, [.check, .select])
            XCTAssertTrue(script.replies.isEmpty)
        }
        let script = Script([active, ("google-drive/connect", 409, "{}")])
        _ = try await script.run(.inspect)
        do {
            _ = try await script.run(.connect(refreshToken: "synthetic"))
            XCTFail("Conflicting account was accepted")
        } catch BusinessAPIClient.Failure.storageAccountChangeRequiresMigration {}
        XCTAssertEqual(script.phases, [.check, .connect])
    }

    func testRestrictedFolderAndMissingAuthorizationHaveDifferentOutcomes() async throws {
        for code in [#"{"error":"google-folder-restricted"}"#, #"{"error":"other"}"#] {
            let script = Script([("google-drive/status", 403, code)])
            do {
                _ = try await script.run(.finish)
                XCTFail("Inaccessible folder was accepted")
            } catch BusinessAPIClient.Failure.googleFolderRestricted { XCTAssertTrue(code.contains("google-folder-restricted")) }
              catch BusinessAPIClient.Failure.unauthorized { XCTAssertFalse(code.contains("google-folder-restricted")) }
            XCTAssertEqual(script.phases, [.check])
        }
    }

    func testOwnerChangeAndCancellationDiscardLateReplies() async throws {
        for reply in [active, available] {
            let script = Script([reply])
            script.revokeAfter = reply.path
            do {
                _ = try await script.run(.finish)
                XCTFail("Reused a result after owner change")
            } catch BusinessAPIClient.Failure.unauthorized {}
            XCTAssertEqual(script.phases, [.check])
        }
        let cancelled = Script([])
        do {
            _ = try await Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await cancelled.run(.finish)
            }.value
            XCTFail("Cancelled task sent a request")
        } catch is CancellationError {}
        XCTAssertTrue(cancelled.phases.isEmpty)
    }
}
