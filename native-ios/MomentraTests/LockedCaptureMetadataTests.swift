import XCTest
@testable import Momentra

@available(iOS 18.0, *)
final class LockedCaptureMetadataTests: XCTestCase {
    @MainActor
    func testCaptureIntentRequestsCameraWhenAppIsAlreadyOpen() async throws {
        let received = expectation(description: "Pedido para abrir câmera")
        let token = NotificationCenter.default.addObserver(forName: .momentraOpenCamera, object: nil, queue: nil) { _ in
            received.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }
        _ = try await MomentraCaptureIntent().perform()
        await fulfillment(of: [received], timeout: 1)
    }

    func testLegacyContextStillDecodesWithoutNewFields() throws {
        let context = MomentraCaptureContext(stampEnabled: true, gpsEnabled: false, title: "perfil antigo",
            note: "", compact: false, position: "bottom", horizontal: "auto", longDate: false,
            fontStyle: "system", aspect: "4:3", saveToPhotos: true,
            profileID: UUID(), profileName: "Padrão", cloudOwnerHash: CloudCaptureQueue.ownerHash("person-a"))
        let encoded = try JSONEncoder().encode(context)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "profileID")
        object.removeValue(forKey: "profileName")
        object.removeValue(forKey: "cloudOwnerHash")
        object.removeValue(forKey: "layoutData")
        object.removeValue(forKey: "hasLogo")
        object.removeValue(forKey: "showsGrid")
        object.removeValue(forKey: "mirrorFrontPhoto")
        object.removeValue(forKey: "requiresUnlockedStampCompletion")
        let legacy = try JSONDecoder().decode(MomentraCaptureContext.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.profileID)
        XCTAssertNil(legacy.profileName)
        XCTAssertNil(legacy.cloudOwnerHash)
        XCTAssertNil(legacy.layoutData)
        XCTAssertNil(legacy.hasLogo)
        XCTAssertNil(legacy.requiresUnlockedProfileResolution)
        XCTAssertNil(legacy.profileScope)
        XCTAssertNil(legacy.showsGrid)
        XCTAssertNil(legacy.mirrorFrontPhoto)
        XCTAssertNil(legacy.requiresUnlockedStampCompletion)
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(legacy))
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(nil))
    }

    func testLayoutFitsAndRoundTripsThroughCaptureContext() throws {
        var layout = StampLayout()
        layout.mode = .separate
        layout.informationSize = 1.5
        let layoutData = try JSONEncoder().encode(layout)
        XCTAssertLessThanOrEqual(layoutData.count, 2000)
        let context = MomentraCaptureContext(stampEnabled: true, gpsEnabled: false, title: "", note: "",
            compact: false, position: "bottom", horizontal: "auto", longDate: false, fontStyle: "system",
            aspect: "4:3", saveToPhotos: false, profileID: UUID(), profileName: "Padrão",
            cloudOwnerHash: CloudCaptureQueue.ownerHash("person-a"), layoutData: layoutData,
            requiresUnlockedProfileResolution: true, showsGrid: true, mirrorFrontPhoto: true)
        let encoded = try JSONEncoder().encode(context)
        XCTAssertLessThan(encoded.count, 4096)
        let decoded = try JSONDecoder().decode(MomentraCaptureContext.self, from: encoded)
        XCTAssertEqual(decoded.requiresUnlockedProfileResolution, true)
        XCTAssertEqual(decoded.showsGrid, true)
        XCTAssertEqual(decoded.mirrorFrontPhoto, true)
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(decoded))
        let recovered = try JSONDecoder().decode(StampLayout.self, from: XCTUnwrap(decoded.layoutData))
        XCTAssertEqual(recovered.mode, .separate)
        XCTAssertEqual(recovered.informationSize, 1.5)
    }

    func testOnlyExplicitlyResolvedProfileRoutesLockedCapture() {
        var context = MomentraCaptureContext(stampEnabled: true, gpsEnabled: false, title: "", note: "",
            compact: false, position: "bottom", horizontal: "auto", longDate: false,
            fontStyle: "system", aspect: "4:3", saveToPhotos: true)
        context.requiresUnlockedProfileResolution = false
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(context)) // older snapshot cannot prove stamp completeness
        context.requiresUnlockedStampCompletion = false
        XCTAssertEqual(LockedProfileResolutionPolicy.verifiedCaptureContext(context), context)
        context.requiresUnlockedStampCompletion = true
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(context))
        context.requiresUnlockedStampCompletion = false
        context.requiresUnlockedProfileResolution = true
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(context))
    }

    func testUnresolvedCaptureKeepsVerifiedLocalCopiesWithoutCloudOrProfile() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let metadataDir = session.appendingPathComponent("Metadata")
        let processed = session.appendingPathComponent("Processed")
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
        let id = UUID()
        let file = id.uuidString + ".jpg"
        let original = Data("local-original".utf8)
        let copy = Data("local-processed".utf8)
        try original.write(to: session.appendingPathComponent(file))
        try copy.write(to: processed.appendingPathComponent(file))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: Date(),
            profileID: nil, profileName: nil, cloudOwnerHash: nil)
        try JSONEncoder().encode(metadata).write(to: metadataDir.appendingPathComponent(id.uuidString + ".json"))
        LockedCaptureImporter.copyFiles(from: session, to: root.appendingPathComponent("Originals"))
        LockedCaptureImporter.copyFiles(from: processed, to: root.appendingPathComponent("Processed"))
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root,
            allowedCloudOwnerHash: CloudCaptureQueue.ownerHash("work-account"), preserveLegacy: true), 0)
        XCTAssertNil(PhotoProfileIndex.load(root: root).captures[id])
        XCTAssertTrue(LockedCaptureImporter.sessionIsSafelyImported(session, root: root,
            allowedCloudOwnerHash: nil, preserveLegacy: true))
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Originals").appendingPathComponent(file)), original)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Processed").appendingPathComponent(file)), copy)
    }

    func testNewUnresolvedCaptureHasDurableProvenanceBeforeSessionCanBeInvalidated() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let metadataDir = session.appendingPathComponent("Metadata")
        let processed = session.appendingPathComponent("Processed")
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
        let id = UUID(), name = id.uuidString + ".jpg"
        let original = Data("synthetic-original".utf8), output = Data("synthetic-processed".utf8)
        try original.write(to: session.appendingPathComponent(name))
        try output.write(to: processed.appendingPathComponent(name))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: Date(timeIntervalSince1970: 1234),
            profileID: nil, profileName: nil, cloudOwnerHash: nil, profileReviewRequired: true, captureAspect: "4:3",
            location: .init(latitude: -17, longitude: -51, accuracy: 10, timestamp: Date(timeIntervalSince1970: 1230)))
        try JSONEncoder().encode(metadata).write(to: metadataDir.appendingPathComponent(id.uuidString + ".json"))
        LockedCaptureImporter.copyFiles(from: session, to: root.appendingPathComponent("Originals"))
        LockedCaptureImporter.copyFiles(from: processed, to: root.appendingPathComponent("Processed"))
        XCTAssertFalse(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: nil))
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: nil), 0)
        let review = try LockedCaptureReviewStore.read(id, root: root)
        XCTAssertEqual(review.id, id)
        XCTAssertEqual(review.capturedAt, metadata.capturedAt)
        XCTAssertEqual(review.aspect, "4:3")
        XCTAssertEqual(review.location, metadata.location)
        XCTAssertTrue(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: nil))
        XCTAssertNil(PhotoProfileIndex.load(root: root).captures[id])
        XCTAssertTrue(try CloudArchiveJournal(root: root).ids().isEmpty)
        XCTAssertTrue(try BusinessArchiveJournal(root: root).ids().isEmpty)
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: nil), 0)
        XCTAssertEqual(try LockedCaptureReviewStore.read(id, root: root), review)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Originals").appendingPathComponent(name)), original)
        XCTAssertEqual(try Data(contentsOf: root.appendingPathComponent("Processed").appendingPathComponent(name)), output)
    }

    func testReviewMarkerRejectsAttributedOrInvalidMetadata() {
        let id = UUID()
        var metadata = LockedCaptureMetadata(captureID: id, capturedAt: Date(), profileID: nil,
            profileName: nil, cloudOwnerHash: nil, profileReviewRequired: true, captureAspect: "4:3")
        XCTAssertTrue(metadata.isValid(for: id))
        metadata.captureAspect = "2:1"
        XCTAssertFalse(metadata.isValid(for: id))
        metadata.captureAspect = nil
        XCTAssertFalse(metadata.isValid(for: id))
        let attributed = LockedCaptureMetadata(captureID: id, capturedAt: Date(), profileID: UUID(),
            profileName: "Outra origem", cloudOwnerHash: nil, profileScope: "local",
            profileReviewRequired: true, captureAspect: "4:3")
        XCTAssertFalse(attributed.isValid(for: id))
        metadata.captureAspect = "4:3"
        metadata.location = .init(latitude: -91, longitude: 0, accuracy: 3, timestamp: metadata.capturedAt)
        XCTAssertFalse(metadata.isValid(for: id))
        metadata.location = .init(latitude: -17, longitude: -51, accuracy: 3,
                                  timestamp: metadata.capturedAt.addingTimeInterval(-61))
        XCTAssertFalse(metadata.isValid(for: id))
    }

    func testMetadataRejectsInvalidAccountAndBoundsProfileName() {
        let id = UUID()
        let longName = String(repeating: "👨‍👩‍👧‍👦", count: 80)
        let safeName = LockedCaptureMetadata.safeProfileName(longName)
        XCTAssertLessThanOrEqual(safeName.utf8.count, 240)
        let invalid = LockedCaptureMetadata(captureID: id, capturedAt: Date(), profileID: UUID(),
                                            profileName: safeName, cloudOwnerHash: "invalid")
        XCTAssertFalse(invalid.isValid(for: id))
    }

    func testLockedCaptureIsBoundToProfileAndMatchingCloudAccount() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let id = UUID(), profileID = UUID(), hash = CloudCaptureQueue.ownerHash("person-a")
        let sourceProcessed = session.appendingPathComponent("Processed")
        let metadataDir = session.appendingPathComponent("Metadata")
        try FileManager.default.createDirectory(at: sourceProcessed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        let name = id.uuidString + ".jpg"
        try Data("original".utf8).write(to: session.appendingPathComponent(name))
        try Data("stamped".utf8).write(to: sourceProcessed.appendingPathComponent(name))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: Date(timeIntervalSince1970: 1000),
                                             profileID: profileID, profileName: "Obra", cloudOwnerHash: hash)
        try JSONEncoder().encode(metadata).write(to: metadataDir.appendingPathComponent(id.uuidString + ".json"))
        LockedCaptureImporter.copyFiles(from: session, to: root.appendingPathComponent("Originals"))
        LockedCaptureImporter.copyFiles(from: sourceProcessed, to: root.appendingPathComponent("Processed"))
        let result = LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: hash)
        XCTAssertEqual(result, 1)
        let queue = CloudCaptureQueue(directory: root.appendingPathComponent("CloudPending"))
        XCTAssertEqual(try queue.entry(id: id).phase, .ready)
        XCTAssertEqual(PhotoProfileIndex.load(root: root).captures[id]?.id, profileID)
        XCTAssertNil(PhotoProfileIndex.load(root: root).captures[id]?.scope)
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.appendingPathComponent(name).path))
        XCTAssertTrue(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: hash))
        let unexpected = session.appendingPathComponent("unrecognized.dat")
        try Data("keep".utf8).write(to: unexpected)
        XCTAssertFalse(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: hash))
        try FileManager.default.removeItem(at: unexpected)
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: hash), 1)
        XCTAssertEqual(try queue.entries(ownerHash: hash).count, 1)
    }

    func testExplicitLocalScopeSurvivesLockedCaptureImportAndLegacyRemainsUnknown() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let metadataDir = session.appendingPathComponent("Metadata")
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        let profileID = UUID(), id = UUID(), filename = id.uuidString + ".jpg"
        try Data("original".utf8).write(to: session.appendingPathComponent(filename))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: Date(), profileID: profileID,
            profileName: "Padrão", cloudOwnerHash: nil, profileScope: "local")
        let decoded = try JSONDecoder().decode(LockedCaptureMetadata.self, from: JSONEncoder().encode(metadata))
        XCTAssertTrue(decoded.isValid(for: id))
        try JSONEncoder().encode(decoded).write(to: metadataDir.appendingPathComponent(id.uuidString + ".json"))
        LockedCaptureImporter.copyFiles(from: session, to: root.appendingPathComponent("Originals"))
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: nil), 0)
        let tag = try XCTUnwrap(PhotoProfileIndex.load(root: root).captures[id])
        XCTAssertEqual(tag, CaptureProfileTag(id: profileID, name: "Padrão", scope: "local"))
        XCTAssertNil(tag.organizationID)
        XCTAssertTrue(PhotoProfileIndex.permitsPersonalBatch(captureID: id, profileID: profileID, requireRecord: true, root: root))
    }

    func testVerifiedUnstampedLockedCaptureKeepsItsRecordedLocationInIndex() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let metadataDir = session.appendingPathComponent("Metadata")
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        let date = Date(timeIntervalSince1970: 1_700_000_000), id = UUID(), profileID = UUID()
        let name = id.uuidString + ".jpg"
        try Data("synthetic original".utf8).write(to: session.appendingPathComponent(name))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: date, profileID: profileID,
            profileName: "Padrão", cloudOwnerHash: nil, profileScope: "local",
            location: .init(latitude: -17, longitude: -51, accuracy: 12, timestamp: date))
        try JSONEncoder().encode(metadata).write(to: metadataDir.appendingPathComponent(id.uuidString + ".json"))
        LockedCaptureImporter.copyFiles(from: session, to: root.appendingPathComponent("Originals"))
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: nil), 0)
        let lookup = PhotoProfileIndex.load(root: root)
        XCTAssertEqual(lookup.captures[id]?.scope, "local")
        XCTAssertEqual(lookup.locations[id]?.latitude, -17)
        XCTAssertEqual(lookup.locations[id]?.longitude, -51)
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.appendingPathComponent(name).path))
    }

    func testLockedContextRejectsOrganizationOrInvalidExplicitScope() throws {
        var context = MomentraCaptureContext(stampEnabled: false, gpsEnabled: false, title: "", note: "",
            compact: false, position: "bottom", horizontal: "auto", longDate: false,
            fontStyle: "system", aspect: "4:3", saveToPhotos: true,
            profileID: UUID(), profileName: "Padrão", requiresUnlockedProfileResolution: false, profileScope: "local",
            requiresUnlockedStampCompletion: false)
        let decoded = try JSONDecoder().decode(MomentraCaptureContext.self, from: JSONEncoder().encode(context))
        XCTAssertEqual(LockedProfileResolutionPolicy.verifiedCaptureContext(decoded)?.profileScope, "local")
        context.profileScope = "organization"
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(context))
        context.profileScope = "invalid"
        XCTAssertNil(LockedProfileResolutionPolicy.verifiedCaptureContext(context))
        let id = UUID()
        let invalid = LockedCaptureMetadata(captureID: id, capturedAt: Date(), profileID: context.profileID,
            profileName: context.profileName, cloudOwnerHash: nil, profileScope: "organization")
        XCTAssertFalse(invalid.isValid(for: id))
    }

    func testMismatchedCopyOrAccountCannotQueueForCloud() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let id = UUID(), owner = CloudCaptureQueue.ownerHash("person-a")
        let sourceProcessed = session.appendingPathComponent("Processed")
        let metadataDir = session.appendingPathComponent("Metadata")
        try FileManager.default.createDirectory(at: sourceProcessed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        let name = id.uuidString + ".jpg"
        try Data("original".utf8).write(to: session.appendingPathComponent(name))
        try Data("stamped".utf8).write(to: sourceProcessed.appendingPathComponent(name))
        let metadata = LockedCaptureMetadata(captureID: id, capturedAt: Date(), profileID: UUID(),
                                             profileName: "Padrão", cloudOwnerHash: owner)
        try JSONEncoder().encode(metadata).write(to: metadataDir.appendingPathComponent(id.uuidString + ".json"))
        LockedCaptureImporter.copyFiles(from: session, to: root.appendingPathComponent("Originals"))
        LockedCaptureImporter.copyFiles(from: sourceProcessed, to: root.appendingPathComponent("Processed"))
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root,
                       allowedCloudOwnerHash: CloudCaptureQueue.ownerHash("person-b")), 0)
        try Data("changed".utf8).write(to: root.appendingPathComponent("Originals").appendingPathComponent(name))
        XCTAssertFalse(LockedCaptureImporter.sessionIsSafelyImported(session, root: root, allowedCloudOwnerHash: owner))
        XCTAssertEqual(LockedCaptureImporter.importMetadata(from: session, to: root, allowedCloudOwnerHash: owner), 0)
        XCTAssertTrue(try CloudCaptureQueue(directory: root.appendingPathComponent("CloudPending")).entries(ownerHash: owner).isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.appendingPathComponent(name).path))
    }
    func testCleanedCloudCaptureIsNotReimportedFromLockedSession() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let session = base.appendingPathComponent("session"), root = base.appendingPathComponent("app")
        let id = UUID(), owner = "person-a", name = id.uuidString + ".jpg"
        let processed = session.appendingPathComponent("Processed")
        try FileManager.default.createDirectory(at: processed, withIntermediateDirectories: true)
        try Data("original".utf8).write(to: session.appendingPathComponent(name))
        try Data("stamped".utf8).write(to: processed.appendingPathComponent(name))
        let queue = CloudCaptureQueue(directory: root.appendingPathComponent("CloudPending"))
        let originalsDir = root.appendingPathComponent("Originals"), processedDir = root.appendingPathComponent("Processed")
        LockedCaptureImporter.copyFiles(from: session, to: originalsDir, cloudQueue: queue)
        LockedCaptureImporter.copyFiles(from: processed, to: processedDir, cloudQueue: queue)
        let localOriginal = originalsDir.appendingPathComponent(name), localStamped = processedDir.appendingPathComponent(name)
        try queue.enqueue(id: id, owner: owner, originalExtension: "jpg")
        try queue.markReady(id: id, original: localOriginal, processed: localStamped)
        try queue.markVerified(id: id, originalMediaID: "original-id", processedMediaID: "stamped-id")
        try queue.beginCleanup(id: id, owner: owner)
        try FileManager.default.removeItem(at: localOriginal)
        LockedCaptureImporter.copyFiles(from: session, to: originalsDir, cloudQueue: queue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: localOriginal.path))
        try FileManager.default.removeItem(at: localStamped)
        try queue.finishCleanup(id: id, owner: owner)
        LockedCaptureImporter.copyFiles(from: session, to: originalsDir, cloudQueue: queue)
        LockedCaptureImporter.copyFiles(from: processed, to: processedDir, cloudQueue: queue)
        XCTAssertFalse(FileManager.default.fileExists(atPath: localOriginal.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: localStamped.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: session.appendingPathComponent(name).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: processed.appendingPathComponent(name).path))
    }

}
