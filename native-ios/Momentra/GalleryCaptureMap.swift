import SwiftUI
import MapKit
import Photos
#if DEBUG
import UIKit
#endif

struct GalleryMapCoordinate: Codable {
    let latitude: Double
    let longitude: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
}

struct GalleryMapMarker: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let item: GalleryItem

    static func project(_ photos: [GalleryItem], records: [GalleryMapRecord]) -> [Self] {
        let locations = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return photos.compactMap { item in
            let id = item.mapRecordKey
            guard let location = locations[id] else { return nil }
            return Self(id: id, coordinate: .init(latitude: location.latitude, longitude: location.longitude), item: item)
        }
    }

    /// Pick a located source first. A preferred copy without metadata must not
    /// hide another available copy of the same scoped capture.
    static func forDisplay(_ photos: [GalleryItem], records: [GalleryMapRecord]) -> [Self] {
        let located = project(Array(photos.reversed()), records: records)
        var seen = Set<String>()
        return located.filter { seen.insert($0.item.mapDisplayKey).inserted }
    }
}

private struct GalleryMapPin: Identifiable {
    let id: String
    let coordinate: CLLocationCoordinate2D
    let row: GalleryCaptureRow
}

private struct GalleryMapCoincidentPhotos: Identifiable {
    let id: String
    let markers: [GalleryMapPin]
}

enum GalleryMapHitTesting {
    static func overlaps(_ first: CGPoint, _ second: CGPoint) -> Bool {
        abs(first.x - second.x) < 72 && abs(first.y - second.y) < 88
    }
}

enum GalleryMapBinning {
    static func key(latitude: Double, longitude: Double, span: Double) -> String {
        let size = max(0.0001, min(90, span / 5))
        return "\(Int(floor((latitude + 90) / size))):\(Int(floor((longitude + 180) / size)))"
    }
}

enum GalleryMapFraming {
    /// Fit the shortest longitude arc, including captures on either side of the date line.
    static func region(for coordinates: [CLLocationCoordinate2D]) -> MKCoordinateRegion? {
        let valid = coordinates.filter { CLLocationCoordinate2DIsValid($0) && $0.latitude.isFinite && $0.longitude.isFinite }
        guard let first = valid.first else { return nil }
        let minLat = valid.map(\.latitude).min() ?? first.latitude
        let maxLat = valid.map(\.latitude).max() ?? first.latitude
        let longitudes = valid.map { ($0.longitude + 360).truncatingRemainder(dividingBy: 360) }.sorted()
        var largestGap = -1.0
        var start = longitudes[0]
        for index in longitudes.indices {
            let next = index + 1 < longitudes.count ? longitudes[index + 1] : longitudes[0] + 360
            let gap = next - longitudes[index]
            if gap > largestGap { largestGap = gap; start = next.truncatingRemainder(dividingBy: 360) }
        }
        let longitudeWidth = max(0, 360 - largestGap)
        let longitudeCenter = (start + longitudeWidth / 2 + 180).truncatingRemainder(dividingBy: 360) - 180
        return MKCoordinateRegion(center: .init(latitude: (minLat + maxLat) / 2, longitude: longitudeCenter),
            span: .init(latitudeDelta: min(180, max(0.005, (maxLat - minLat) * 1.6)),
                        longitudeDelta: min(360, max(0.005, longitudeWidth * 1.6))))
    }
}

/// The source is the Fotomarco capture projection; unrelated Photos assets are never fetched.
struct GalleryCaptureMap: View {
    let items: [GalleryItem]
    var allItems: [GalleryItem]? = nil
    let open: (GalleryItem) -> Void
    @ObservedObject var store: GalleryMapStore
    var bottomInset: CGFloat = 0
    var locatesUser = true
    var privatePhotos: [GalleryOwnerPhoto] = []
    var privateLocationsLoading = false
    var allPrivatePhotos: [GalleryOwnerPhoto]? = nil
    var openPrivate: (GalleryOwnerPhoto) -> Void = { _ in }
    var privateThumbnail: (GalleryOwnerPhoto) -> AnyView = { _ in AnyView(Color.black) }
    var retryLocations: () -> Void = {}
    var frameGeneration = 0
    @AppStorage("native.gps.enabled") private var captureLocationEnabled = false
    @StateObject private var currentLocation = LocationService()
    @State private var position: MapCameraPosition = .automatic
    @State private var centeredOnCurrentLocation = false
    @State private var pendingRecenter = false
    @State private var mapHeading = 0.0
    @State private var appearance: PhotomarkMapAppearance = .hybrid
    @State private var searching = false
    @State private var searchedLocation = false
    @State private var coincidentPhotos: GalleryMapCoincidentPhotos?
    @State private var pendingPhoto: GalleryCaptureRow?
    @State private var nearbyRegion: HistoryRegion?
    @State private var nearbySelection: GalleryItem.ID = ""
    @State private var pressPoint: CGPoint?
    @State private var pressTask: Task<Void, Never>?
    @State private var pressExpanded = false
    @State private var pressMoved = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var mapScope

    private var photos: [GalleryItem] {
        items
    }

    private struct HistoryRegion {
        var center: CLLocationCoordinate2D
        var radius: CLLocationDistance
    }

    private func privatePins(for photos: [GalleryOwnerPhoto]) -> [GalleryMapPin] {
        photos.compactMap { photo in
            guard let location = photo.photo.location else { return nil }
            let coordinate = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
            guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }
            return GalleryMapPin(id: photo.id, coordinate: coordinate, row: .privatePhoto(photo))
        }
    }

    private var clusters: [GalleryMapPin] {
        GalleryMapMarker.forDisplay(photos, records: store.records).map {
            GalleryMapPin(id: $0.id, coordinate: $0.coordinate, row: .ordinary($0.item))
        } + privatePins(for: privatePhotos)
    }

    private struct LocationSummary { let text: String; let hasFailure: Bool }

    private func locationSummary(markers: [GalleryMapPin]) -> LocationSummary? {
        let ordinary = Set(photos.map(\.mapDisplayKey))
        let privateKeys = Set(privatePhotos.map { "private/" + $0.id })
        let all = ordinary.union(privateKeys)
        guard !all.isEmpty else { return nil }
        let located = Set(markers.map { marker -> String in
            switch marker.row {
            case .ordinary(let item): return item.mapDisplayKey
            case .privatePhoto(let item): return "private/" + item.id
            }
        })
        let pendingOrdinary = Set(photos.filter { store.pendingKeys.contains($0.mapRecordKey) }.map(\.mapDisplayKey))
        let pendingPrivate = privateLocationsLoading
            ? Set(privatePhotos.filter { $0.photo.location == nil }.map { "private/" + $0.id }) : []
        let pending = pendingOrdinary.union(pendingPrivate)
        let failed = Set(photos.filter { store.failedKeys.contains($0.mapRecordKey) }.map(\.mapDisplayKey))
        let counts = GalleryMapStatus.counts(all: all, located: located, pending: pending, failed: failed)
        var parts = ["\(counts.located.formatted()) no mapa"]
        if counts.pending > 0 { parts.append("\(counts.pending.formatted()) buscando") }
        if counts.failed > 0 { parts.append("\(counts.failed.formatted()) com falha") }
        if counts.missing > 0 { parts.append("\(counts.missing.formatted()) sem localização") }
        return LocationSummary(text: parts.joined(separator: " · "), hasFailure: counts.failed > 0)
    }

    private func showHistory(at center: CLLocationCoordinate2D, edge: CLLocationCoordinate2D) {
        let radius = CLLocation(latitude: center.latitude, longitude: center.longitude)
            .distance(from: CLLocation(latitude: edge.latitude, longitude: edge.longitude))
        guard radius.isFinite, radius > 0 else { return }
        FotomarcoHaptics.play(.galleryHold)
        nearbySelection = ""
        nearbyRegion = HistoryRegion(center: center, radius: radius)
    }

    private func historyRows(in region: HistoryRegion) -> [GalleryCaptureRow] {
        let available = allItems ?? items
        let candidates = GalleryMapMarker.project(available, records: store.records)
        let center = CLLocation(latitude: region.center.latitude, longitude: region.center.longitude)
        let privateRows = privatePins(for: allPrivatePhotos ?? privatePhotos).filter { pin in
            center.distance(from: CLLocation(latitude: pin.coordinate.latitude,
                                             longitude: pin.coordinate.longitude)) <= region.radius
        }
        return (Self.photos(in: candidates, center: region.center, radius: region.radius).map(GalleryCaptureRow.ordinary)
                + privateRows.map(\.row)).sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
        }
    }

    private func openRow(_ row: GalleryCaptureRow) {
        switch row {
        case .ordinary(let item): open(item)
        case .privatePhoto(let photo):
            if (allPrivatePhotos ?? privatePhotos).contains(where: { $0.id == photo.id }) { openPrivate(photo) }
        }
    }

    @ViewBuilder private func thumbnail(for row: GalleryCaptureRow) -> some View {
        switch row {
        case .ordinary(let item): item.mapThumbnail()
        case .privatePhoto(let photo):
            if (allPrivatePhotos ?? privatePhotos).contains(where: { $0.id == photo.id }) { privateThumbnail(photo) }
        }
    }

    var body: some View {
        let markers = clusters
        return ZStack(alignment: .topTrailing) {
            MapReader { proxy in
            ZStack(alignment: .topLeading) {
            Map(position: $position) {
                ForEach(markers) { cluster in
                    Annotation(cluster.row.ordinaryItem?.isVideo == true ? "Vídeo" : "Foto", coordinate: cluster.coordinate, anchor: .bottom) {
                        Button {
                            FotomarcoHaptics.play(.gallery)
                            let selectedPoint = proxy.convert(cluster.coordinate, to: .local)
                            let sameLocation = markers.filter { marker in
                                if marker.id == cluster.id { return true }
                                if let selectedPoint, let point = proxy.convert(marker.coordinate, to: .local) {
                                    return GalleryMapHitTesting.overlaps(selectedPoint, point)
                                }
                                return marker.coordinate.latitude == cluster.coordinate.latitude && marker.coordinate.longitude == cluster.coordinate.longitude
                            }
                            if sameLocation.count == 1 { openRow(cluster.row) }
                            else { coincidentPhotos = .init(id: cluster.id, markers: sameLocation) }
                        } label: {
                            mapMarker(cluster)
                        }.buttonStyle(.plain)
                            .highPriorityGesture(LongPressGesture(minimumDuration: 1.1, maximumDistance: 12)
                                .onEnded { _ in
                                    guard let point = proxy.convert(cluster.coordinate, to: .local),
                                          let edge = proxy.convert(CGPoint(x: point.x + 105, y: point.y), from: .local)
                                    else { return }
                                    showHistory(at: cluster.coordinate, edge: edge)
                                })
                            .accessibilityIdentifier("gallery.map.marker.\(cluster.row.ordinaryItem?.captureIDForUpload?.uuidString ?? cluster.id)")
                    }.annotationTitles(.hidden)
                }
                UserAnnotation()
            }
            .mapStyle(appearance.style)
            .mapScope(mapScope)
            .onMapCameraChange(frequency: .continuous) { context in
                if abs(mapHeading - context.camera.heading) >= 0.5 { mapHeading = context.camera.heading }
            }
            .accessibilityLabel("Mapa das capturas do Photomark")
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { value in
                if pressPoint == nil && !pressMoved {
                    let point = value.startLocation
                    // Let photo markers handle their own taps and long presses.
                    let onMarker = markers.contains { marker in
                        guard let p = proxy.convert(marker.coordinate, to: .local) else { return false }
                        return abs(point.x - p.x) <= 40 && point.y >= p.y - 90 && point.y <= p.y + 4
                    }
                    guard !onMarker else { pressMoved = true; return }
                    pressPoint = point
                    FotomarcoHaptics.play(.gallery)
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 1.1)) { pressExpanded = true }
                    let center = proxy.convert(point, from: .local)
                    let edge = proxy.convert(CGPoint(x: point.x + 105, y: point.y), from: .local)
                    pressTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(1100))
                        guard !Task.isCancelled, let center, let edge else { return }
                        showHistory(at: center, edge: edge)
                    }
                } else if hypot(value.translation.width, value.translation.height) > 12 {
                    pressTask?.cancel(); pressTask = nil
                    pressPoint = nil; pressExpanded = false; pressMoved = true
                }
            }.onEnded { _ in
                pressTask?.cancel(); pressTask = nil
                pressMoved = false
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    pressPoint = nil; pressExpanded = false
                }
            })
            if let point = pressPoint {
                Circle().stroke(.white.opacity(0.65), lineWidth: 1.5)
                    .frame(width: pressExpanded ? 210 : 20, height: pressExpanded ? 210 : 20)
                    .position(point).allowsHitTesting(false)
                Circle().stroke(.yellow.opacity(0.55), lineWidth: 1)
                    .frame(width: pressExpanded ? 150 : 12, height: pressExpanded ? 150 : 12)
                    .position(point).allowsHitTesting(false)
            }
            }
            }
            VStack(spacing: 4) {
                PhotomarkMapStylePicker(appearance: $appearance)
                Button {
                    FotomarcoHaptics.play(.gallery)
                    if let location = currentLocation.location {
                        recenter(on: location)
                    } else {
                        pendingRecenter = true
                        currentLocation.setEnabled(true)
                    }
                } label: {
                    Image(systemName: "safari.fill")
                        .font(.system(size: 21, weight: .medium))
                        .rotationEffect(.degrees(-mapHeading))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .accessibilityLabel("Centralizar na minha localização e orientar para o norte")
            }
            .padding(4)
            .modifier(GalleryControlSurface(rounded: true))
            .padding(12)
            if store.loading && photos.contains(where: { store.pendingKeys.contains($0.mapRecordKey) }) {
                EmptyView() // The summary above the map reports ongoing work.
            } else if markers.isEmpty && photos.contains(where: { store.failedKeys.contains($0.mapRecordKey) }) {
                Button("Não foi possível carregar as localizações. Tentar novamente", action: retryLocations)
                    .font(.footnote).padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if markers.isEmpty {
                Text(photos.isEmpty && privatePhotos.isEmpty ? "Nenhuma foto para os filtros selecionados." :
                    captureLocationEnabled ? "Nenhuma captura com localização disponível." :
                    "Nenhuma captura com localização disponível. Ative Localização nas opções da câmera para as próximas fotos.")
                    .font(.footnote).padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .overlay(alignment: .topLeading) {
            PhotomarkMapSearchButton(haptic: .gallery) { searching = true }.padding(12)
        }
        .overlay(alignment: .topLeading) {
            if let summary = locationSummary(markers: markers) {
                Group {
                    if summary.hasFailure {
                        Button(action: retryLocations) { Text(summary.text) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Tentar carregar as localizações novamente")
                    } else { Text(summary.text).allowsHitTesting(false) }
                }
                .font(.caption2.weight(.medium)).lineLimit(2).padding(8)
                .frame(maxWidth: 265, alignment: .leading)
                .background(.regularMaterial, in: Capsule())
                .padding(.leading, 12).padding(.top, 62)
                .accessibilityIdentifier("gallery.map.location-summary")
            }
        }
        .overlay(alignment: .bottom) {
            if let nearbyRegion {
                nearbyStrip(historyRows(in: nearbyRegion)).padding(.horizontal, 12).padding(.bottom, bottomInset + 8)
            }
        }
        .onAppear {
            appearance = .hybrid
            searchedLocation = false
            centeredOnCurrentLocation = false
            pendingRecenter = false
            reframe(force: true)
            if locatesUser { currentLocation.setEnabled(true) }
        }
        .onChange(of: items.map(\.mapRecordKey)) { _, _ in
            nearbyRegion = nil
            reframe()
        }
        .onChange(of: frameGeneration) { _, _ in
            // A new filter explicitly replaces any previous search or manual framing.
            searchedLocation = false
            centeredOnCurrentLocation = false
            pendingRecenter = false
            reframe(force: true)
        }
        .onChange(of: privatePhotos.map(\.id)) { _, _ in
            coincidentPhotos = nil
            pendingPhoto = nil
        }
        .onChange(of: markers.map { "\($0.id):\($0.coordinate.latitude):\($0.coordinate.longitude)" }) { _, _ in
            reframe()
        }
        .onDisappear { pressTask?.cancel(); currentLocation.setEnabled(false) }
        .sheet(isPresented: $searching) {
            ProfilePlaceSearch { coordinate in
                searchedLocation = true
                position = .camera(MapCamera(centerCoordinate: coordinate, distance: 2000, heading: 0, pitch: 0))
            }
        }
        .sheet(item: $coincidentPhotos, onDismiss: {
            if let item = pendingPhoto { pendingPhoto = nil; openRow(item) }
        }) { group in
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(group.markers) { marker in
                            Button {
                                FotomarcoHaptics.play(.gallery)
                                pendingPhoto = marker.row
                                coincidentPhotos = nil
                            } label: {
                                thumbnail(for: marker.row).aspectRatio(1, contentMode: .fill)
                                    .frame(minWidth: 96, minHeight: 96).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("gallery.map.photo.\(marker.id)")
                            .accessibilityLabel("Abrir foto neste local")
                        }
                    }.padding()
                }
                .navigationTitle("Fotos próximas")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fechar") { coincidentPhotos = nil } } }
            }
        }
        .onChange(of: currentLocation.location?.timestamp) { _, _ in
            if pendingRecenter || clusters.isEmpty { reframe() }
        }
    }

    private func reframe(force: Bool = false) {
        let markers = clusters
        let location = currentLocation.location
        let action = GalleryMapFramingPolicy.action(hasPhotos: !markers.isEmpty,
            hasUserLocation: location != nil, force: force,
            positionedByUser: position.positionedByUser, searched: searchedLocation,
            alreadyCentered: centeredOnCurrentLocation, pendingRecenter: pendingRecenter)
        switch action {
        case .fitPhotos: fit(markers)
        case .centerOnUser:
            if let location { recenter(on: location) }
        case .wait:
            if force && markers.isEmpty && location == nil && locatesUser {
                position = .userLocation(followsHeading: false, fallback: .automatic)
            }
        }
    }

    private func fit(_ markers: [GalleryMapPin]) {
        guard let region = GalleryMapFraming.region(for: markers.map(\.coordinate)) else { return }
        position = .region(region)
    }

    static func photos(in markers: [GalleryMapMarker], center: CLLocationCoordinate2D, radius: CLLocationDistance) -> [GalleryItem] {
        guard radius.isFinite, radius > 0 else { return [] }
        let location = CLLocation(latitude: center.latitude, longitude: center.longitude)
        let matching = markers.filter {
            location.distance(from: CLLocation(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude)) <= radius
        }.map(\.item)
        var chosen: [String: GalleryItem] = [:]
        for item in matching {
            let key = item.mapDisplayKey
            if chosen[key] == nil || (item.id.hasSuffix("/processed") && !(chosen[key]?.id.hasSuffix("/processed") ?? false)) {
                chosen[key] = item
            }
        }
        return chosen.values.sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
        }
    }

    private func nearbyStrip(_ photos: [GalleryCaptureRow]) -> some View {
        HStack(spacing: 8) {
            if photos.isEmpty { Text("Nenhuma foto nesta região").font(.footnote).padding(8) }
            else {
                GalleryFilmstrip(items: photos, selection: $nearbySelection, overlayBackground: true,
                                 date: { $0.date }, onSelect: { openRow($0) },
                                 itemAccessibilityIdentifier: { row in
                                     row.ordinaryItem?.captureIDForUpload.map { "gallery.map.nearby.photo.\($0.uuidString)" }
                                         ?? "gallery.map.nearby.item"
                                 }) { thumbnail(for: $0) }
            }
            Button { nearbyRegion = nil } label: {
                Image(systemName: "xmark").frame(width: 36, height: 44)
            }.accessibilityLabel("Fechar fotos da região")
        }
        .padding(8).modifier(GalleryControlSurface(interactive: false))
    }

    private func recenter(on location: CLLocation) {
        centeredOnCurrentLocation = true
        pendingRecenter = false
        position = .camera(MapCamera(centerCoordinate: location.coordinate, distance: 2000, heading: 0, pitch: 0))
    }

    private func mapMarker(_ cluster: GalleryMapPin) -> some View {
        VStack(spacing: 0) {
            thumbnail(for: cluster.row).frame(width: 72, height: 72).clipped()
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                if cluster.row.ordinaryItem?.isVideo == true {
                    Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.white).shadow(radius: 3)
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 3))
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 16)).foregroundStyle(.white).offset(y: -3)
        }
        .accessibilityLabel(cluster.row.ordinaryItem?.isVideo == true ? "Um vídeo neste local" : "Uma foto neste local")
    }

}

#if DEBUG
/// Synthetic fixture for exercising overlapping points without accessing user photos.
struct GalleryMapOverlapFixture: View {
    static let ids = (1...8).map { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", $0))! }
    private let items: [GalleryItem]
    private let usesToday: Bool
    @StateObject private var store: GalleryMapStore
    @State private var selected = ""

    init(usesToday: Bool = false) {
        self.usesToday = usesToday
        let date = Date()
        let historicalDate = Calendar.current.date(byAdding: .year, value: -2, to: date)!
        // Some points coincide and others are merely close enough to overlap on screen.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("photomark-map-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let photos = Self.ids.enumerated().map { index, id in
            let url = directory.appendingPathComponent(id.uuidString + ".jpg")
            let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { context in
                UIColor(hue: CGFloat(index) / 8, saturation: 0.55, brightness: 0.8, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
            }
            try? image.jpegData(compressionQuality: 0.8)?.write(to: url, options: .atomic)
            let capturedAt = usesToday && index > 0 ? historicalDate : date
            return GalleryItem(source: .capture(.init(url: url, isVideo: false, isProcessed: true, date: capturedAt)),
                               date: capturedAt, profile: nil)
        }
        items = photos
        let records = photos.enumerated().map { index, item in
            GalleryMapRecord(id: item.mapRecordKey, latitude: -17.88 + Double(index / 2) * 0.000005, longitude: -51.71)
        }
        _store = StateObject(wrappedValue: GalleryMapStore(testRecords: records))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            let visible = usesToday ? items.filter { GalleryDateFilter.today().includes($0.date) } : items
            GalleryCaptureMap(items: visible, allItems: items,
                              open: { selected = $0.captureIDForUpload?.uuidString ?? "" },
                              store: store, bottomInset: 72, locatesUser: false)
            Text(selected.isEmpty ? "Mapa de teste" : "Selecionada \(selected)")
                .accessibilityIdentifier("gallery.map.test.selection")
                .padding().background(.black.opacity(0.8))
        }
        .preferredColorScheme(.dark)
    }
}
#endif
