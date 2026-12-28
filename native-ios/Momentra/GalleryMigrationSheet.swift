import SwiftUI

struct GalleryMigrationSource {
    let item: GalleryItem
    let cloud: GalleryCloudItem
}

struct GalleryMigrationRoute: Identifiable {
    let sources: [GalleryMigrationSource]
    let from: String
    let target: CloudDeliveryPlan.Destination
    let to: String
    var id: String { (sources.first?.cloud.destination.accountHash ?? "") + "/" + target.accountHash }
}

struct GalleryMigrationPlan: Identifiable {
    let id = UUID()
    let routes: [GalleryMigrationRoute]
    let count: Int
}

struct GalleryBulkTrashPlan {
    let items: [GalleryMigrationSource]
    let account: CloudDeliveryPlan.Destination
    let label: String
    let filter: String
    let dateFilter: GalleryDateFilter?
}

struct GalleryMigrationSheet: View {
    let plan: GalleryMigrationPlan
    let confirm: (GalleryMigrationRoute) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selectedRoute: String?
    @State private var submitting = false

    private var route: GalleryMigrationRoute? {
        plan.routes.first { $0.id == selectedRoute } ?? (plan.routes.count == 1 ? plan.routes.first : nil)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(plan.count) foto(s) selecionadas").font(.headline)
                    Text("Escolha de qual conta copiar e para onde. A cópia mantém o arquivo integral, sem recomprimir.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(plan.routes) { candidate in
                        Button {
                            FotomarcoHaptics.play(.gallery)
                            selectedRoute = candidate.id
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Label(candidate.from, systemImage: "arrow.up.right")
                                    Label(candidate.to, systemImage: "arrow.down.right").foregroundStyle(.yellow)
                                }
                                .font(.subheadline.weight(.medium))
                                Spacer()
                                Image(systemName: route?.id == candidate.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(route?.id == candidate.id ? Color.yellow : Color.secondary)
                            }
                            .padding(12).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .modifier(GalleryControlSurface(rounded: true))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(route?.id == candidate.id ? .isSelected : [])
                    }
                    Text("Fotos que já estiverem no destino serão puladas. Os originais permanecem na conta de origem.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .background(.black)
            .navigationTitle("Migrar fotos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() }.disabled(submitting) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copiar") {
                        guard let route, !submitting else { return }
                        FotomarcoHaptics.play(.gallery)
                        submitting = true
                        confirm(route)
                    }
                    .tint(.yellow).disabled(route == nil || submitting)
                    .accessibilityIdentifier("gallery.migration.confirm")
                }
            }
        }
    }
}

struct GalleryMigrationProgress: View {
    let progress: GalleryShareProgress
    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(spacing: 12) {
                Label("Migrando fotos", systemImage: "arrow.left.arrow.right").font(.headline)
                ProgressView(value: progress.fraction).tint(.yellow)
                Text("\(progress.completed) de \(progress.total) processadas").font(.caption).foregroundStyle(.secondary)
            }
            .padding(22).frame(maxWidth: 310)
            .modifier(GalleryControlSurface(rounded: true, interactive: false))
            .padding(20)
        }
        .accessibilityElement(children: .combine)
    }
}
