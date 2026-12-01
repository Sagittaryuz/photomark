import SwiftUI
import MapKit

struct PhotomarkMapStylePicker: View {
    @Binding var appearance: PhotomarkMapAppearance

    var body: some View {
        Menu {
            Picker("Visualização", selection: $appearance) {
                ForEach(PhotomarkMapAppearance.allCases) { item in Text(item.rawValue).tag(item) }
            }
        } label: {
            Image(systemName: "map.fill").frame(width: 44, height: 44)
        }
        .accessibilityLabel("Tipo de mapa").accessibilityValue(appearance.rawValue)
    }
}

struct PhotomarkMapSearchButton: View {
    var haptic: HapticEvent = .buttons
    let action: () -> Void

    var body: some View {
        Button { FotomarcoHaptics.play(haptic); action() } label: {
            Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                .modifier(GalleryControlSurface(rounded: true))
        }.accessibilityLabel("Pesquisar lugar")
    }
}

/// The camera map is independent of the stamp's saved map appearance.
struct CameraSearchableMap: View {
    let coordinate: CLLocationCoordinate2D?
    @State private var position: MapCameraPosition = .automatic
    @State private var appearance: PhotomarkMapAppearance = .hybrid
    @State private var searching = false

    var body: some View {
        Map(position: $position) {
            if let coordinate {
                Annotation("Localização", coordinate: coordinate, anchor: .center) {
                    MomentraLocationMarker(size: 28)
                }
            }
        }
        .mapStyle(appearance.style)
        .overlay(alignment: .topLeading) {
            PhotomarkMapSearchButton { searching = true }.padding(12)
        }
        .overlay(alignment: .topTrailing) {
            PhotomarkMapStylePicker(appearance: $appearance)
                .modifier(GalleryControlSurface(rounded: true)).padding(12)
        }
        .onAppear {
            if let coordinate {
                position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 350, longitudinalMeters: 350))
            }
        }
        .sheet(isPresented: $searching) {
            ProfilePlaceSearch { coordinate in
                position = .camera(MapCamera(centerCoordinate: coordinate, distance: 2000, heading: 0, pitch: 0))
            }
        }
    }
}
