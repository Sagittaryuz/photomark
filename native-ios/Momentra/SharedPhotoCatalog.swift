import Foundation

/// Only display information and stable profile IDs cross the extension boundary.
/// Organization entries are tied to the verified identity that supplied them.
struct SharedPhotoCatalog: Codable, Equatable {
    struct Profile: Codable, Equatable, Identifiable {
        let id: UUID
        let name: String
        let organizationOwnerUserID: String?
        var selectionKey: String { (organizationOwnerUserID == nil ? "local:" : "organization:") + id.uuidString }
    }

    let profiles: [Profile]
    let selectedID: UUID?
    let selectedOwnerUserID: String?

    init(profiles: [Profile], selectedID: UUID?, selectedOwnerUserID: String? = nil) {
        self.profiles = profiles
        self.selectedID = selectedID
        self.selectedOwnerUserID = selectedOwnerUserID
    }

    private enum CodingKeys: String, CodingKey { case profiles, selectedID, selectedOwnerUserID }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedProfiles = try values.decode([Profile].self, forKey: .profiles)
        let decodedSelection = try values.decodeIfPresent(UUID.self, forKey: .selectedID)
        profiles = decodedProfiles
        selectedID = decodedSelection
        if values.contains(.selectedOwnerUserID) {
            selectedOwnerUserID = try values.decodeIfPresent(String.self, forKey: .selectedOwnerUserID)
        } else {
            let matches = decodedProfiles.filter { $0.id == decodedSelection }
            selectedOwnerUserID = matches.count == 1 ? matches.first?.organizationOwnerUserID : nil
        }
    }

    var isValid: Bool {
        profiles.count <= 512 && Set(profiles.map(\.selectionKey)).count == profiles.count &&
        (selectedID == nil ? selectedOwnerUserID == nil : profiles.contains(where: { $0.id == selectedID && $0.organizationOwnerUserID == selectedOwnerUserID })) &&
        profiles.allSatisfy { profile in
            !profile.name.isEmpty && profile.name.utf8.count <= 256 &&
            !profile.name.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) &&
            (profile.organizationOwnerUserID.map { !$0.isEmpty && $0.utf8.count <= 128 &&
                !$0.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) } ?? true)
        }
    }

    func save(root: URL) throws {
        guard isValid else { throw SharedPhotoIntake.Failure.invalidRequest }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        try JSONEncoder().encode(self).write(to: root.appendingPathComponent("profiles.json"),
                                             options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load(root: URL) throws -> Self {
        let file = root.appendingPathComponent("profiles.json")
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...256_000).contains(size) else { throw SharedPhotoIntake.Failure.invalidRequest }
        let catalog = try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        guard catalog.isValid else { throw SharedPhotoIntake.Failure.invalidRequest }
        return catalog
    }
}
