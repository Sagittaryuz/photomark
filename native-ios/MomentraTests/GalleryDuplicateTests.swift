import XCTest
@testable import Momentra

@MainActor
final class GalleryDuplicateTests: XCTestCase {
    func testLocalSourcesUseDifferentThumbnailMarks() {
        let app = GalleryItem.StorageBadge.photomark
        let photos = GalleryItem.StorageBadge.photos
        XCTAssertNotEqual(app.id, photos.id)
        XCTAssertEqual(app.origin, .local)
        XCTAssertEqual(photos.origin, .local)
        XCTAssertTrue(app.usesInternalDrive)
        XCTAssertFalse(photos.usesInternalDrive)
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

    func testSameCaptureIdentifierDoesNotMergePersonalAndOrganization() throws {
        let capture = UUID(), personalID = UUID(), organizationID = UUID(), date = Date()
        let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/" + capture.uuidString + ".jpg"),
                                isVideo: false, isProcessed: true, date: date)
        let personal = GalleryItem(source: .capture(file), date: date,
            profile: CaptureProfileTag(id: personalID, name: "Pessoal", scope: "local"))
        let remote = try cloud(.googleDrive, account: "a", id: capture, date: date)
        let business = GalleryItem(source: remote.source, date: date,
            profile: CaptureProfileTag(id: organizationID, name: "Empresa", organizationID: organizationID, scope: "organization"))
        let all = GalleryItem.grouped([personal, business], origin: nil, profile: nil)
        XCTAssertEqual(all.count, 2)
        XCTAssertEqual(Set(all.map(\.id)).count, 2)
        XCTAssertTrue(all.allSatisfy { $0.copies.isEmpty })
        let filtered = GalleryItem.grouped([personal, business], origin: .google, profile: nil)
        XCTAssertEqual(filtered.count, 1)
        XCTAssertEqual(filtered.first?.profile?.scope, "organization")
        XCTAssertTrue(filtered.first?.copies.isEmpty == true)
        let legacy = "photo/" + capture.uuidString + "/processed"
        XCTAssertTrue(all.allSatisfy { !$0.isFavorite(in: [legacy], cloud: [], device: [:]) })
        let personalRow = try XCTUnwrap(all.first { $0.profile?.scope == "local" })
        let businessRow = try XCTUnwrap(all.first { $0.profile?.scope == "organization" })
        XCTAssertTrue(personalRow.isFavorite(in: [personalRow.id], cloud: [], device: [:]))
        XCTAssertFalse(businessRow.isFavorite(in: [personalRow.id], cloud: [], device: [:]))
    }

    func testUnverifiedCloudFileIsNotJoinedToLocalCaptureByIdentifierAlone() throws {
        let capture = UUID(), date = Date()
        let file = OriginalFile(url: URL(fileURLWithPath: "/Processed/" + capture.uuidString + ".jpg"),
                                isVideo: false, isProcessed: true, date: date)
        let local = GalleryItem(source: .capture(file), date: date,
            profile: CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local"))
        let cloud = try cloud(.googleDrive, account: "a", id: capture, date: date)
        let items = GalleryItem.grouped([local, cloud], origin: nil, profile: nil)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(items.map(\.id)).count, 2)
        XCTAssertTrue(items.allSatisfy { $0.copies.isEmpty })
    }

    func testCloudProfileDoesNotInheritAnotherCaptureByIdentifierAlone() throws {
        let capture = UUID(), date = Date(timeIntervalSince1970: 1_700_000_000)
        let row = try cloud(.googleDrive, account: "a", id: capture, date: date)
        guard case .cloud(let remote) = row.source else { return XCTFail("Missing cloud fixture") }
        var lookup = PhotoProfileLookup()
        lookup.captures[capture] = CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local")
        lookup.dates[capture] = date.addingTimeInterval(-86_400)
        XCTAssertNil(remote.profileTag(lookup: lookup))
        XCTAssertEqual(remote.captureDate(lookup: lookup), date)
    }

    func testOnlyVerifiedDestinationReceiptJoinsCloudAndLocalCopies() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let capture = UUID(), date = Date(), profile = CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local")
        try PhotoProfileIndex.register(captureID: capture, profile: profile, captureDate: date, root: root)
        let cloudA = try cloud(.googleDrive, account: "a", id: capture, date: date)
        let cloudB = try cloud(.googleDrive, account: "b", id: capture, date: date)
        guard case .cloud(let first) = cloudA.source, case .cloud(let second) = cloudB.source else {
            return XCTFail("Missing cloud fixtures")
        }
        let plan = try XCTUnwrap(CloudDeliveryPlan(keepLocal: true, destinations: [first.destination], keepOriginal: false))
        let journal = CloudArchiveJournal(root: root)
        try journal.enqueue(id: capture, date: date, originalExtension: "jpg", plan: plan, profile: profile)
        var entry = try journal.read(capture)
        let fingerprint = CloudFileFingerprint(byteCount: 4, sha256: String(repeating: "a", count: 64))
        entry.original = fingerprint
        entry.stamped = fingerprint
        entry.plan.confirm(destination: first.destination, originalID: nil, stampedID: "file-id")
        try journal.write(entry)
        let lookup = PhotoProfileIndex.load(root: root)
        XCTAssertTrue(first.hasVerifiedCopy(lookup: lookup))
        XCTAssertFalse(second.hasVerifiedCopy(lookup: lookup))
        XCTAssertEqual(first.profileTag(lookup: lookup), profile)
        XCTAssertNil(second.profileTag(lookup: lookup))
        let local = GalleryItem(source: .capture(.init(url: root.appendingPathComponent(capture.uuidString + ".jpg"),
            isVideo: false, isProcessed: true, date: date)), date: date, profile: profile)
        let verified = GalleryItem(source: cloudA.source, date: date, profile: profile, verifiedCloudCopy: true)
        let unverified = GalleryItem(source: cloudB.source, date: date, profile: nil)
        let rows = GalleryItem.grouped([local, verified, unverified], origin: nil, profile: nil)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first(where: { $0.id == local.id })?.copies.count, 1)
        XCTAssertTrue(rows.first(where: { $0.id == unverified.id })?.copies.isEmpty == true)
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
        let profile = CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local")
        let local = GalleryItem(source: .capture(.init(url: URL(fileURLWithPath: "/Processed/" + id.uuidString + ".jpg"),
                                                       isVideo: false, isProcessed: true, date: date)), date: date, profile: profile)
        let rawRemote = try cloud(.oneDrive, account: "c", id: id, date: date)
        let remote = GalleryItem(source: rawRemote.source, date: date, profile: profile, verifiedCloudCopy: true)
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
        let profile = CaptureProfileTag(id: UUID(), name: "Obra", scope: "local")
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
        ].map { GalleryItem(source: $0.source, date: date, profile: profile, verifiedCloudCopy: true) }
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
        let profile = CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local")
        let local = GalleryItem(source: .capture(file), date: date, profile: profile)
        let rawRemote = try cloud(.oneDrive, account: "c", id: id, date: date)
        let remote = GalleryItem(source: rawRemote.source, date: date, profile: profile, verifiedCloudCopy: true)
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
        let profile = CaptureProfileTag(id: UUID(), name: "Pessoal", scope: "local")
        let remote = try cloud(.oneDrive, account: "b", id: id, date: date)
        let items = [
            GalleryItem(source: .capture(.init(url: source, isVideo: false, isProcessed: true, date: date)), date: date, profile: profile),
            GalleryItem(source: .capture(.init(url: raw, isVideo: false, isProcessed: false, date: date)), date: date, profile: profile),
            GalleryItem(source: remote.source, date: date, profile: profile, verifiedCloudCopy: true)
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
