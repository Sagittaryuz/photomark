import SwiftUI

struct GalleryDetailHeader<Actions: View>: View {
    let date: Date?
    let position: Int
    let count: Int
    let close: () -> Void
    var overview: (() -> Void)? = nil
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            Button(action: { FotomarcoHaptics.play(.gallery); close() }) {
                Image(systemName: "chevron.left").font(PhotomarkControlMetrics.backSymbolFont)
                    .frame(width: PhotomarkControlMetrics.controlHeight, height: PhotomarkControlMetrics.controlHeight)
                    .modifier(GalleryControlSurface(rounded: true, tint: .yellow))
            }
            .accessibilityLabel("Voltar à galeria")
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                if let date {
                    Text(dayLabel(date)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(date, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Visualização").font(.subheadline.weight(.semibold))
                }
            }
            .padding(.horizontal, 20).frame(minHeight: 44)
            .modifier(GalleryControlSurface(rounded: true))
            .accessibilityElement(children: .combine)
            .accessibilityHint("\(position) de \(count)")
            Spacer(minLength: 0)
            if let overview {
                Button(action: { FotomarcoHaptics.play(.gallery); overview() }) {
                    Image(systemName: "square.grid.3x3").frame(width: 44, height: 44)
                        .modifier(GalleryControlSurface(rounded: true))
                }
                .accessibilityLabel("Mostrar grade")
            }
            actions()
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(.black)
        .foregroundStyle(.white)
    }

    private func dayLabel(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Hoje" }
        if Calendar.current.isDateInYesterday(date) { return "Ontem" }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(GalleryDateSelection.brazilianLocale))
    }
}

/// The pager owns horizontal drags. Keep vertical feedback local so it never rebuilds
/// the photo list, touches the filmstrip, or triggers an action while zoomed in.
struct GalleryViewerPull: ViewModifier {
    let enabled: Bool
    let isPhoto: Bool
    let information: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState(resetTransaction: Transaction(animation: .interactiveSpring(response: 0.3, dampingFraction: 1)))
    private var pull: CGFloat = 0

    func body(content: Content) -> some View {
        let movement = enabled ? pull : 0
        content
            .contentShape(Rectangle())
            .offset(y: reduceMotion ? 0 : movement)
            .overlay(alignment: .bottom) {
                if movement < 0 {
                    Label("Informações", systemImage: "info.circle")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).frame(minHeight: 44)
                        .modifier(GalleryControlSurface(rounded: true, interactive: false))
                        .opacity(min(1, Double(-movement) / 70))
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .clipped()
            .simultaneousGesture(
                DragGesture(minimumDistance: 12, coordinateSpace: .global)
                    .updating($pull) { gesture, state, _ in
                        guard enabled else { state = 0; return }
                        let up = isPhoto ? GalleryPull.distance(gesture.translation, toward: .up) : 0
                        state = up > 0 ? -up : GalleryPull.distance(gesture.translation, toward: .down)
                    }
                    .onEnded { gesture in
                        guard enabled else { return }
                        if isPhoto && GalleryInformationSwipe.shouldOpen(gesture.translation, zoomed: false,
                                                                        predicted: gesture.predictedEndTranslation) {
                            information()
                        } else if GalleryPull.commits(gesture.translation, predicted: gesture.predictedEndTranslation,
                                                      toward: .down, threshold: 55) {
                            close()
                        }
                    }
            )
    }
}

struct GalleryCameraSwipe: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        content.contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 16, coordinateSpace: .global).onEnded { gesture in
                if GalleryPull.commits(gesture.translation, predicted: gesture.predictedEndTranslation,
                                       toward: .down, threshold: 55) { action() }
            })
    }
}

struct GalleryTrashButton: View {
    let label: String
    let message: String
    let confirm: () -> Void
    @State private var showingConfirmation = false

    var body: some View {
        Button { FotomarcoHaptics.play(.gallery); showingConfirmation = true } label: {
            Image(systemName: "trash").frame(width: 44, height: 44)
                .modifier(GalleryControlSurface(rounded: true))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .popover(isPresented: $showingConfirmation, attachmentAnchor: .rect(.bounds), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 14) {
                Label("Mover para a lixeira?", systemImage: "trash")
                    .font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(role: .destructive) {
                    FotomarcoHaptics.play(.gallery)
                    showingConfirmation = false
                    confirm()
                } label: {
                    Text("Mover para a lixeira").fontWeight(.semibold)
                        .frame(maxWidth: .infinity, minHeight: 40)
                }
                .buttonStyle(.bordered)
            }
            .padding(18).frame(idealWidth: 275, maxWidth: 290)
            .presentationCompactAdaptation(.popover)
        }
    }
}

struct GalleryDetailGrid<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    let choose: (Item) -> Void
    @ViewBuilder let tile: (Item) -> Tile
    @Environment(\.dismiss) private var dismiss
    @State private var columns = 3

    var body: some View {
        NavigationStack {
            GalleryGrid(groups: [GalleryGroup(date: nil, profile: nil, items: items)],
                        selecting: .constant(false), selected: .constant([]), columns: $columns,
                        showsSectionHeaders: false, tile: tile, open: { item in
                choose(item)
                dismiss()
            })
            .navigationTitle("Nesta galeria")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Concluído") { FotomarcoHaptics.play(.gallery); dismiss() } }
        }
    }
}

struct GalleryFilmstrip<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    @Binding var selection: Item.ID
    var overlayBackground = false
    var date: (Item) -> Date? = { _ in nil }
    var onSelect: ((Item) -> Void)? = nil
    var itemAccessibilityIdentifier: ((Item) -> String)? = nil
    @ViewBuilder let tile: (Item) -> Tile

    var body: some View {
        // Scrolling invalidates only the child. A new list always has a matching index,
        // including replacements with the same count but different owners or dates.
        FilmstripScroll(items: items, timeline: GalleryFilmstripTimeline(items, date: date),
                        selection: $selection, onSelect: onSelect, identifier: itemAccessibilityIdentifier, tile: tile)
            .frame(height: 54)
            .background(overlayBackground ? Color.clear : Color.black)
    }
}

private struct FilmstripScroll<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    let timeline: GalleryFilmstripTimeline<Item.ID>
    @Binding var selection: Item.ID
    let onSelect: ((Item) -> Void)?
    let identifier: ((Item) -> String)?
    let tile: (Item) -> Tile
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragging = false
    @State private var scrollID: Item.ID?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 1) {
                    ForEach(timeline.entries) { entry in
                        let item = items[entry.itemIndex]
                        HStack(spacing: 3) {
                            if timeline.startsDay(entry) {
                                Rectangle().fill(.white.opacity(0.55)).frame(width: 1, height: 40)
                                    .padding(.horizontal, 4).accessibilityHidden(true)
                            }
                            Button { FotomarcoHaptics.play(.gallery); selection = entry.id; onSelect?(item) } label: {
                                tile(item)
                                    .frame(width: 40, height: 44).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 5))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 5).strokeBorder(
                                            selection == entry.id ? .yellow : .clear, lineWidth: 2)
                                    }
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier(identifier?(item) ?? "gallery.filmstrip.item.\(entry.position)")
                            .accessibilityLabel("Abrir item \(entry.position + 1) de \(timeline.entries.count)")
                            .accessibilityAddTraits(selection == entry.id ? .isSelected : [])
                        }
                        .id(entry.id)
                    }
                }
                .padding(.horizontal, 12)
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollPosition(id: $scrollID, anchor: .center)
            .simultaneousGesture(DragGesture(minimumDistance: 4).updating($dragging) { _, state, _ in state = true })
            .overlay(alignment: .top) {
                if dragging, let value = timeline.entry(for: scrollID)?.date {
                    VStack(spacing: 0) {
                        Text(value, format: .dateTime.day().month(.abbreviated).year().locale(GalleryDateSelection.brazilianLocale))
                            .font(.caption.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 5)
                            .modifier(GalleryControlSurface(rounded: true, interactive: false))
                        Image(systemName: "triangle.fill").font(.system(size: 9)).rotationEffect(.degrees(180))
                    }
                    .offset(y: -36).transition(reduceMotion ? .opacity : .scale.combined(with: .opacity)).allowsHitTesting(false)
                }
            }.animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: dragging)
            .onChange(of: timeline.entries, initial: true) { _, _ in
                reader.scrollTo(selection, anchor: .center)
            }
            .onChange(of: selection) { _, id in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { reader.scrollTo(id, anchor: .center) }
            }
        }
    }
}
