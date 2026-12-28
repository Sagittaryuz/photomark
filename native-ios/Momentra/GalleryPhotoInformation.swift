import SwiftUI
import MapKit

struct GalleryPhotoInformation<Controls: View>: View {
    let photo: GalleryOpenedPhoto?
    let date: Date?
    let origin: String
    let profile: CaptureProfileTag?
    let allowsExternalSearch: Bool
    let indexedLocation: GalleryMapRecord?
    let failed: Bool
    let retry: () -> Void
    @ViewBuilder let controls: () -> Controls
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if allowsExternalSearch, let photo {
                    GalleryPhotoSearchActions(image: photo.image)
                }
                if let caption = photo?.details.caption { card { Text(caption) } }
                card {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 5) {
                            if let date {
                                Text(PhotomarkLocalization.detailedDate(date)).font(.headline)
                            } else { Text(photo?.details.date ?? "Informações").font(.headline) }
                            if let filename = photo?.filename { Text(filename).font(.subheadline).foregroundStyle(.secondary) }
                            if let availability = photo?.availability {
                                Label(availability.label, systemImage: availability.symbol)
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            if let variant = photo?.variant { Text(variant).font(.caption.bold()).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                                .modifier(GalleryControlSurface(rounded: true))
                        }.accessibilityLabel("Fechar informações").buttonStyle(.plain)
                    }
                    if let info = photo?.details {
                        if info.camera != nil || info.format != nil {
                            Divider()
                            HStack {
                                if let camera = info.camera { Text(camera).font(.headline) }
                                Spacer(minLength: 0)
                                if let format = info.format {
                                    Text(format).font(.caption.bold()).padding(.horizontal, 9).padding(.vertical, 4)
                                        .background(.quaternary, in: Capsule())
                                }
                            }
                        }
                        if info.lens != nil || info.summary != nil { Divider() }
                        if let lens = info.lens { Text(lens).foregroundStyle(.secondary) }
                        if let summary = info.summary { Text(summary).font(.body.weight(.semibold)).monospacedDigit() }
                        if !info.exposure.isEmpty {
                            Divider()
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 7) {
                                    ForEach(info.exposure.indices, id: \.self) { i in
                                        if i > 0 { Divider().frame(height: 18) }
                                        Text(info.exposure[i])
                                    }
                                }.fixedSize(horizontal: true, vertical: false)
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(info.exposure.indices, id: \.self) { Text(info.exposure[$0]) }
                                }
                            }.font(.footnote).monospacedDigit()
                        }
                    }
                }
                if let location = GalleryInformationLocation.resolve(indexed: indexedLocation,
                    latitude: photo?.details.latitude, longitude: photo?.details.longitude) {
                        let center = CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude)
                        let region = MKCoordinateRegion(center: center, latitudinalMeters: 900, longitudinalMeters: 900)
                        card {
                            Map(initialPosition: .region(region), interactionModes: []) {
                                Marker("Local da foto", coordinate: center).tint(.yellow)
                            }
                            .frame(height: 145)
                            .clipShape(.rect(cornerRadius: 12))
                            .accessibilityHidden(true)
                            Label(GalleryInformationLocation.label(location), systemImage: "mappin.and.ellipse").font(.footnote)
                        }
                }
                if let info = photo?.details {
                    if let keywords = info.keywords { card { Label(keywords, systemImage: "tag") } }
                } else if failed {
                    Button("Tentar abrir novamente", action: retry).buttonStyle(.bordered)
                } else { ProgressView("Carregando original") }
                card {
                    Text("Origem").font(.caption).foregroundStyle(.secondary)
                    Text(origin)
                    if let profile, !profile.name.isEmpty {
                        Divider()
                        Label(profile.name, systemImage: profile.organizationID != nil || profile.scope == "organization"
                            ? "building.2.fill" : "person")
                    }
                }
            }.textSelection(.enabled).padding(18).padding(.top, 9)
        }
        .safeAreaInset(edge: .bottom) {
            if #available(iOS 26.0, *) { GlassEffectContainer(spacing: 12) { controls() } }
            else { controls() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.black.opacity(0.96))
        .preferredColorScheme(.dark)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15).background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
    }
}
