import XCTest
@testable import Momentra

@MainActor
final class GalleryDuplicateTests: XCTestCase {
    func testThumbnailShowsOneLocalIconAndKeepsCloudDestinations() {
        let app = GalleryItem.StorageBadge(id: "local/momentra", origin: .local, label: "Photomark")
        let photos = GalleryItem.StorageBadge(id: "local/photos", origin: .local, label: "Fotos")
        let drive = GalleryItem.StorageBadge(id: "google/a", origin: .google, label: "Drive A")
        let otherDrive = GalleryItem.StorageBadge(id: "google/b", origin: .google, label: "Drive B")
        let oneDrive = GalleryItem.StorageBadge(id: "oneDrive/c", origin: .oneDrive, label: "OneDrive")

        XCTAssertEqual(GalleryItem.thumbnailBadges([app]).map(\.id), [app.id])
        XCTAssertEqual(GalleryItem.thumbnailBadges([photos]).map(\.id), [photos.id])
        XCTAssertEqual(GalleryItem.thumbnailBadges([app, drive, photos, otherDrive, oneDrive]).map(\.id),
                       [app.id, drive.id, otherDrive.id, oneDrive.id])
        XCTAssertEqual(GalleryItem.thumbnailBadges([photos, app]).map(\.id), [photos.id])
        XCTAssertEqual(GalleryItem.thumbnailBadges([drive, oneDrive]).map(\.id), [drive.id, oneDrive.id])
    }

    func testAmbiguousProfileUUIDRequiresMatchingScope() {
        let profileID = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        func item(_ scope: String?) -> GalleryItem {
            let id = UUID()
            let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/" + id.uuidString + ".jpg"), isVideo: false, isProcessed: true, date: date)
            return GalleryItem(source: .capture(file), date: date,
                               profile: CaptureProfileTag(id: profileID, name: "Obra", scope: scope))
        }
        let local = item("local"), organization = item("organization"), unknown = item(nil)
        let source = [local, organization, unknown]
        XCTAssertEqual(GalleryItem.grouped(source, origin: nil, profile: profileID, profileScope: "local", requiresKnownScope: true).map(\.id), [local.id])
        XCTAssertEqual(GalleryItem.grouped(source, origin: nil, profile: profileID, profileScope: "organization", requiresKnownScope: true).map(\.id), [organization.id])
        XCTAssertEqual(GalleryItem.grouped(source, origin: nil, profile: profileID, profileScope: "local").count, 2)
        XCTAssertEqual(GalleryItem.grouped(source, origin: nil, profile: profileID).count, 3)
    }

    func testPersonalVideoRemainsInLocalProfileWhenUUIDCollides() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let captureID = UUID(), profileID = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        try PhotoProfileIndex.register(captureID: captureID,
            profile: CaptureProfileTag(id: profileID, name: "Padrão", scope: "local"), captureDate: date, root: root)
        let profile = try XCTUnwrap(PhotoProfileIndex.load(root: root).captures[captureID])
        let file = OriginalFile(url: URL(fileURLWithPath: "/Originals/" + captureID.uuidString + ".mov"),
                                isVideo: true, isProcessed: false, date: date)
        let item = GalleryItem(source: .capture(file), date: date, profile: profile)
        XCTAssertEqual(GalleryItem.grouped([item], origin: nil, profile: profileID, profileScope: "local", requiresKnownScope: true).count, 1)
        XCTAssertTrue(GalleryItem.grouped([item], origin: nil, profile: profileID, profileScope: "organization", requiresKnownScope: true).isEmpty)
    }

    func testRemovedLocalStampLeavesIndexedCaptureVisibleWithoutAssigningOrganization() throws {
        let defaultsName = "GalleryRemovedProfile." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StampProfilesStore(defaults: defaults)
        XCTAssertTrue(store.create(named: "JMD Hamoa"))
        let oldID = store.selectedID, captureID = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let source = root.appendingPathComponent(captureID.uuidString + ".jpg")
        let bytes = Data("synthetic photograph".utf8)
        try bytes.write(to: source)
        try PhotoProfileIndex.register(captureID: captureID,
            profile: CaptureProfileTag(id: oldID, name: "JMD Hamoa"), captureDate: date, root: root)
        store.removeSelected()
        XCTAssertEqual(try Data(contentsOf: source), bytes)
        let organizationID = UUID()
        store.replaceOrganizationProfiles([(organizationID: organizationID.uuidString, profile: StampProfile(name: "JMD Hamoa"))])
        let tag = try XCTUnwrap(PhotoProfileIndex.load(root: root).captures[captureID])
        XCTAssertNil(tag.scope)
        XCTAssertNil(tag.organizationID)
        let file = OriginalFile(url: source, isVideo: false, isProcessed: true, date: date)
        let item = GalleryItem(source: .capture(file), date: date, profile: tag)
        XCTAssertEqual(GalleryItem.grouped([item], origin: nil, profile: nil).count, 1)
        XCTAssertEqual(GalleryItem.historicalProfiles([item], localIDs: Set(store.profiles.map(\.id)), personalID: store.personalID).map(\.id), [oldID])
        XCTAssertEqual(GalleryItem.grouped([item], origin: nil, profile: oldID, profileScope: "unscoped", requiresKnownScope: true).count, 1)
        XCTAssertTrue(GalleryItem.grouped([item], origin: nil, profile: organizationID, profileScope: "organization", requiresKnownScope: true).isEmpty)
        XCTAssertNil(PhotoProfileIndex.load(root: root).captures[captureID]?.organizationID)
    }

    func testUploadFilterUsesCaptureIdentityAndActualCloudCopies() throws {
        let id = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        let local = GalleryItem(source: .capture(.init(url: URL(fileURLWithPath: "/Processed/" + id.uuidString + ".jpg"),
                                                       isVideo: false, isProcessed: true, date: date)), date: date, profile: nil)
        let remote = try cloud(.oneDrive, account: "c", id: id, date: date)
        let grouped = try XCTUnwrap(GalleryItem.grouped([local, remote], origin: nil, profile: nil).first)
        XCTAssertTrue(GalleryUploadFilter.pending.includes(grouped, pendingIDs: [id]))
        XCTAssertFalse(GalleryUploadFilter.cloud.includes(grouped, pendingIDs: [id]))
        XCTAssertTrue(GalleryUploadFilter.cloud.includes(grouped, pendingIDs: []))
        XCTAssertFalse(GalleryUploadFilter.cloud.includes(local, pendingIDs: []))
        XCTAssertTrue(GalleryUploadFilter.all.includes(local, pendingIDs: []))
    }

    func testCombinesStorageDestinationsWithoutCombiningOriginalAndProcessed() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let profile = CaptureProfileTag(id: UUID(), name: "Obra")
        let processedURL = URL(fileURLWithPath: "/Processed/" + id.uuidString + ".jpg")
        let originalURL = URL(fileURLWithPath: "/Originals/" + id.uuidString + ".heic")
        let processed = GalleryItem(source: .capture(.init(url: processedURL, isVideo: false, isProcessed: true, date: date)),
                                    date: date, profile: profile)
        let original = GalleryItem(source: .capture(.init(url: originalURL, isVideo: false, isProcessed: false, date: date)),
                                   date: date, profile: profile)
        let drives = try [
            cloud(.googleDrive, account: "a", id: id, date: date),
            cloud(.googleDrive, account: "b", id: id, date: date),
            cloud(.oneDrive, account: "c", id: id, date: date)
        ]
        let sources = [processed, original] + drives + [drives[0]]
        let groups = GalleryItem.grouped(sources, origin: nil, profile: nil)
        XCTAssertEqual(groups.count, 2)
        let combined = try XCTUnwrap(groups.first { $0.id == processed.id })
        XCTAssertEqual(combined.storageID, processed.storageID)
        XCTAssertEqual(combined.storageBadges.map(\.origin), [.local, .google, .google, .oneDrive])
        let filtered = GalleryItem.grouped(sources, origin: .oneDrive, profile: profile.id)
        XCTAssertEqual(filtered.map(\.id), [processed.id])
        XCTAssertEqual(filtered.first?.storageID, drives[2].storageID)
        XCTAssertEqual(filtered.first?.storageBadges.count, 4)
        XCTAssertFalse(filtered.first?.storageBadges.contains(where: { $0.label.contains("missing") }) ?? true)
        guard case .cloud(let secondAccount) = drives[1].source else { return XCTFail("Missing account fixture") }
        let accountFiltered = GalleryItem.grouped(sources, origin: .google, profile: profile.id,
                                                  destination: secondAccount.destination)
        XCTAssertEqual(accountFiltered.count, 1)
        XCTAssertEqual(accountFiltered.first?.storageID, drives[1].storageID)
        XCTAssertEqual(accountFiltered.first?.storageBadges.count, 4)
    }

    func testRecognizesLegacyCloudFavoriteAndRespectsGroupedChoice() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/" + id.uuidString + ".jpg"),
                                isVideo: false, isProcessed: true, date: date)
        let local = GalleryItem(source: .capture(file), date: date, profile: nil)
        let remote = try cloud(.oneDrive, account: "c", id: id, date: date)
        guard case .cloud(let item) = remote.source else { return XCTFail("Missing cloud fixture") }
        let grouped = try XCTUnwrap(GalleryItem.grouped([local, remote], origin: nil, profile: nil).first)
        XCTAssertTrue(grouped.isFavorite(in: [], cloud: [item.favoriteKey], device: [:]))
        XCTAssertFalse(grouped.isFavorite(in: ["unfavorite/" + grouped.id], cloud: [item.favoriteKey], device: [:]))
        XCTAssertTrue(grouped.isFavorite(in: [grouped.id], cloud: [], device: [:]))
    }

    func testCloudSnapshotSkipsOnlyEquivalentListings() throws {
        let id = UUID()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let old = try cloud(.googleDrive, account: "a", id: id, date: date, revision: "1")
        let same = try cloud(.googleDrive, account: "a", id: id, date: date, revision: "1")
        let revised = try cloud(.googleDrive, account: "a", id: id, date: date, revision: "2")
        let otherAccount = try cloud(.googleDrive, account: "b", id: id, date: date, revision: "1")
        let newDate = try cloud(.googleDrive, account: "a", id: id, date: date.addingTimeInterval(60), revision: "1")
        let changedProfile = GalleryItem(source: same.source, date: same.date,
            profile: CaptureProfileTag(id: UUID(), name: "Obra"))
        XCTAssertTrue(GalleryItem.sameCloudSnapshot([old], [same]))
        XCTAssertFalse(GalleryItem.sameCloudSnapshot([old], [revised]))
        XCTAssertFalse(GalleryItem.sameCloudSnapshot([old], [otherAccount]))
        XCTAssertFalse(GalleryItem.sameCloudSnapshot([old], [newDate]))
        XCTAssertFalse(GalleryItem.sameCloudSnapshot([old], [changedProfile]))
        XCTAssertFalse(GalleryItem.sameCloudSnapshot([old], []))
        XCTAssertFalse(GalleryItem.sameCloudSnapshot([old, otherAccount], [otherAccount, old]))
    }

    func testShareUsesMatchingLocalFileBeforeCloudEvenWithCloudFilter() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), date = Date()
        let processed = Data([17, 29, 42])
        let source = try ProcessedFileStore.save(processed, captureID: id, root: root)
        let original = root.appendingPathComponent("Originals")
        try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
        let raw = original.appendingPathComponent(id.uuidString + ".jpg")
        try Data([99]).write(to: raw)
        let items = [
            GalleryItem(source: .capture(.init(url: source, isVideo: false, isProcessed: true, date: date)), date: date, profile: nil),
            GalleryItem(source: .capture(.init(url: raw, isVideo: false, isProcessed: false, date: date)), date: date, profile: nil),
            try cloud(.oneDrive, account: "b", id: id, date: date)
        ]
        let selected = try XCTUnwrap(GalleryItem.grouped(items, origin: .oneDrive, profile: nil).first)
        let output = try await selected.copy(to: root)
        try FileManager.default.removeItem(at: source)
        XCTAssertEqual(try Data(contentsOf: output), processed)
        XCTAssertNotEqual(output, source)
        XCTAssertEqual(try Data(contentsOf: raw), Data([99]))
    }

    func testShareSurvivesCleanupOfStaleCaptureRowWithoutUsingThumbnail() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), data = Data([1, 2, 33, 44])
        let source = try ProcessedFileStore.save(data, captureID: id, root: root)
        let item = GalleryItem(source: .capture(.init(url: source, isVideo: false, isProcessed: true, date: nil)), date: nil, profile: nil)
        let previews = root.appendingPathComponent("CloudThumbnails", isDirectory: true)
        try FileManager.default.createDirectory(at: previews, withIntermediateDirectories: true)
        try Data([90]).write(to: previews.appendingPathComponent(source.lastPathComponent))
        try CloudThumbnailCache.cacheShareOriginal(root: root, captureID: id, source: source)
        try FileManager.default.removeItem(at: source)

        let output = try await item.copy(to: root)
        XCTAssertEqual(try Data(contentsOf: output), data)
    }

    func testRemoteOnlyRowUsesVerifiedFullSizeCacheWithoutAccountToken() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let id = UUID(), date = Date(), bytes = Data([92, 86, 31, 40])
        let gallery = try cloud(.oneDrive, account: "b", id: id, date: date)
        guard case .cloud(let remote) = gallery.source else { return XCTFail("Missing cloud fixture") }
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: false, destinations: [remote.destination],
                                                   keepOriginal: false))
        let journal = CloudArchiveJournal(root: root)
        try journal.enqueue(id: id, date: date, originalExtension: "jpg", plan: plan)
        let source = try ProcessedFileStore.save(bytes, captureID: id, root: root)
        var receipt = try journal.read(id)
        receipt.stamped = try CloudFileFingerprint.read(source)
        receipt.original = receipt.stamped
        receipt.plan.confirm(destination: remote.destination, originalID: nil, stampedID: "file-id")
        receipt.cleanupStarted = true
        receipt.finished = true
        try journal.write(receipt)
        try CloudThumbnailCache.cacheShareOriginal(root: root, captureID: id, source: source)
        try FileManager.default.removeItem(at: source)

        let reloaded = try XCTUnwrap(GalleryItem.grouped([gallery], origin: .oneDrive, profile: nil).first)
        XCTAssertTrue(reloaded.copies.isEmpty)
        let output = try await reloaded.copy(to: root, cloudLocalRoot: root)
        XCTAssertEqual(try Data(contentsOf: output), bytes)

        let other = try cloud(.oneDrive, account: "c", id: id, date: date)
        guard case .cloud(let otherRemote) = other.source else { return XCTFail("Missing cloud fixture") }
        let otherDir = root.appendingPathComponent("different-account")
        try FileManager.default.createDirectory(at: otherDir, withIntermediateDirectories: true)
        let wrongAccount = try await otherRemote.copyVerifiedCachedPhotoForShare(to: otherDir, journal: journal)
        XCTAssertNil(wrongAccount)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: otherDir.path), [])
    }

    private func cloud(_ provider: CloudDeliveryPlan.Provider, account: String, id: UUID, date: Date,
                       revision: String? = nil) throws -> GalleryItem {
        let destination = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: provider,
                                         accountHash: String(repeating: account, count: 64)))
        let account = CloudArchiveAccounts.Account(id: destination, label: account, enabled: true)
        let name = CloudArchiveFilename.make(captureID: id, capturedAt: date, profile: nil, originalExtension: nil)
        let entry = CloudGalleryCatalog.Entry(id: "file-id", name: name, date: date, revision: revision)
        let item = try XCTUnwrap(GalleryCloudItem.cachedPage([entry], for: account).items.first)
        return GalleryItem(source: .cloud(item), date: date, profile: nil)
    }
}
