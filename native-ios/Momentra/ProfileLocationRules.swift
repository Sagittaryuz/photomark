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

    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) &&
        (-180...180).contains(longitude) && radius.isFinite && (50...5000).contains(radius)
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
    @Published private(set) var areas: [ProfileArea]
    @Published private(set) var fallbackID: UUID?
    private var activeID: UUID?
    private var previousID: UUID?
    private var manualOverride = false
    private var outsideApplied = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        areas = defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([ProfileArea].self, from: $0) } ?? []
        fallbackID = defaults.string(forKey: fallbackKey).flatMap(UUID.init(uuidString:))
        activeID = defaults.string(forKey: autoKey).flatMap(UUID.init(uuidString:))
        previousID = defaults.string(forKey: previousKey).flatMap(UUID.init(uuidString:))
    }
    var hasEnabledAreas: Bool { areas.contains { $0.enabled && $0.isValid } }
    func hasEnabledAreas(for ids: Set<UUID>) -> Bool {
        areas.contains { $0.enabled && $0.isValid && ids.contains($0.profileID) }
    }
    func areas(for profileID: UUID) -> [ProfileArea] { areas.filter { $0.profileID == profileID } }
    func conflicts(for area: ProfileArea) -> [ProfileArea] {
        guard area.isValid else { return [] }
        let center = CLLocation(latitude: area.latitude, longitude: area.longitude)
        return areas.filter { other in
            guard other.profileID != area.profileID, other.isValid else { return false }
            let otherCenter = CLLocation(latitude: other.latitude, longitude: other.longitude)
            return center.distance(from: otherCenter) <= area.radius + other.radius
        }
    }
    @discardableResult
    func save(_ profileID: UUID, areas edited: [ProfileArea], fallback: UUID?) -> Bool {
        let valid = edited.filter { $0.profileID == profileID && $0.isValid }
        guard valid.count == edited.count, valid.allSatisfy({ conflicts(for: $0).isEmpty }) else { return false }
        areas.removeAll { $0.profileID == profileID }
        areas.append(contentsOf: valid)
        if let data = try? JSONEncoder().encode(areas) { defaults.set(data, forKey: key) }
        fallbackID = fallback
        defaults.set(fallback?.uuidString, forKey: fallbackKey)
        return true
    }
    func manualSelection() {
        manualOverride = true
        if activeID != nil { clearActive() }
    }
    /// Manual choices last only until the next camera session.
    func beginSession() { manualOverride = false; outsideApplied = false }
    func isReady(for fix: CLLocation?, available: Set<UUID>) -> Bool {
        let enabled = areas.filter { $0.enabled && $0.isValid }
        guard !enabled.isEmpty else { return true }
        if manualOverride { return true }
        guard let fix, fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 100,
              abs(fix.timestamp.timeIntervalSinceNow) <= 10 else { return false }
        let measured = enabled.map { area in
            (area, fix.distance(from: CLLocation(latitude: area.latitude, longitude: area.longitude)))
        }
        // A location whose uncertainty crosses any boundary cannot safely identify the profile.
        guard measured.allSatisfy({ $0.1 + fix.horizontalAccuracy <= $0.0.radius || $0.1 - fix.horizontalAccuracy > $0.0.radius }) else { return false }
        let inside = measured.filter { $0.1 + fix.horizontalAccuracy <= $0.0.radius }
            .sorted { a, b in a.1 == b.1 ? a.0.id.uuidString < b.0.id.uuidString : a.1 < b.1 }
        if let inside = inside.first {
            return available.contains(inside.0.profileID)
        }
        if let fallbackID { return available.contains(fallbackID) }
        if let previousID { return available.contains(previousID) }
        return true
    }
    private func clearActive() {
        activeID = nil; previousID = nil
        defaults.removeObject(forKey: autoKey); defaults.removeObject(forKey: previousKey)
    }
    func selection(for fix: CLLocation?, available: Set<UUID>, current: UUID) -> UUID? {
        guard !manualOverride, isReady(for: fix, available: available) else { return nil }
        guard let fix, fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 100,
              abs(fix.timestamp.timeIntervalSinceNow) <= 10 else { return nil }
        let eligible = areas.filter { $0.enabled && $0.isValid && available.contains($0.profileID) }
        guard !eligible.isEmpty else { return nil }
        let measured = eligible.map { area in
            (area, fix.distance(from: CLLocation(latitude: area.latitude, longitude: area.longitude)))
        }
        let inside = measured.filter { $0.1 + fix.horizontalAccuracy <= $0.0.radius }
            .sorted { a, b in a.1 == b.1 ? a.0.id.uuidString < b.0.id.uuidString : a.1 < b.1 }
        if let chosen = inside.first?.0.profileID {
            outsideApplied = false
            if activeID == nil {
                previousID = current
                defaults.set(current.uuidString, forKey: previousKey)
            }
            activeID = chosen; defaults.set(chosen.uuidString, forKey: autoKey)
            return chosen == current ? nil : chosen
        }
        // Uncertainty touching any boundary must not trigger a profile change.
        guard measured.allSatisfy({ $0.1 - fix.horizontalAccuracy > $0.0.radius }) else { return nil }
        guard activeID != nil || !outsideApplied else { return nil }
        outsideApplied = true
        let target = fallbackID.flatMap { available.contains($0) ? $0 : nil }
            ?? previousID.flatMap { available.contains($0) ? $0 : nil }
        clearActive()
        return target == current ? nil : target
    }
}

struct ProfileLocationSettingsView: View {
    let profile: StampProfile
    let profiles: [StampProfile]
    let currentLocation: CLLocation?
    @ObservedObject var rules: ProfileLocationRules
    @Environment(\.dismiss) private var dismiss
    @State private var areas: [ProfileArea]
    @State private var fallback: UUID?
    @State private var editing: ProfileArea?
    @State private var hasConflict = false

    init(profile: StampProfile, profiles: [StampProfile], currentLocation: CLLocation?, rules: ProfileLocationRules = .shared) {
        self.profile = profile; self.profiles = profiles; self.currentLocation = currentLocation; self.rules = rules
        _areas = State(initialValue: rules.areas(for: profile.id))
        _fallback = State(initialValue: rules.fallbackID)
    }
    var body: some View {
        Form {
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
                    editing = ProfileArea(profileID: profile.id, name: "Novo local", latitude: fix?.latitude ?? -14.235, longitude: fix?.longitude ?? -51.925, radius: 200)
                } label: { Label("Adicionar local", systemImage: "plus.circle.fill") }
            }
            Section {
                Picker("Fora das áreas", selection: $fallback) {
                    Text("Perfil anterior").tag(Optional<UUID>.none)
                    ForEach(profiles) { item in Text(item.name.isEmpty ? "Sem nome" : item.name).tag(Optional(item.id)) }
                }
            } footer: { Text("Esta escolha vale para todos os perfis. Ao sair de todas as áreas, o perfil escolhido será aplicado. As áreas são verificadas enquanto o Photomark está aberto e precisam de permissão de localização. A localização pode demorar a atualizar.") }
        }
        .navigationTitle("Ativação por localização").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Salvar") {
                if rules.save(profile.id, areas: areas, fallback: fallback) { dismiss() } else { hasConflict = true }
            } }
        }
        .alert("Áreas sobrepostas", isPresented: $hasConflict) {
            Button("OK", role: .cancel) {}
        } message: { Text("Um local se sobrepõe à área de outro perfil. Ajuste a posição ou o raio para salvar.") }
        .sheet(item: $editing) { area in
            NavigationStack {
                ProfileAreaEditor(area: area, profiles: profiles, rules: rules, currentLocation: currentLocation, isExisting: areas.contains(where: { $0.id == area.id })) { result in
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
    let profiles: [StampProfile]
    @ObservedObject var rules: ProfileLocationRules
    let save: (ProfileArea) -> Void
    init(area: ProfileArea, profiles: [StampProfile], rules: ProfileLocationRules, currentLocation: CLLocation?, isExisting: Bool, save: @escaping (ProfileArea) -> Void) {
        _area = State(initialValue: area)
        _mapCenter = State(initialValue: area.coordinate)
        let locationKnown = isExisting || currentLocation != nil
        _locationKnown = State(initialValue: locationKnown)
        _positioned = State(initialValue: false)
        self.isExisting = isExisting; self.profiles = profiles; self.rules = rules
        let distance = locationKnown ? max(1000, area.radius * 4) : 5_000_000
        _position = State(initialValue: .region(MKCoordinateRegion(center: area.coordinate, latitudinalMeters: distance, longitudinalMeters: distance)))
        self.save = save
    }
    private var conflicts: [ProfileArea] { rules.conflicts(for: area) }
    var body: some View {
        VStack(spacing: 12) {
            Text("Arraste o mapa para posicionar o centro da área.").font(.footnote).foregroundStyle(.secondary)
            ZStack(alignment: .topTrailing) {
                Map(position: $position) {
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
                    Menu {
                        Picker("Visualização", selection: $appearance) {
                            ForEach(PhotomarkMapAppearance.allCases) { item in Text(item.rawValue).tag(item) }
                        }
                    } label: { Image(systemName: "map.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel("Tipo de mapa").accessibilityValue(appearance.rawValue)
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
                Button { FotomarcoHaptics.play(.buttons); searching = true } label: {
                    Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                        .modifier(GalleryControlSurface(rounded: true))
                }.accessibilityLabel("Pesquisar lugar").padding(12)
            }
            if !locationKnown { Text("Aguardando localização. Você também pode pesquisar ou escolher um lugar no mapa.").font(.caption).foregroundStyle(.secondary) }
            TextField("Nome do local", text: $area.name).textFieldStyle(.roundedBorder)
            HStack { Text("Raio"); Slider(value: $area.radius, in: 50...5000, step: 50).tint(.yellow); Text("\(Int(area.radius)) m").monospacedDigit().frame(width: 70, alignment: .trailing) }
            Toggle("Ativar neste local", isOn: $area.enabled)
            if !conflicts.isEmpty {
                let names = Set(conflicts.map { conflict in profiles.first(where: { $0.id == conflict.profileID })?.name ?? "Outro perfil" }).sorted()
                Label("Esta área se sobrepõe a: \(names.joined(separator: ", ")). Ajuste a posição ou o raio.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.yellow)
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
    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = completer.queryFragment.isEmpty ? [] : completer.results
        unavailable = false
    }
    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        results = []; unavailable = !completer.queryFragment.isEmpty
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
