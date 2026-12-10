import Foundation
import Combine

struct StampProfile: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var name: String
    var note: String = ""
    var logoName: String = ""
    var layout: StampLayout = StampLayout()
    var effectiveLogoName: String {
        guard layout.template != .original else { return logoName }
        return layout.templateValues[layout.template.rawValue]?["_image"] ?? ""
    }
    var additionalLogoNames: [String] {
        guard layout.template == .construction else { return [] }
        let fields = layout.templateValues[layout.template.rawValue] ?? [:]
        return [fields["_image2"] ?? "", fields["_image3"] ?? ""]
    }
}

/// Legacy keys remain intact for recovery and for older app versions.
@MainActor
final class StampProfilesStore: ObservableObject {
    enum Scope: String, Codable { case local, organization }
    struct Reference: Hashable {
        let id: UUID
        let scope: Scope
    }
    struct ScopedProfile: Identifiable {
        let reference: Reference
        let profile: StampProfile
        var id: Reference { reference }
    }
    // The personal default must not displace any of the five existing profiles.
    static let maximumProfiles = 6
    let personalID: UUID
    private var selectingTemporaryFallback = false
    private let defaults: UserDefaults
    private let isDraft: Bool
    private let profilesKey = "native.stamp.layoutProfiles.v1"
    private let selectedKey = "native.stamp.selectedLayoutProfile.v1"
    private let startupKey = "native.stamp.startupProfile.v1"
    private let organizationCacheKey = "native.stamp.verifiedOrganizationSnapshots.v1"
    private struct OrganizationCache: Codable {
        let userID: String
        let profiles: [StampProfile]
    }

    @Published private(set) var profiles: [StampProfile] { didSet { persist() } }
    /// Organization profiles are separately held immutable snapshots, never personal drafts.
    @Published private(set) var organizationProfiles: [StampProfile] = []
    private(set) var organizationStorageIdentities: [UUID: String] = [:]
    private(set) var organizationStorageProviders: [UUID: CloudDeliveryPlan.Provider] = [:]
    private(set) var organizationIdentityUserID: String?
    @Published private(set) var selectedID: UUID {
        didSet { if !isDraft && !selectingTemporaryFallback && selectedScope == .local && profiles.contains(where: { $0.id == selectedID }) { defaults.set(selectedID.uuidString, forKey: selectedKey) } }
    }
    @Published private(set) var selectedScope: Scope = .local
    var selectedReference: Reference { Reference(id: selectedID, scope: selectedScope) }
    /// "last" or a profile UUID; only applied on a new app launch.
    @Published private(set) var startupSelection: String {
        didSet { if !isDraft { defaults.set(startupSelection, forKey: startupKey) } }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isDraft = false
        let profileKey = "native.stamp.layoutProfiles.v1"
        let selectionKey = "native.stamp.selectedLayoutProfile.v1"
        let startupKey = "native.stamp.startupProfile.v1"
        let migrationKey = "native.stamp.profileSettingsMigrated.v1"
        let personalDefaultKey = "native.stamp.personalDefaultCreated.v1"
        let personalIDKey = "native.stamp.personalProfileID.v1"
        let data = defaults.data(forKey: profileKey)
        var loaded: [StampProfile]
        if let data, let saved = try? JSONDecoder().decode([StampProfile].self, from: data),
           !saved.isEmpty, saved.count <= Self.maximumProfiles + 1, Set(saved.map(\.id)).count == saved.count {
            loaded = saved
        } else {
            let previous = defaults.string(forKey: "native.profile") ?? "HAMOA"
            let key = previous == "PIRESCO" ? "piresco" : previous == "PESSOAL" ? "pessoal" : "hamoa"
            loaded = [StampProfile(name: "Padrão",
                note: defaults.string(forKey: "native.profile.\(key).note") ?? "",
                logoName: defaults.string(forKey: "native.profile.\(key).logo") ?? "")]
            if let data, defaults.data(forKey: profileKey + ".recovery") == nil {
                defaults.set(data, forKey: profileKey + ".recovery")
            }
        }
        let hasLegacyData = data != nil || defaults.object(forKey: "native.profile") != nil
        let previousFirstID = loaded[0].id
        let savedPersonal = defaults.string(forKey: personalIDKey).flatMap(UUID.init(uuidString:))
        // Names are not identities: only the persisted ID can identify the
        // old default. If it is missing, preserve every existing profile.
        if let index = loaded.firstIndex(where: { $0.id == savedPersonal }) {
            var personal = loaded.remove(at: index)
            personal.name = "Padrão"
            loaded.insert(personal, at: 0)
        } else {
            var layout = StampLayout()
            layout.mode = .separate
            layout.showsLogo = false
            layout.showsMap = true
            layout.showsInformation = true
            layout.map = StampPoint(x: 0.15, y: 0.88)
            let personal = StampProfile(name: "Padrão", layout: layout)
            if hasLegacyData { loaded.insert(personal, at: 0) } else { loaded = [personal] }
        }
        self.personalID = loaded[0].id
        defaults.set(loaded[0].id.uuidString, forKey: personalIDKey)
        let last = defaults.string(forKey: selectionKey).flatMap(UUID.init(uuidString:))
        let lastID = loaded.first(where: { $0.id == last })?.id ?? (hasLegacyData ? previousFirstID : loaded[0].id)
        if !defaults.bool(forKey: migrationKey), let index = loaded.firstIndex(where: { $0.id == lastID }) {
            Self.importLegacyAppearance(into: &loaded[index].layout, defaults: defaults)
            defaults.set(true, forKey: migrationKey)
        }
        // Apply the new default once to existing personal profiles, while keeping
        // subsequent explicit choices and a recoverable copy of the old data.
        let hybridMigrationKey = "native.stamp.hybridMapDefaultMigrated.v1"
        if !defaults.bool(forKey: hybridMigrationKey) {
            if let data, defaults.data(forKey: profileKey + ".beforeHybridMapDefault") == nil {
                defaults.set(data, forKey: profileKey + ".beforeHybridMapDefault")
            }
            for index in loaded.indices {
                loaded[index].layout.mapStyle = .hybrid
                for template in Array(loaded[index].layout.templateValues.keys) {
                    if loaded[index].layout.templateValues[template]?["_mapStyle"] != nil {
                        loaded[index].layout.templateValues[template]?["_mapStyle"] = StampLayout.MapAppearance.hybrid.rawValue
                    }
                }
            }
        }
        let savedStartup = defaults.string(forKey: startupKey) ?? "last"
        let fixed = UUID(uuidString: savedStartup).flatMap { id in loaded.first(where: { $0.id == id })?.id }
        self.profiles = loaded
        self.startupSelection = fixed?.uuidString ?? "last"
        self.selectedID = fixed ?? lastID
        defaults.set(try? JSONEncoder().encode(loaded), forKey: profileKey)
        defaults.set(true, forKey: hybridMigrationKey)
        defaults.set(true, forKey: personalDefaultKey)
        defaults.set(self.selectedID.uuidString, forKey: selectionKey)
        defaults.set(self.startupSelection, forKey: startupKey)
    }

    init(draftOf source: StampProfilesStore) {
        defaults = source.defaults
        isDraft = true
        personalID = source.personalID
        profiles = source.profiles
        let previous = source.defaults.string(forKey: "native.stamp.selectedLayoutProfile.v1").flatMap(UUID.init(uuidString:))
        selectedID = source.profiles.contains(where: { $0.id == source.selectedID }) ? source.selectedID :
            (source.profiles.first(where: { $0.id == previous })?.id ?? source.profiles[0].id)
        startupSelection = source.startupSelection
    }

    /// A business editor owns an isolated draft; it never writes personal profiles.
    init(organizationDraft profile: StampProfile) {
        defaults = UserDefaults(suiteName: "photomark.business.draft." + UUID().uuidString)!
        isDraft = true
        var personal = StampProfile(name: "Padrão")
        while personal.id == profile.id { personal.id = UUID() }
        personalID = personal.id
        profiles = [personal, profile]
        selectedID = profile.id
        startupSelection = "last"
    }

    func applyDraft(_ draft: StampProfilesStore) {
        let keepOrganizationSelection = isOrganizationSelected
        profiles = draft.profiles
        if !keepOrganizationSelection { selectedID = draft.selectedID }
        startupSelection = draft.startupSelection
    }

    var availableProfiles: [StampProfile] { profiles + organizationProfiles }
    var scopedProfiles: [ScopedProfile] {
        profiles.map { ScopedProfile(reference: .init(id: $0.id, scope: .local), profile: $0) } +
        organizationProfiles.map { ScopedProfile(reference: .init(id: $0.id, scope: .organization), profile: $0) }
    }
    var editableStampProfiles: [StampProfile] { profiles.filter { $0.id != personalID } }
    func hasAmbiguousID(_ id: UUID) -> Bool {
        profiles.contains { $0.id == id } && organizationProfiles.contains { $0.id == id }
    }
    var nextProfileReference: Reference? {
        let ordered = profiles.map { Reference(id: $0.id, scope: .local) } + organizationProfiles.map { Reference(id: $0.id, scope: .organization) }
        guard ordered.count > 1 else { return nil }
        guard let current = ordered.firstIndex(of: selectedReference) else { return ordered.first }
        return ordered[(current + 1) % ordered.count]
    }
    var nextProfileID: UUID? { nextProfileReference?.id }

    var isPersonalSelected: Bool { selectedScope == .local && selectedID == personalID }
    var canCreateProfile: Bool { profiles.count < Self.maximumProfiles }

    static func isReservedPersonalName(_ raw: String) -> Bool {
        isLegacyPersonalName(raw) || raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare("Padrão", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    static func isLegacyPersonalName(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .compare("Pessoal", options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    static func requestedStampName(_ raw: String) -> String? {
        let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        return name.isEmpty || isReservedPersonalName(name) ? nil : name
    }

    func selectPersonalForThisSession() {
        guard !isPersonalSelected else { return }
        selectingTemporaryFallback = true
        defer { selectingTemporaryFallback = false }
        selectedScope = .local
        selectedID = personalID
    }

    var isOrganizationSelected: Bool { selectedScope == .organization && organizationProfiles.contains(where: { $0.id == selectedID }) }
    var selected: StampProfile {
        (selectedScope == .organization ? organizationProfiles : profiles).first(where: { $0.id == selectedID }) ?? profiles[0]
    }
    func profile(for reference: Reference) -> StampProfile? {
        (reference.scope == .organization ? organizationProfiles : profiles).first { $0.id == reference.id }
    }

    // Called only after the server confirms that this user still belongs to the
    // organization. The cache does not establish membership or grant access.
    func cachedOrganizationProfile(id: UUID, verifiedUserID: String) -> StampProfile? {
        guard !verifiedUserID.isEmpty, let data = defaults.data(forKey: organizationCacheKey),
              let cache = try? JSONDecoder().decode(OrganizationCache.self, from: data),
              cache.userID == verifiedUserID else { return nil }
        return cache.profiles.first { $0.id == id }
    }

    func cacheVerifiedOrganizationProfiles(userID: String) {
        guard !isDraft, !userID.isEmpty,
              let data = try? JSONEncoder().encode(OrganizationCache(userID: userID, profiles: organizationProfiles)) else { return }
        defaults.set(data, forKey: organizationCacheKey)
    }

    /// The organization ID is the stable ID of its read-only profile. Personal
    /// IDs are never replaced and snapshots are never written into personal keys.
    func replaceOrganizationProfiles(_ snapshots: [(organizationID: String, profile: StampProfile)]) {
        var ids = Set<UUID>()
        var result: [StampProfile] = []
        for snapshot in snapshots {
            guard let id = UUID(uuidString: snapshot.organizationID), ids.insert(id).inserted else { continue }
            var profile = snapshot.profile
            profile.id = id
            result.append(profile)
        }
        let wasOrganization = isOrganizationSelected
        organizationProfiles = result
        organizationStorageIdentities = [:]
        organizationStorageProviders = [:]
        organizationIdentityUserID = nil
        if wasOrganization && !result.contains(where: { $0.id == selectedID }) {
            let previous = defaults.string(forKey: selectedKey).flatMap(UUID.init(uuidString:))
            selectedScope = .local
            selectedID = profiles.first(where: { $0.id == previous })?.id ?? profiles[0].id
        }
    }

    /// Only keep identities from the same verified discovery response as the profiles.
    func setOrganizationStorageIdentities(_ identities: [UUID: String], userID: String,
                                          providers: [UUID: CloudDeliveryPlan.Provider] = [:]) {
        guard !userID.isEmpty else { organizationStorageIdentities = [:]; organizationStorageProviders = [:]; organizationIdentityUserID = nil; return }
        let allowed = Set(organizationProfiles.map(\.id))
        organizationStorageIdentities = identities.filter { allowed.contains($0.key) && CloudStorageIdentity.compare($0.value, $0.value) == .same }
        organizationStorageProviders = providers.filter { allowed.contains($0.key) && organizationStorageIdentities[$0.key] != nil }
        organizationIdentityUserID = userID
    }

    func select(_ id: UUID) {
        let local = profiles.contains(where: { $0.id == id })
        let organization = organizationProfiles.contains(where: { $0.id == id })
        guard local != organization else { return }
        select(Reference(id: id, scope: local ? .local : .organization))
    }

    func select(_ reference: Reference) {
        let candidates = reference.scope == .local ? profiles : organizationProfiles
        guard candidates.contains(where: { $0.id == reference.id }) else { return }
        selectedScope = reference.scope
        let id = reference.id
        selectedID = id
    }

    func setStartup(_ value: String) {
        if value == "last" { startupSelection = value; return }
        guard let id = UUID(uuidString: value), profiles.contains(where: { $0.id == id }) else { return }
        startupSelection = id.uuidString
    }

    @discardableResult
    func create(named value: String) -> Bool {
        guard canCreateProfile, let name = Self.requestedStampName(value) else { return false }
        var layout = StampLayout()
        layout.mode = .separate
        let newProfile = StampProfile(name: name, layout: layout)
        profiles.append(newProfile)
        selectedScope = .local
        selectedID = newProfile.id
        return true
    }

    func removeSelected() {
        guard selectedScope == .local, !isPersonalSelected, profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == selectedID }) else { return }
        let removed = selectedID
        profiles.remove(at: index)
        selectedID = profiles[min(index, profiles.count - 1)].id
        if startupSelection == removed.uuidString || profiles.count == 1 { startupSelection = "last" }
    }

    func rename(_ value: String) {
        guard !isPersonalSelected, let name = Self.requestedStampName(value) else { return }
        update { $0.name = name }
    }
    func setNote(_ value: String) { update { $0.note = String(value.prefix(96)) } }
    func setLayout(_ value: StampLayout) { update { $0.layout = value } }

    func setLogo(_ value: String, for id: UUID, template: StampLayout.Template = .original, slot: Int = 0) {
        guard selectedScope == .local else { return }
        guard let index = profiles.firstIndex(where: { $0.id == id }) else { return }
        guard (0...2).contains(slot), slot == 0 || template == .construction else { return }
        if template == .original { profiles[index].logoName = value }
        else {
            let key = slot == 0 ? "_image" : "_image\(slot + 1)"
            profiles[index].layout.templateValues[template.rawValue, default: [:]][key] = value
        }
    }

    private func update(_ change: (inout StampProfile) -> Void) {
        guard selectedScope == .local, let index = profiles.firstIndex(where: { $0.id == selectedID }) else { return }
        change(&profiles[index])
    }
    private func persist() {
        guard !isDraft else { return }
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: profilesKey)
    }
    private static func importLegacyAppearance(into layout: inout StampLayout, defaults: UserDefaults) {
        layout.fontStyle = defaults.string(forKey: "native.stamp.font") ?? layout.fontStyle
        layout.dateFormat = defaults.string(forKey: "native.stamp.dateFormat") ?? layout.dateFormat
        layout.position = defaults.string(forKey: "native.stamp.position") ?? layout.position
        layout.horizontal = defaults.string(forKey: "native.stamp.horizontal") ?? layout.horizontal
        layout.mapScale = defaults.string(forKey: "native.map.scale") ?? layout.mapScale
        layout.mapCorner = defaults.string(forKey: "native.map.corner") ?? layout.mapCorner
        layout.logoCorner = defaults.string(forKey: "native.logo.corner") ?? layout.logoCorner
        layout.compact = defaults.string(forKey: "native.stamp.size") == "compact"
        if defaults.object(forKey: "native.map.enabled") != nil { layout.showsMap = defaults.bool(forKey: "native.map.enabled") }
        if defaults.object(forKey: "native.address.enabled") != nil { layout.showsAddress = defaults.bool(forKey: "native.address.enabled") }
    }
}
