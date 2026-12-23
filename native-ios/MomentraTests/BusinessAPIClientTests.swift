import CryptoKit
import XCTest
@testable import Momentra

final class BusinessAPIClientTests: XCTestCase {
    func testOriginalReadRequiresTheFrozenBytesAndUsesAuthorRoute() async throws {
        let capture = UUID(), bytes = Data([1, 2, 3, 4])
        let expected = CloudFileFingerprint(byteCount: Int64(bytes.count),
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.path, "/v1/organizations/org/captures/\(capture.uuidString.lowercased())/original")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": "application/octet-stream"]))
            return (bytes, response)
        }
        let received = try await client.ownCaptureOriginal(organizationID: "org", captureID: capture,
                                                          expected: expected, token: "token")
        XCTAssertEqual(received, bytes)
        let wrong = CloudFileFingerprint(byteCount: expected.byteCount, sha256: String(repeating: "a", count: 64))
        do {
            _ = try await client.ownCaptureOriginal(organizationID: "org", captureID: capture, expected: wrong, token: "token")
            XCTFail("A different original was accepted")
        } catch BusinessAPIClient.Failure.invalidResponse { } catch { XCTFail("Unexpected error") }
    }

    func testOwnCloudReferenceUsesAllPagesAndRejectsOtherAuthor() async throws {
        let organization = UUID(), capture = UUID(), storage = String(repeating: "c", count: 64)
        let fingerprint = CloudFileFingerprint(byteCount: 4, sha256: String(repeating: "a", count: 64))
        let reference = BusinessCloudOnlyReference(id: capture, organizationID: organization, userID: "owner", provider: .googleDrive,
            storageIdentity: storage, createdAt: Date(timeIntervalSince1970: 100),
            profile: .init(id: organization, name: "Equipe", organizationID: organization, scope: "organization"),
            original: fingerprint, stamped: fingerprint)
        func client(author: String, proofProvider: String = "googleDrive", proofIdentity: String? = nil) throws -> BusinessAPIClient {
            try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
                let url = try XCTUnwrap(request.url)
                let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                if url.path.hasSuffix("/mine") {
                    // The organization now uses OneDrive, while the older capture is bound to Google Drive.
                    let body = "{\"organizations\":[{\"id\":\"\(organization.uuidString)\",\"name\":\"Equipe\",\"role\":\"member\",\"photoAssetId\":\"\",\"captureReady\":true,\"profileReady\":true,\"storageIdentity\":\"\(String(repeating: "d", count: 64))\",\"storageProvider\":\"oneDrive\"}]}"
                    return (Data(body.utf8), response)
                }
                let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
                if payload["cursor"] == "" { return (Data(#"{"photos":[],"nextCursor":"next"}"#.utf8), response) }
                XCTAssertEqual(payload["cursor"], "next")
                let body = "{\"photos\":[{\"captureId\":\"\(capture.uuidString)\",\"authorId\":\"\(author)\",\"filename\":\"fixture.jpg\",\"createdAt\":100,\"byteCount\":4,\"sha256\":\"\(fingerprint.sha256)\",\"storageProvider\":\"\(proofProvider)\",\"storageIdentity\":\"\(proofIdentity ?? storage)\"}],\"nextCursor\":\"\"}"
                return (Data(body.utf8), response)
            }
        }
        let match = try await client(author: "owner").confirmsOwnCapture(reference, token: "token")
        let wrong = try await client(author: "other").confirmsOwnCapture(reference, token: "token")
        let wrongProvider = try await client(author: "owner", proofProvider: "oneDrive").confirmsOwnCapture(reference, token: "token")
        let wrongStorage = try await client(author: "owner", proofIdentity: String(repeating: "e", count: 64)).confirmsOwnCapture(reference, token: "token")
        XCTAssertTrue(match)
        XCTAssertFalse(wrong)
        XCTAssertFalse(wrongProvider)
        XCTAssertFalse(wrongStorage)
    }

    func testOwnStampedReadChecksTheExactBytes() async throws {
        let organization = UUID(), capture = UUID(), bytes = Data([1, 2, 3, 4])
        let fingerprint = CloudFileFingerprint(byteCount: Int64(bytes.count),
            sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
        let reference = BusinessCloudOnlyReference(id: capture, organizationID: organization, userID: "owner", provider: .oneDrive,
            storageIdentity: String(repeating: "c", count: 64), createdAt: Date(timeIntervalSince1970: 100),
            profile: .init(id: organization, name: "Equipe", organizationID: organization, scope: "organization"),
            original: fingerprint, stamped: fingerprint)
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertTrue(url.path.hasSuffix("/own-image"))
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["sha256": fingerprint.sha256])
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": "image/jpeg"]))
            return (bytes, response)
        }
        let received = try await client.ownStampedCapture(reference, thumbnail: false, token: "token")
        XCTAssertEqual(received, bytes)
        var wrong = reference
        // A different expected digest is rejected even if the server replies 200.
        wrong = .init(id: capture, organizationID: organization, userID: "owner", provider: .oneDrive,
            storageIdentity: reference.storageIdentity, createdAt: reference.createdAt, profile: reference.profile,
            original: fingerprint, stamped: .init(byteCount: Int64(bytes.count), sha256: String(repeating: "a", count: 64)))
        let unexpected = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil,
                                                       headerFields: ["Content-Type": "image/jpeg"]))
            return (bytes, response)
        }
        do {
            _ = try await unexpected.ownStampedCapture(wrong, thumbnail: false, token: "token")
            XCTFail("Changed bytes were accepted")
        } catch BusinessAPIClient.Failure.invalidResponse { } catch { XCTFail("Unexpected error") }
    }

    func testGoogleCaptureOperationsUseGoogleRoutesAndAppAuthorization() async throws {
        let id = UUID()
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            let path = try XCTUnwrap(request.url?.path)
            XCTAssertTrue(path.contains("/google-captures/"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            if path.hasSuffix("/reserve") {
                let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
                XCTAssertEqual(payload["storageIdentity"] as? String, String(repeating: "b", count: 64))
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            let body = path.hasSuffix("/reserve") ? "{\"captureId\":\"\(id.uuidString)\",\"variant\":\"stamped\",\"state\":\"reserved\"}" : #"{"state":"uploading","nextOffset":0}"#
            return (Data(body.utf8), response)
        }
        let fingerprint = CloudFileFingerprint(byteCount: 1, sha256: String(repeating: "a", count: 64))
        _ = try await client.reserveCapture(organizationID: "org", captureID: id, filename: "photo.jpg", fingerprint: fingerprint, token: "token", provider: .googleDrive, storageIdentity: String(repeating: "b", count: 64))
        _ = try await client.startCaptureUpload(organizationID: "org", captureID: id, variant: "stamped", token: "token", provider: .googleDrive)
        _ = try await client.sendCaptureChunk(organizationID: "org", captureID: id, variant: "stamped", offset: 0, bytes: Data([1]), token: "token", provider: .googleDrive)
        _ = try await client.verifyCapture(organizationID: "org", captureID: id, variant: "stamped", token: "token", provider: .googleDrive)
        _ = try await client.reconcileCapture(organizationID: "org", captureID: id, variant: "stamped", token: "token", provider: .googleDrive)
    }
    func testGoogleMemberProvisioningUsesAuthenticatedIdentityAndProviderToken() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/storage/google-drive/provision-member")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer app-token")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["accessToken": "provider-token"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"ready":true}"#.utf8), response)
        }
        let result = try await client.provisionGoogleMemberStorage(organizationID: "org", accessToken: "provider-token", token: "app-token")
        XCTAssertTrue(result.ready)
    }
    func testGoogleOwnerHierarchyUsesAuthenticatedEndpointWithoutClientPaths() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/storage/google-drive/provision-owner")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String], [:])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"ready":true}"#.utf8), response)
        }
        let result = try await client.provisionGoogleOwnerHierarchy(organizationID: "org", token: "token")
        XCTAssertTrue(result.ready)
    }
    func testGoogleBusinessMemberBindingSendsOnlyProviderToken() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/storage/google-drive/bind-member")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer app-token")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["accessToken": "provider-token"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"linked":true}"#.utf8), response)
        }
        let receipt = try await client.bindMemberGoogleDrive(organizationID: "org", accessToken: "provider-token", token: "app-token")
        XCTAssertTrue(receipt.linked)
    }
    func testGoogleBusinessCredentialUsesAuthenticatedConnectionRoute() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/storage/google-drive/connect")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["refreshToken": "credential"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"connected":true}"#.utf8), response)
        }
        let receipt = try await client.connectGoogleDrive(organizationID: "org", refreshToken: "credential", token: "token")
        XCTAssertTrue(receipt.connected)
        do {
            _ = try await client.connectGoogleDrive(organizationID: "org", refreshToken: "", token: "token")
            XCTFail("Empty credential accepted")
        } catch BusinessAPIClient.Failure.invalidRequest { } catch { XCTFail("Unexpected error") }
    }
    func testHybridDefaultMigrationUsesAuthenticatedOrganizationEndpoint() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/profile/hybrid-default")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            XCTAssertEqual(try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String], [:])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"versionId":"v2"}"#.utf8), response)
        }
        let result = try await client.migrateHybridMapDefault(organizationID: "org", token: "token")
        XCTAssertEqual(result.versionId, "v2")
    }
    func testHistoricalMigrationRequiresExplicitOptIn() {
        XCTAssertFalse(BusinessAPIClient.legacyMigrationEnabled(info: [:]))
        XCTAssertFalse(BusinessAPIClient.legacyMigrationEnabled(info: ["PhotomarkLegacyMigrationEnabled": false]))
        XCTAssertFalse(BusinessAPIClient.legacyMigrationEnabled(info: ["PhotomarkLegacyMigrationEnabled": "true"]))
        XCTAssertTrue(BusinessAPIClient.legacyMigrationEnabled(info: ["PhotomarkLegacyMigrationEnabled": true]))
    }
    func testTeamPhotoListingAndThumbnailUseAuthenticatedBusinessEndpoint() async throws {
        let id = UUID().uuidString
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            let url = try XCTUnwrap(request.url)
            if url.path.hasSuffix("/list") {
                let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
                return (Data("{\"photos\":[{\"captureId\":\"\(id)\",\"authorId\":\"user\",\"filename\":\"photo.jpg\",\"createdAt\":1000,\"byteCount\":10,\"sha256\":\"\(String(repeating: "a", count: 64))\"}],\"nextCursor\":\"\"}".utf8), response)
            }
            XCTAssertTrue(url.path.hasSuffix("/thumbnail"))
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "image/jpeg"]))
            return (Data([1, 2, 3]), response)
        }
        let page = try await client.listTeamPhotos(organizationID: "org", token: "token")
        XCTAssertEqual(page.photos.first?.id, id)
        XCTAssertEqual(page.photos.first?.sha256, String(repeating: "a", count: 64))
        let bytes = try await client.teamPhotoData(organizationID: "org", captureID: id, thumbnail: true, token: "token")
        XCTAssertEqual(bytes, Data([1, 2, 3]))
    }
    func testPhotoChunkIsSentOnlyToBusinessAPI() async throws {
        let id = UUID(), bytes = Data([1, 2, 3])
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.host, "business.example")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/octet-stream")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Upload-Offset"), "0")
            XCTAssertEqual(request.httpBody, bytes)
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"state":"verifying","nextOffset":3}"#.utf8), response)
        }
        let result = try await client.sendCaptureChunk(organizationID: "org", captureID: id, variant: "stamped", offset: 0, bytes: bytes, token: "token")
        XCTAssertEqual(result.state, "verifying")
    }
    func testCaptureReservationSendsFingerprintAndKeepsOriginalIdentifier() async throws {
        let id = UUID()
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/captures/reserve")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(payload["captureId"] as? String, id.uuidString)
            XCTAssertEqual(payload["byteCount"] as? Int, 123)
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data("{\"captureId\":\"\(id.uuidString)\",\"variant\":\"stamped\",\"state\":\"reserved\"}".utf8), response)
        }
        let receipt = try await client.reserveCapture(organizationID: "org", captureID: id, filename: "photo.jpg",
            fingerprint: CloudFileFingerprint(byteCount: 123, sha256: String(repeating: "a", count: 64)), token: "token")
        XCTAssertEqual(receipt.captureId, id.uuidString)
    }
    func testOrganizationDiscoveryUsesAuthenticatedEndpoint() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/mine")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"organizations":[{"id":"org","name":"Equipe","role":"member","photoAssetId":""}]}"#.utf8), response)
        }
        let result = try await client.myOrganizations(token: "token")
        XCTAssertEqual(result.organizations.first?.name, "Equipe")
        XCTAssertNil(result.organizations.first?.storageProvider)
    }
    func testOrganizationStorageSelectionUsesAuthenticatedProviderOnly() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/storage/select")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["storageProvider": "googleDrive"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"storageProvider":"googleDrive"}"#.utf8), response)
        }
        let selected = try await client.selectOrganizationStorage(organizationID: "org", provider: .googleDrive, token: "token")
        XCTAssertEqual(selected.storageProvider, .googleDrive)
    }
    func testMemberListDecodesOnlyServerResponse() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/members/list")
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"members":[{"userId":"member","role":"member","email":"member@example.com"}]}"#.utf8), response)
        }
        let result = try await client.listMembers(organizationID: "org", token: "token")
        XCTAssertEqual(result.members.first?.email, "member@example.com")
    }
    func testInvitationUsesFirebaseTokenAndEncodedPayload() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.absoluteString, "https://business.example/v1/organizations/org-1/invitations")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer signed.token")
            let body = try XCTUnwrap(request.httpBody)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
            XCTAssertEqual(payload, ["email": "member@example.com"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 201, httpVersion: nil, headerFields: nil))
            return (Data(#"{"id":"invitation-1","expiresAt":1800000000000}"#.utf8), response)
        }
        let receipt = try await client.invite(organizationID: "org-1", email: "member@example.com", token: "signed.token")
        XCTAssertEqual(receipt.id, "invitation-1")
    }

    func testRejectsInsecureEndpointAndUnsafeIdentifier() async throws {
        XCTAssertThrowsError(try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "http://example.com"))))
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://example.com"))) { _ in
            XCTFail("Invalid identifiers must not send requests")
            throw BusinessAPIClient.Failure.invalidRequest
        }
        do {
            _ = try await client.invite(organizationID: "../foreign", email: "member@example.com", token: "token")
            XCTFail("Expected invalid request")
        } catch BusinessAPIClient.Failure.invalidRequest { } catch { XCTFail("Unexpected error") }
    }

    func testAssetUploadPreservesImageAndRejectsOversizedInput() async throws {
        let image = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/assets/upload")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload["base64"], image.base64EncodedString())
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 201, httpVersion: nil, headerFields: nil))
            return (Data(#"{"assetId":"logo-1"}"#.utf8), response)
        }
        let receipt = try await client.uploadAsset(organizationID: "org", mimeType: "image/png", imageData: image, token: "token")
        XCTAssertEqual(receipt.assetId, "logo-1")
        do {
            _ = try await client.uploadAsset(organizationID: "org", mimeType: "image/png", imageData: Data(count: 262145), token: "token")
            XCTFail("Expected invalid request")
        } catch BusinessAPIClient.Failure.invalidRequest { } catch { XCTFail("Unexpected error") }
    }

    func testOneDriveConnectionReportsOnlyRecognizedServerDiagnostics() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil))
            return (Data(#"{"error":"provider-token-unavailable"}"#.utf8), response)
        }
        do {
            _ = try await client.connectOneDrive(organizationID: "org", refreshToken: "credential", token: "token")
            XCTFail("Expected provider diagnostic")
        } catch BusinessAPIClient.Failure.microsoftToken { } catch { XCTFail("Unexpected error") }
    }

    func testOneDriveReportsSafeDatabaseFailure() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 503, httpVersion: nil, headerFields: nil))
            return (Data(#"{"error":"business-database-unavailable"}"#.utf8), response)
        }
        do {
            _ = try await client.connectOneDrive(organizationID: "org", refreshToken: "credential", token: "token")
            XCTFail("Expected database diagnostic")
        } catch BusinessAPIClient.Failure.businessDatabase { } catch { XCTFail("Unexpected error") }
    }

    func testOrganizationSettingsAreSentWithoutChangingAccountCredentials() async throws {
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/organizations/org/settings/update")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["name": "Equipe", "contactEmail": "team@example.com", "photoAssetId": "logo-1"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"id":"org","name":"Equipe","contactEmail":"team@example.com","photoAssetId":"logo-1"}"#.utf8), response)
        }
        let settings = try await client.updateOrganization(organizationID: "org", name: "Equipe", contactEmail: "team@example.com", photoAssetID: "logo-1", token: "token")
        XCTAssertEqual(settings.photoAssetId, "logo-1")
    }
    func testRDOEventSendsOnlyOpaqueIDsAndRequiresReceipt() async throws {
        let photo = UUID()
        let client = try BusinessAPIClient(endpoint: XCTUnwrap(URL(string: "https://business.example"))) { request in
            XCTAssertEqual(request.url?.path, "/v1/rdo/photo-event")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token")
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
            XCTAssertEqual(payload, ["photoID": photo.uuidString, "driveFileID": "file-id", "folderID": "folder-id"])
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil))
            return (Data(#"{"accepted":true}"#.utf8), response)
        }
        try await client.notifyRDOPhoto(photoID: photo, driveFileID: "file-id", folderID: "folder-id", token: "token")
    }

}
