import SwiftUI
import MapKit
import CoreLocation

enum PhotomarkMapAppearance: String, CaseIterable, Identifiable {
    case map = "Mapa", satellite = "Satélite", hybrid = "Híbrido"
    var id: Self { self }
    var style: MapStyle {
        switch self {
        case .map: return .standard
        case .satellite: return .imagery
        case .hybrid: return .hybrid
        }
    }
}

struct ProfileArea: Codable, Equatable, Identifiable {
    var id = UUID()
    var profileID: UUID
    var name: String
    var latitude: Double
    var longitude: Double
    var radius: Double
    var enabled = true
    /// Nil means a legacy rule whose scope was not recorded.
    var profileScope: StampProfilesStore.Scope? = nil

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) &&
        (-180...180).contains(longitude) && radius.isFinite && (50...5000).contains(radius)
    }
}

enum CameraStartupProfileState: Equatable {
    case waiting, needsPersonalConfirmation, resolved, personalConfirmed

    var canCapture: Bool { self == .resolved || self == .personalConfirmed }

    mutating func acceptResolution(ready: Bool) {
        if self == .waiting && ready { self = .resolved }
    }

    mutating func requirePersonalConfirmation() {
        if self == .waiting { self = .needsPersonalConfirmation }
    }

    mutating func confirmPersonal() -> Bool {
        guard self == .needsPersonalConfirmation else { return false }
        self = .personalConfirmed
        return true
    }
}

/// Local device preferences only: organization stamps remain read-only.
@MainActor
final class ProfileLocationRules: ObservableObject {
    static let shared = ProfileLocationRules()
    private let defaults: UserDefaults
    private let key = "native.profile.locationAreas.v1"
    private let fallbackKey = "native.profile.locationFallback.v1"
    private let autoKey = "native.profile.locationActive.v1"
    private let previousKey = "native.profile.locationPrevious.v1"
    private let fallbackScopeKey = "native.profile.locationFallbackScope.v1"
    private let activeScopeKey = "native.profile.locationActiveScope.v1"
    private let previousScopeKey = "native.profile.locationPreviousScope.v1"
    @Published private(set) var areas: [ProfileArea]
    @Published private(set) var fallbackID: UUID?
    @Published private var activeID: UUID?
    private var previousID: UUID?
    @Published private(set) var fallbackScope: StampProfilesStore.Scope?
    private var activeScope: StampProfilesStore.Scope?
    private var previousScope: StampProfilesStore.Scope?
    private var manualOverride = false
    private var outsideApplied = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        areas = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([ProfileArea].self, from: $0) } ?? []
        fallbackID = defaults.string(forKey: fallbackKey).flatMap(UUID.init(uuidString:))
        activeID = defaults.string(forKey: autoKey).flatMap(UUID.init(uuidString:))
        previousID = defaults.string(forKey: previousKey).flatMap(UUID.init(uuidString:))
        fallbackScope = defaults.string(forKey: fallbackScopeKey).flatMap(StampProfilesStore.Scope.init(rawValue:))
        activeScope = defaults.string(forKey: activeScopeKey).flatMap(StampProfilesStore.Scope.init(rawValue:))
        previousScope = defaults.string(forKey: previousScopeKey).flatMap(StampProfilesStore.Scope.init(rawValue:))
    }
    var hasEnabledAreas: Bool { areas.contains { $0.enabled && $0.isValid } }
    func isAutomaticallySelected(_ reference: StampProfilesStore.Reference) -> Bool {
        !manualOverride && activeID == reference.id && (activeScope == nil || activeScope == reference.scope)
    }
    func hasEnabledAreas(for ids: Set<UUID>) -> Bool {
        areas.contains { $0.enabled && $0.isValid && ids.contains($0.profileID) }
    }
    func hasAmbiguousStoredReference(in ids: Set<UUID>) -> Bool {
        areas.contains { $0.enabled && $0.isValid && ids.contains($0.profileID) && $0.profileScope == nil } ||
        ((fallbackID.map(ids.contains) ?? false) && fallbackScope == nil) ||
        ((activeID.map(ids.contains) ?? false) && activeScope == nil) ||
        ((previousID.map(ids.contains) ?? false) && previousScope == nil)
    }

    struct ScopeRepair: Identifiable {
        enum Kind { case area(UUID), fallback, active, previous }
        let id: String
        let profileID: UUID
        let label: String
        let kind: Kind
    }

    func unresolvedScopes(in ids: Set<UUID>) -> [ScopeRepair] {
        var result = areas.filter { ids.contains($0.profileID) && $0.profileScope == nil }.map {
            ScopeRepair(id: "area-" + $0.id.uuidString, profileID: $0.profileID,
                        label: $0.name.isEmpty ? "Local sem nome" : $0.name, kind: .area($0.id))
        }
        if let id = fallbackID, ids.contains(id), fallbackScope == nil {
            result.append(.init(id: "fallback", profileID: id, label: "Perfil fora das áreas", kind: .fallback))
        }
        if let id = activeID, ids.contains(id), activeScope == nil {
            result.append(.init(id: "active", profileID: id, label: "Perfil automático ativo", kind: .active))
        }
        if let id = previousID, ids.contains(id), previousScope == nil {
            result.append(.init(id: "previous", profileID: id, label: "Perfil anterior", kind: .previous))
        }
        return result
    }

    func assign(_ scope: StampProfilesStore.Scope, to repair: ScopeRepair) {
        switch repair.kind {
        case .area(let id): assignScope(scope, toArea: id)
        case .fallback: assignFallbackScope(scope)
        case .active: assignActiveScope(scope)
        case .previous: assignPreviousScope(scope)
        }
        objectWillChange.send()
    }

    func assignScope(_ scope: StampProfilesStore.Scope, toArea id: UUID) {
        guard let index = areas.firstIndex(where: { $0.id == id }) else { return }
        areas[index].profileScope = scope
        if let data = try? JSONEncoder().encode(areas) { defaults.set(data, forKey: key) }
    }

    func assignFallbackScope(_ scope: StampProfilesStore.Scope) {
        guard fallbackID != nil else { return }
        fallbackScope = scope
        defaults.set(scope.rawValue, forKey: fallbackScopeKey)
    }

    func assignActiveScope(_ scope: StampProfilesStore.Scope) {
        guard activeID != nil else { return }
        activeScope = scope
        defaults.set(scope.rawValue, forKey: activeScopeKey)
    }

    func assignPreviousScope(_ scope: StampProfilesStore.Scope) {
        guard previousID != nil else { return }
        previousScope = scope
        defaults.set(scope.rawValue, forKey: previousScopeKey)
    }
    func areas(for profileID: UUID) -> [ProfileArea] { areas.filter { $0.profileID == profileID } }
    typealias Reference = StampProfilesStore.Reference

    // The device retains rules even when their profile leaves the current set.
    // A local and an organization profile can share a UUID, but not a reference.
    private func matches(_ area: ProfileArea, in available: Set<Reference>) -> Set<Reference> {
        available.filter { $0.id == area.profileID && (area.profileScope == nil || $0.scope == area.profileScope) }
    }

    func conflicts(for area: ProfileArea, editing: Reference, available: Set<Reference>) -> [ProfileArea] {
        guard area.enabled, area.isValid else { return [] }
        let center = CLLocation(latitude: area.latitude, longitude: area.longitude)
        return areas.filter { other in
            guard other.enabled, other.isValid else { return false }
            let candidates = matches(other, in: available)
            guard !candidates.isEmpty, candidates != [editing] else { return false }
            let otherCenter = CLLocation(latitude: other.latitude, longitude: other.longitude)
            return center.distance(from: otherCenter) <= area.radius + other.radius
        }
    }

    func areas(for reference: StampProfilesStore.Reference, ambiguous: Bool) -> [ProfileArea] {
        areas.filter { $0.profileID == reference.id && ($0.profileScope == reference.scope || ($0.profileScope == nil && !ambiguous)) }
    }

    @discardableResult
    func saveScoped(_ reference: StampProfilesStore.Reference, areas edited: [ProfileArea],
                    fallback: Reference?, available: Set<Reference>) -> Bool {
        guard available.contains(reference), fallback.map(available.contains) ?? true else { return false }
        let ambiguous = available.contains { $0.id == reference.id && $0 != reference }
        guard !areas.contains(where: { $0.profileScope == nil && matches($0, in: available).count > 1 }),
              edited.allSatisfy({ $0.profileID == reference.id && $0.isValid &&
                  ($0.profileScope == reference.scope || ($0.profileScope == nil && !ambiguous)) &&
                  conflicts(for: $0, editing: reference, available: available).isEmpty }) else { return false }
        let normalized = edited.map { area in var copy = area; copy.profileScope = reference.scope; return copy }
        let untouched = areas.filter { matches($0, in: available) != [reference] }
        areas = untouched + normalized
        if let data = try? JSONEncoder().encode(areas) { defaults.set(data, forKey: key) }
        fallbackID = fallback?.id; fallbackScope = fallback?.scope
        defaults.set(fallback?.id.uuidString, forKey: fallbackKey)
        defaults.set(fallback?.scope.rawValue, forKey: fallbackScopeKey)
        return true
    }
    @discardableResult
    func save(_ profileID: UUID, areas edited: [ProfileArea], fallback: UUID?) -> Bool {
        let valid = edited.filter { $0.profileID == profileID && $0.isValid }
        let editing = Reference(id: profileID, scope: .local)
        let available = Set(areas.map { Reference(id: $0.profileID, scope: $0.profileScope ?? .local) }).union([editing])
        guard valid.count == edited.count, valid.allSatisfy({ conflicts(for: $0, editing: editing, available: available).isEmpty }) else { return false }
        areas.removeAll { $0.profileID == profileID }
        areas.append(contentsOf: valid)
        if let data = try? JSONEncoder().encode(areas) { defaults.set(data, forKey: key) }
        if fallbackID != fallback { fallbackScope = nil; defaults.removeObject(forKey: fallbackScopeKey) }
        fallbackID = fallback
        defaults.set(fallback?.uuidString, forKey: fallbackKey)
        return true
    }
    func manualSelection(preservingUnscopedIn ids: Set<UUID> = []) {
        manualOverride = true
        if activeID != nil && !hasAmbiguousStoredReference(in: ids) { clearActive() }
    }
    /// Manual choices last only until the next camera session.
    func beginSession() { manualOverride = false; outsideApplied = false }
    private enum Resolution {
        case notReady, unchanged, inside(ProfileArea), outside
    }

    private func resolution(for fix: CLLocation?, available: Set<UUID>, scoped: Set<Reference>? = nil,
                            usesPersonalOutside: Bool = false) -> Resolution {
        let enabled = areas.filter { $0.enabled && $0.isValid }
        guard !manualOverride, !enabled.isEmpty else { return .unchanged }
        guard let fix, CLLocationCoordinate2DIsValid(fix.coordinate),
              fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 100,
              abs(fix.timestamp.timeIntervalSinceNow) <= 10 else { return .notReady }

        var nearest: (area: ProfileArea, distance: CLLocationDistance)?
        var unavailableNearby = false
        var applicable: Reference?
        for area in enabled {
            let distance = fix.distance(from: CLLocation(latitude: area.latitude, longitude: area.longitude))
            guard distance - fix.horizontalAccuracy <= area.radius else { continue }
            if let scoped {
                let candidates = matches(area, in: scoped)
                if candidates.isEmpty { unavailableNearby = true; continue }
                // If a previously missing profile returns, never break a real tie by UUID.
                guard candidates.count == 1, let target = candidates.first,
                      applicable == nil || applicable == target else { return .notReady }
                applicable = target
            }
            if distance + fix.horizontalAccuracy <= area.radius {
                if let prior = nearest {
                    if distance < prior.distance || (distance == prior.distance && area.id.uuidString < prior.area.id.uuidString) {
                        nearest = (area, distance)
                    }
                } else { nearest = (area, distance) }
            } else {
                return .notReady
            }
        }
        if let chosen = nearest?.area {
            return available.contains(chosen.profileID) ? .inside(chosen) : .notReady
        }
        if unavailableNearby { return .notReady }
        if usesPersonalOutside { return .outside }
        if let target = fallbackID ?? previousID, !available.contains(target) { return .notReady }
        return enabled.contains { available.contains($0.profileID) } ? .outside : .unchanged
    }

    func isReady(for fix: CLLocation?, available: Set<UUID>) -> Bool {
        if case .notReady = resolution(for: fix, available: available) { return false }
        return true
    }

    private func clearActive() {
        activeID = nil; previousID = nil; activeScope = nil; previousScope = nil
        defaults.removeObject(forKey: autoKey); defaults.removeObject(forKey: previousKey)
        defaults.removeObject(forKey: activeScopeKey); defaults.removeObject(forKey: previousScopeKey)
    }

    /// Resolve the origin only from an explicit stored scope or an unambiguous
    /// currently available reference. Never rewrite legacy rules implicitly.
    func resolveScoped(for fix: CLLocation?, available: Set<Reference>, current: Reference,
                       outsideAtLaunch: Reference? = nil) -> (ready: Bool, selection: Reference?) {
        func reference(_ id: UUID, scope: StampProfilesStore.Scope?) -> StampProfilesStore.Reference? {
            let matches = available.filter { $0.id == id && (scope == nil || $0.scope == scope) }
            return matches.count == 1 ? matches.first : nil
        }
        switch resolution(for: fix, available: Set(available.map(\.id)), scoped: available,
                          usesPersonalOutside: outsideAtLaunch != nil) {
        case .notReady: return (false, nil)
        case .unchanged: return (true, nil)
        case .inside(let area):
            guard let chosen = reference(area.profileID, scope: area.profileScope) else { return (false, nil) }
            outsideApplied = false
            if activeID == nil {
                previousID = current.id; previousScope = current.scope
                defaults.set(current.id.uuidString, forKey: previousKey)
                defaults.set(current.scope.rawValue, forKey: previousScopeKey)
            }
            activeID = chosen.id; activeScope = chosen.scope
            defaults.set(chosen.id.uuidString, forKey: autoKey)
            defaults.set(chosen.scope.rawValue, forKey: activeScopeKey)
            return (true, chosen == current ? nil : chosen)
        case .outside:
            if let personal = outsideAtLaunch {
                guard personal.scope == .local, available.contains(personal) else { return (false, nil) }
                outsideApplied = true
                clearActive()
                return (true, personal == current ? nil : personal)
            }
            guard activeID != nil || !outsideApplied else { return (true, nil) }
            let target: StampProfilesStore.Reference?
            if let fallbackID { target = reference(fallbackID, scope: fallbackScope) }
            else if let previousID { target = reference(previousID, scope: previousScope) }
            else { target = nil }
            if (fallbackID != nil || previousID != nil) && target == nil { return (false, nil) }
            outsideApplied = true
            clearActive()
            return (true, target == current ? nil : target)
        }
    }
}

struct ProfileLocationScopeRepairView: View {
    @ObservedObject var store: StampProfilesStore
    @ObservedObject var rules: ProfileLocationRules
    let expectedUserID: String
    @Environment(\.dismiss) private var dismiss

    private var collisions: Set<UUID> {
        Set(store.profiles.map(\.id)).intersection(store.organizationProfiles.map(\.id))
    }

    var body: some View {
        let repairs = rules.unresolvedScopes(in: collisions)
        List {
            Section {
                Text("Algumas regras antigas não registraram a origem do perfil. Escolha a origem de cada uma; nenhuma foto ou perfil será alterado.")
                    .foregroundStyle(.secondary)
            }
            ForEach(repairs) { repair in
                Section(repair.label) {
                    Button("Perfil local") { rules.assign(.local, to: repair) }
                    Button("Perfil da organização") { rules.assign(.organization, to: repair) }
                }
                .disabled(expectedUserID.isEmpty || store.organizationIdentityUserID != expectedUserID)
            }
            if repairs.isEmpty { Text("Origens definidas.").foregroundStyle(.secondary) }
        }
        .navigationTitle("Origens da localização")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Concluído") { dismiss() } } }
    }
}

struct ProfileLocationSettingsView: View {
    let profile: StampProfile
    let choices: [StampProfilesStore.ScopedProfile]
    let reference: StampProfilesStore.Reference
    let missingFallback: Bool
    let canSave: () -> Bool
    let currentLocation: CLLocation?
    @ObservedObject var rules: ProfileLocationRules
    @Environment(\.dismiss) private var dismiss
    @State private var areas: [ProfileArea]
    @State private var fallback: StampProfilesStore.Reference?
    @State private var fallbackResetConfirmed = false
    @State private var editing: ProfileArea?
    @State private var hasConflict = false

    init(profile: StampProfile, choices: [StampProfilesStore.ScopedProfile], scope: StampProfilesStore.Scope,
         currentLocation: CLLocation?, rules: ProfileLocationRules, canSave: @escaping () -> Bool = { true }) {
        self.profile = profile; self.choices = choices; self.currentLocation = currentLocation; self.rules = rules
        self.canSave = canSave
        let ref = StampProfilesStore.Reference(id: profile.id, scope: scope)
        reference = ref
        let collision = choices.filter { $0.reference.id == profile.id }.count > 1
        _areas = State(initialValue: rules.areas(for: ref, ambiguous: collision))
        let matches = choices.filter { $0.reference.id == rules.fallbackID && (rules.fallbackScope == nil || $0.reference.scope == rules.fallbackScope) }
        missingFallback = rules.fallbackID != nil && matches.count != 1
        _fallback = State(initialValue: matches.count == 1 ? matches.first?.reference : nil)
    }
    var body: some View {
        let counts = Dictionary(grouping: choices, by: { $0.reference.id })
        let collisions = Set(counts.filter { $0.value.count > 1 }.map(\.key))
        let unresolved = rules.unresolvedScopes(in: collisions)
        Form {
            if !unresolved.isEmpty {
                Text("Antes de salvar, escolha as origens das regras antigas em Ativação por localização na câmera.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("Locais de \(profile.name)") {
                ForEach(areas) { area in
                    Button { FotomarcoHaptics.play(.buttons); editing = area } label: {
                        HStack {
                            Image(systemName: "mappin.circle.fill").foregroundStyle(.yellow)
                            VStack(alignment: .leading) {
                                Text(area.name.isEmpty ? "Local" : area.name).foregroundStyle(.primary)
                                Text("Raio de \(Int(area.radius)) m\(area.enabled ? "" : " · Desativado")").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(); Image(systemName: "chevron.right").foregroundStyle(.secondary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }.onDelete { areas.remove(atOffsets: $0) }
                Button { FotomarcoHaptics.play(.buttons); let fix = currentLocation?.coordinate
                    editing = ProfileArea(profileID: profile.id, name: "Novo local", latitude: fix?.latitude ?? -14.235, longitude: fix?.longitude ?? -51.925, radius: 200, profileScope: reference.scope)
                } label: { Label("Adicionar local", systemImage: "plus.circle.fill") }
            }
            Section {
                if missingFallback && !fallbackResetConfirmed {
                    Text("O perfil configurado para fora das áreas não está disponível. Escolha outro perfil ou confirme o uso do perfil anterior.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button("Usar perfil anterior") { fallback = nil; fallbackResetConfirmed = true }
                }
                Picker("Fora das áreas", selection: $fallback) {
                    Text("Perfil anterior").tag(Optional<StampProfilesStore.Reference>.none)
                    ForEach(choices) { item in
                        let name = item.profile.name.isEmpty ? "Sem nome" : item.profile.name
                        if item.reference.scope == .organization {
                            Label(name, systemImage: GalleryProfileVisibility.organizationIcon).tag(Optional(item.reference))
                        } else { Text(name + " · Local").tag(Optional(item.reference)) }
                    }
                }
                .onChange(of: fallback) { _, _ in fallbackResetConfirmed = true }
            } footer: { Text("Esta escolha vale para todos os perfis. Ao sair de todas as áreas, o perfil escolhido será aplicado. As áreas são verificadas enquanto o Photomark está aberto e precisam de permissão de localização. A localização pode demorar a atualizar.") }
        }
        .navigationTitle("Ativação por localização").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Salvar") {
                guard canSave() else { return }
                if rules.saveScoped(reference, areas: areas, fallback: fallback, available: Set(choices.map(\.reference))) { dismiss() } else { hasConflict = true }
            }.disabled(!unresolved.isEmpty || (missingFallback && !fallbackResetConfirmed)) }
        }
        .alert("Áreas sobrepostas", isPresented: $hasConflict) {
            Button("OK", role: .cancel) {}
        } message: { Text("Um local se sobrepõe à área de outro perfil. Ajuste a posição ou o raio para salvar.") }
        .sheet(item: $editing) { area in
            NavigationStack {
                ProfileAreaEditor(area: area, reference: reference, choices: choices, rules: rules, currentLocation: currentLocation, isExisting: areas.contains(where: { $0.id == area.id })) { result in
                    if let index = areas.firstIndex(where: { $0.id == result.id }) { areas[index] = result }
                    else { areas.append(result) }
                }
            }
        }
    }
}

private struct ProfileAreaEditor: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var liveLocation = LocationService()
    @State private var area: ProfileArea
    @State private var position: MapCameraPosition
    @State private var locationKnown: Bool
    @State private var positioned: Bool
    @State private var pendingRecenter = false
    @State private var mapHeading = 0.0
    @State private var mapDistance = 1000.0
    @State private var mapCenter: CLLocationCoordinate2D
    @State private var appearance: PhotomarkMapAppearance = .hybrid
    @State private var searching = false
    let isExisting: Bool
    let choices: [StampProfilesStore.ScopedProfile]
    @ObservedObject var rules: ProfileLocationRules
    let save: (ProfileArea) -> Void
    let reference: StampProfilesStore.Reference
    init(area: ProfileArea, reference: StampProfilesStore.Reference, choices: [StampProfilesStore.ScopedProfile], rules: ProfileLocationRules, currentLocation: CLLocation?, isExisting: Bool, save: @escaping (ProfileArea) -> Void) {
        self.reference = reference
        _area = State(initialValue: area)
        _mapCenter = State(initialValue: area.coordinate)
        let locationKnown = isExisting || currentLocation != nil
        _locationKnown = State(initialValue: locationKnown)
        _positioned = State(initialValue: false)
        self.isExisting = isExisting; self.choices = choices; self.rules = rules
        let distance = locationKnown ? max(1000, area.radius * 4) : 5_000_000
        _position = State(initialValue: .region(MKCoordinateRegion(center: area.coordinate, latitudinalMeters: distance, longitudinalMeters: distance)))
        self.save = save
    }
    private var conflicts: [ProfileArea] {
        rules.conflicts(for: area, editing: reference, available: Set(choices.map(\.reference)))
    }
    private func conflictLabel(_ conflict: ProfileArea) -> String {
        let matching = choices.filter { $0.reference.id == conflict.profileID && (conflict.profileScope == nil || $0.reference.scope == conflict.profileScope) }
        let profile = matching.count == 1 ? matching[0].profile.name : "Perfil não identificado"
        let location = conflict.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return location.isEmpty ? profile : "\(profile) · \(location)"
    }
    private func frameConflicts(_ conflicts: [ProfileArea]) {
        guard !conflicts.isEmpty else { return }
        let center = CLLocation(latitude: area.latitude, longitude: area.longitude)
        let outerRadius = conflicts.reduce(area.radius) { radius, other in
            let distance = center.distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
            return max(radius, distance + other.radius)
        }
        // Keep the crosshair on the draft center. Showing the overlap must not move the draft.
        positioned = true
        pendingRecenter = false
        let span = max(500, outerRadius * 2.6)
        position = .region(MKCoordinateRegion(center: area.coordinate,
                                              latitudinalMeters: span, longitudinalMeters: span))
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("Arraste o mapa para posicionar o centro da área.").font(.footnote).foregroundStyle(.secondary)
            ZStack(alignment: .topTrailing) {
                Map(position: $position) {
                    ForEach(conflicts) { conflict in
                        MapCircle(center: conflict.coordinate, radius: conflict.radius)
                            .foregroundStyle(.red.opacity(0.3))
                        Marker(conflictLabel(conflict), coordinate: conflict.coordinate).tint(.red)
                    }
                    MapCircle(center: area.coordinate, radius: area.radius).foregroundStyle(.yellow.opacity(0.20))
                    Marker("Centro", coordinate: area.coordinate).tint(.yellow)
                    UserAnnotation()
                }
                .mapStyle(appearance.style)
                .onMapCameraChange(frequency: .onEnd) { context in
                    mapHeading = context.camera.heading; mapDistance = context.camera.distance; mapCenter = context.region.center
                    if position.positionedByUser {
                        positioned = true
                        area.latitude = context.region.center.latitude; area.longitude = context.region.center.longitude
                        if context.region.span.latitudeDelta < 0.25 { locationKnown = true }
                    }
                }
                .overlay { Image(systemName: "plus").foregroundStyle(.yellow).allowsHitTesting(false) }
                VStack(spacing: 4) {
                    PhotomarkMapStylePicker(appearance: $appearance)
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        position = .camera(MapCamera(centerCoordinate: mapCenter, distance: mapDistance, heading: 0, pitch: 0))
                    } label: {
                        Image(systemName: "safari.fill").font(.system(size: 21, weight: .medium))
                            .rotationEffect(.degrees(-mapHeading)).frame(width: 44, height: 44)
                    }.accessibilityLabel("Orientar mapa para o norte")
                    Button {
                        FotomarcoHaptics.play(.buttons)
                        if let fix = liveLocation.location { recenter(fix.coordinate) }
                        else { pendingRecenter = true; liveLocation.setEnabled(true) }
                    } label: { Image(systemName: "location.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel("Centralizar na minha localização")
                }.padding(4).modifier(GalleryControlSurface(rounded: true)).padding(12)
            }
            .clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(alignment: .topLeading) {
                PhotomarkMapSearchButton { searching = true }.padding(12)
            }
            if !locationKnown { Text("Aguardando localização. Você também pode pesquisar ou escolher um lugar no mapa.").font(.caption).foregroundStyle(.secondary) }
            TextField("Nome do local", text: $area.name).textFieldStyle(.roundedBorder)
            HStack { Text("Raio"); Slider(value: $area.radius, in: 50...5000, step: 50).tint(.yellow); Text("\(Int(area.radius)) m").monospacedDigit().frame(width: 70, alignment: .trailing) }
            Toggle("Ativar neste local", isOn: $area.enabled)
            if !conflicts.isEmpty {
                Button {
                    FotomarcoHaptics.play(.buttons)
                    frameConflicts(conflicts)
                } label: {
                    Label("Enquadrar áreas em conflito", systemImage: "viewfinder")
                        .font(.footnote.weight(.semibold))
                }.buttonStyle(.bordered).tint(.yellow)
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(conflicts) { conflict in
                            Label("\(conflictLabel(conflict)) · \(Int(conflict.radius)) m",
                                  systemImage: "exclamationmark.triangle.fill")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.top)
                .frame(height: conflicts.count > 1 ? 70 : 36)
                .font(.footnote).foregroundStyle(.yellow)
                .accessibilityLabel("Áreas sobrepostas")
            }
        }.padding().navigationTitle("Local e raio").navigationBarTitleDisplayMode(.inline)
        .onAppear { liveLocation.setEnabled(true) }
        .onDisappear { liveLocation.setEnabled(false) }
        .onReceive(liveLocation.$location) { fix in
            guard let fix, pendingRecenter || !positioned else { return }
            if isExisting && !pendingRecenter {
                positioned = true
                position = .camera(MapCamera(centerCoordinate: fix.coordinate, distance: max(1000, area.radius * 4), heading: 0, pitch: 0))
            } else { recenter(fix.coordinate) }
        }
        .sheet(isPresented: $searching) {
            ProfilePlaceSearch { coordinate in recenter(coordinate) }
        }
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Salvar") { if area.isValid && locationKnown && conflicts.isEmpty { save(area); dismiss() } }.disabled(!area.isValid || !locationKnown || !conflicts.isEmpty) }
        }
    }
    private func recenter(_ coordinate: CLLocationCoordinate2D) {
        pendingRecenter = false; positioned = true; locationKnown = true
        area.latitude = coordinate.latitude; area.longitude = coordinate.longitude
        position = .camera(MapCamera(centerCoordinate: coordinate, distance: max(1000, area.radius * 4), heading: 0, pitch: 0))
    }
}

@MainActor
final class PlaceSearchSuggestions: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    @Published private(set) var unavailable = false
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }
    func update(_ query: String) {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        results = []; unavailable = false
        completer.queryFragment = text
    }
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.results = self.completer.queryFragment.isEmpty ? [] : self.completer.results
            self.unavailable = false
        }
    }
    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.results = []
            self.unavailable = !self.completer.queryFragment.isEmpty
        }
    }
}

struct ProfilePlaceSearch: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var suggestions = PlaceSearchSuggestions()
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var loading = false
    @State private var message: String?
    let select: (CLLocationCoordinate2D) -> Void

    var body: some View {
        NavigationStack {
            List {
                HStack {
                    TextField("Endereço ou lugar", text: $query).submitLabel(.search).onSubmit(search).disabled(loading)
                    Button("Buscar", action: search).disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading)
                }
                if loading { ProgressView("Buscando lugares…") }
                if let message { Text(message).foregroundStyle(.secondary) }
                if results.isEmpty && !loading && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ForEach(Array(suggestions.results.enumerated()), id: \.offset) { _, suggestion in
                        Button { resolve(suggestion) } label: {
                            VStack(alignment: .leading) {
                                Text(suggestion.title)
                                if !suggestion.subtitle.isEmpty { Text(suggestion.subtitle).font(.caption).foregroundStyle(.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if suggestions.unavailable { Text("Sugestões indisponíveis. Você pode tentar buscar novamente.").font(.footnote).foregroundStyle(.secondary) }
                }
                ForEach(Array(results.enumerated()), id: \.offset) { _, item in
                    Button {
                        select(item.placemark.coordinate)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.name ?? "Lugar")
                            if let address = item.placemark.title { Text(address).font(.caption).foregroundStyle(.secondary) }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .navigationTitle("Pesquisar lugar").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } } }
            .onChange(of: query) { _, value in results = []; message = nil; suggestions.update(value) }
        }
    }
    private func resolve(_ suggestion: MKLocalSearchCompletion) {
        loading = true; message = nil
        Task { @MainActor in
            do {
                let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: suggestion)).start()
                if let item = response.mapItems.first { select(item.placemark.coordinate); dismiss() }
                else { message = "Não foi possível localizar esse lugar. Tente outra sugestão." }
            } catch { message = "Não foi possível pesquisar. Confira a conexão e tente novamente." }
            loading = false
        }
    }
    private func search() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty, !loading else { return }
        loading = true; message = nil; results = []
        Task { @MainActor in
            let request = MKLocalSearch.Request(); request.naturalLanguageQuery = term
            do {
                results = try await MKLocalSearch(request: request).start().mapItems
                if results.isEmpty { message = "Nenhum lugar encontrado." }
            } catch { message = "Não foi possível pesquisar. Confira a conexão e tente novamente." }
            loading = false
        }
    }
}
