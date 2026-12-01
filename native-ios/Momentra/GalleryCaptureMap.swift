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
            let id = item.captureIDForUpload?.uuidString ?? item.id
            guard let location = locations[id] else { return nil }
            return Self(id: id, coordinate: .init(latitude: location.latitude, longitude: location.longitude), item: item)
        }
    }
}

private struct GalleryMapCoincidentPhotos: Identifiable {
    let id: String
    let markers: [GalleryMapMarker]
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
    @StateObject private var currentLocation = LocationService()
    @State private var position: MapCameraPosition = .automatic
    @State private var centeredOnCurrentLocation = false
    @State private var pendingRecenter = false
    @State private var mapHeading = 0.0
    @State private var appearance: PhotomarkMapAppearance = .hybrid
    @State private var searching = false
    @State private var searchedLocation = false
    @State private var coincidentPhotos: GalleryMapCoincidentPhotos?
    @State private var pendingPhoto: GalleryItem?
    @State private var nearbyPhotos: [GalleryItem]?
    @State private var nearbyScrollID: GalleryItem.ID?
    @GestureState private var timelineDragging = false
    @State private var pressPoint: CGPoint?
    @State private var pressTask: Task<Void, Never>?
    @State private var pressExpanded = false
    @State private var pressMoved = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var mapScope

    private var photos: [GalleryItem] {
        var seen = Set<String>()
        return items.reversed().filter { item in
            guard !item.isVideo else { return false }
            let key = item.captureIDForUpload?.uuidString ?? item.id
            return seen.insert(key).inserted
        }
    }

    private var clusters: [GalleryMapMarker] {
        GalleryMapMarker.project(photos, records: store.index.records)
    }

    var body: some View {
        let markers = clusters
        return ZStack(alignment: .topTrailing) {
            MapReader { proxy in
            ZStack(alignment: .topLeading) {
            Map(position: $position) {
                ForEach(markers) { cluster in
                    Annotation("Foto", coordinate: cluster.coordinate, anchor: .bottom) {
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
                            if sameLocation.count == 1 { open(cluster.item) }
                            else { coincidentPhotos = .init(id: cluster.id, markers: sameLocation) }
                        } label: {
                            mapMarker(cluster)
                        }.buttonStyle(.plain)
                            .accessibilityIdentifier("gallery.map.marker.\(cluster.id)")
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
                        FotomarcoHaptics.play(.galleryHold)
                        let radius = CLLocation(latitude: center.latitude, longitude: center.longitude)
                            .distance(from: CLLocation(latitude: edge.latitude, longitude: edge.longitude))
                        let candidates = GalleryMapMarker.project(allItems ?? items, records: store.index.records)
                        nearbyPhotos = Self.photos(in: candidates, center: center, radius: radius)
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
                Menu {
                    Picker("Visualização", selection: $appearance) {
                        ForEach(PhotomarkMapAppearance.allCases) { item in Text(item.rawValue).tag(item) }
                    }
                } label: { Image(systemName: "map.fill").frame(width: 44, height: 44) }
                    .accessibilityLabel("Tipo de mapa").accessibilityValue(appearance.rawValue)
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
            if store.loading {
                ProgressView("Localizando fotos…")
                    .font(.caption).padding(10)
                    .background(.regularMaterial, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.top, 68).padding(.leading, 12)
            } else if markers.isEmpty {
                Text(photos.isEmpty ? "Nenhuma foto para os filtros selecionados." : "Nenhuma captura com localização disponível.")
                    .font(.footnote).padding(12)
                    .background(.regularMaterial, in: Capsule())
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
        .overlay(alignment: .topLeading) {
            Button { FotomarcoHaptics.play(.gallery); searching = true } label: {
                Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                    .modifier(GalleryControlSurface(rounded: true))
            }.accessibilityLabel("Pesquisar lugar").padding(12)
        }
        .overlay(alignment: .bottom) {
            if let nearbyPhotos {
                nearbyStrip(nearbyPhotos).padding(.horizontal, 12).padding(.bottom, bottomInset + 8)
            }
        }
        .onAppear {
            appearance = .hybrid
            searchedLocation = false
            centeredOnCurrentLocation = false
            pendingRecenter = false
            fit(markers)
            if locatesUser { currentLocation.setEnabled(true) }
        }
        .onChange(of: items.map(\.id)) { _, _ in
            // A new filter explicitly replaces any previous search or manual framing.
            searchedLocation = false
            centeredOnCurrentLocation = false
            pendingRecenter = false
            if clusters.isEmpty {
                if let location = currentLocation.location { recenter(on: location) }
                else { position = .automatic }
            } else { fit(clusters) }
        }
        .onChange(of: markers.map { "\($0.id):\($0.coordinate.latitude):\($0.coordinate.longitude)" }) { _, _ in
            if !searchedLocation && !position.positionedByUser { fit(clusters) }
        }
        .onDisappear { pressTask?.cancel(); currentLocation.setEnabled(false) }
        .sheet(isPresented: $searching) {
            ProfilePlaceSearch { coordinate in
                searchedLocation = true
                position = .camera(MapCamera(centerCoordinate: coordinate, distance: 2000, heading: 0, pitch: 0))
            }
        }
        .sheet(item: $coincidentPhotos, onDismiss: {
            if let item = pendingPhoto { pendingPhoto = nil; open(item) }
        }) { group in
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(group.markers) { marker in
                            Button {
                                FotomarcoHaptics.play(.gallery)
                                pendingPhoto = marker.item
                                coincidentPhotos = nil
                            } label: {
                                marker.item.mapThumbnail().aspectRatio(1, contentMode: .fill)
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
            guard let location = currentLocation.location else { return }
            guard pendingRecenter || (!searchedLocation && clusters.isEmpty && !store.loading && !centeredOnCurrentLocation && !position.positionedByUser) else { return }
            recenter(on: location)
        }
    }

    private func fit(_ markers: [GalleryMapMarker]) {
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
            let key = item.captureIDForUpload?.uuidString ?? item.id
            if chosen[key] == nil || (item.id.hasSuffix("/processed") && !(chosen[key]?.id.hasSuffix("/processed") ?? false)) {
                chosen[key] = item
            }
        }
        return chosen.values.sorted {
            if $0.date == $1.date { return $0.id < $1.id }
            return ($0.date ?? .distantPast) < ($1.date ?? .distantPast)
        }
    }

    private func nearbyStrip(_ photos: [GalleryItem]) -> some View {
        HStack(spacing: 8) {
            if photos.isEmpty { Text("Nenhuma foto nesta região").font(.footnote).padding(8) }
            else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(Array(photos.enumerated()), id: \.element.id) { index, photo in
                            HStack(spacing: 6) {
                                if index > 0 && !Self.sameDay(photos[index - 1].date, photo.date) {
                                    Rectangle().fill(.white.opacity(0.55)).frame(width: 1, height: 52)
                                        .padding(.horizontal, 5).accessibilityHidden(true)
                                }
                                Button { FotomarcoHaptics.play(.gallery); open(photo) } label: {
                                    photo.mapThumbnail().frame(width: 64, height: 64).clipped()
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }.buttonStyle(.plain).accessibilityLabel("Abrir foto")
                            }.id(photo.id)
                        }
                    }.scrollTargetLayout()
                }
                .scrollPosition(id: $nearbyScrollID, anchor: .center)
                .simultaneousGesture(DragGesture(minimumDistance: 4).updating($timelineDragging) { _, state, _ in state = true })
                .overlay(alignment: .top) {
                    if timelineDragging, let date = photos.first(where: { $0.id == nearbyScrollID })?.date ?? photos.first?.date {
                        VStack(spacing: 0) {
                            Text(date, format: .dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "pt_BR")))
                                .font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5)
                                .modifier(GalleryControlSurface(rounded: true, interactive: false))
                            Image(systemName: "triangle.fill").font(.system(size: 9)).rotationEffect(.degrees(180))
                        }
                        .offset(y: -36).transition(.scale.combined(with: .opacity)).allowsHitTesting(false)
                    }
                }.animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: timelineDragging)
            }
            Button { nearbyPhotos = nil } label: {
                Image(systemName: "xmark").frame(width: 36, height: 44)
            }.accessibilityLabel("Fechar fotos da região")
        }
        .padding(8).modifier(GalleryControlSurface(interactive: false))
    }

    private static func sameDay(_ first: Date?, _ second: Date?) -> Bool {
        guard let first, let second else { return first == nil && second == nil }
        return Calendar.current.isDate(first, inSameDayAs: second)
    }

    private func recenter(on location: CLLocation) {
        centeredOnCurrentLocation = true
        pendingRecenter = false
        position = .camera(MapCamera(centerCoordinate: location.coordinate, distance: 2000, heading: 0, pitch: 0))
    }

    private func mapMarker(_ cluster: GalleryMapMarker) -> some View {
        VStack(spacing: 0) {
            cluster.item.mapThumbnail().frame(width: 72, height: 72).clipped()
            .frame(width: 72, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white, lineWidth: 3))
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 16)).foregroundStyle(.white).offset(y: -3)
        }
        .accessibilityLabel("Uma foto neste local")
    }

}

#if DEBUG
/// Synthetic fixture for exercising overlapping points without accessing user photos.
struct GalleryMapOverlapFixture: View {
    static let ids = (1...8).map { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", $0))! }
    private let items: [GalleryItem]
    @StateObject private var store: GalleryMapStore
    @State private var selected = ""

    init() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        // Some points coincide and others are merely close enough to overlap on screen.
        let records = Self.ids.enumerated().map { index, id in
            GalleryMapRecord(id: id.uuidString, latitude: -17.88 + Double(index / 2) * 0.000005, longitude: -51.71)
        }
        _store = StateObject(wrappedValue: GalleryMapStore(testRecords: records))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("photomark-map-test", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        items = Self.ids.enumerated().map { index, id in
            let url = directory.appendingPathComponent(id.uuidString + ".jpg")
            let image = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80)).image { context in
                UIColor(hue: CGFloat(index) / 8, saturation: 0.55, brightness: 0.8, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
            }
            try? image.jpegData(compressionQuality: 0.8)?.write(to: url, options: .atomic)
            return GalleryItem(source: .capture(.init(url: url, isVideo: false, isProcessed: true, date: date)), date: date, profile: nil)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            GalleryCaptureMap(items: items, open: { selected = $0.captureIDForUpload?.uuidString ?? "" },
                              store: store, bottomInset: 72, locatesUser: false)
            Text(selected.isEmpty ? "Mapa de teste" : "Selecionada \(selected)")
                .accessibilityIdentifier("gallery.map.test.selection")
                .padding().background(.black.opacity(0.8))
        }
        .preferredColorScheme(.dark)
    }
}
#endif
