import SwiftUI

enum PhotoStyleOrder {
    static let storageKey = "native.camera.photoStyleOrder"
    static let usageKey = "native.camera.photoStyleUsage"

    struct Usage: Codable {
        var count: Int
        var last: Date
    }

    static func resolve(_ saved: String, usage: Data = Data()) -> [MomentraPhotoStyle] {
        var seen = Set<String>()
        let valid = saved.split(separator: "|").compactMap { MomentraPhotoStyle(rawValue: String($0)) }
        let stats = usages(usage)
        let ranked = MomentraPhotoStyle.allCases.enumerated().sorted { a, b in
            let lhs = stats[a.element.rawValue], rhs = stats[b.element.rawValue]
            if (lhs?.count ?? 0) != (rhs?.count ?? 0) { return (lhs?.count ?? 0) > (rhs?.count ?? 0) }
            if (lhs?.last ?? .distantPast) != (rhs?.last ?? .distantPast) {
                return (lhs?.last ?? .distantPast) > (rhs?.last ?? .distantPast)
            }
            return a.offset < b.offset
        }.map(\.element)
        return (valid + ranked).filter { seen.insert($0.rawValue).inserted }
    }

    static func recording(_ style: MomentraPhotoStyle, at date: Date, in data: Data) -> Data {
        guard style != .disabled else { return data }
        var stats = usages(data)
        let prior = stats[style.rawValue]
        let count = min(1_000_000, max(0, prior?.count ?? 0)) + 1
        stats[style.rawValue] = Usage(count: count, last: max(prior?.last ?? .distantPast, date))
        return (try? JSONEncoder().encode(stats)) ?? data
    }

    private static func usages(_ data: Data) -> [String: Usage] {
        (try? JSONDecoder().decode([String: Usage].self, from: data)) ?? [:]
    }

    @MainActor
    static func recordCapture(_ style: MomentraPhotoStyle, at date: Date, defaults: UserDefaults = .standard) {
        let prior = defaults.data(forKey: usageKey) ?? Data()
        let next = recording(style, at: date, in: prior)
        if next != prior { defaults.set(next, forKey: usageKey) }
    }

    static func next(after current: String, in order: [MomentraPhotoStyle]) -> MomentraPhotoStyle? {
        guard let first = order.first else { return nil }
        guard let index = order.firstIndex(where: { $0.rawValue == current }) else { return first }
        return order[(index + 1) % order.count]
    }

    static func scrub(from current: String, distance: CGFloat, in order: [MomentraPhotoStyle]) -> MomentraPhotoStyle? {
        guard !order.isEmpty, distance.isFinite else { return nil }
        let start = order.firstIndex(where: { $0.rawValue == current }) ?? 0
        let maxSteps = CGFloat(order.count - 1)
        let steps = Int(min(maxSteps, max(-maxSteps, (-distance / 58).rounded(.towardZero))))
        return order[min(order.count - 1, max(0, start + steps))]
    }

    static func store(_ order: [MomentraPhotoStyle]) -> String {
        order.map(\.rawValue).joined(separator: "|")
    }
}

struct PhotoStyleOrderOverlay: View {
    @Binding var savedOrder: String
    @AppStorage(PhotoStyleOrder.usageKey) private var styleUsage = Data()
    let onClose: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.40).ignoresSafeArea()
                .onTapGesture(perform: onClose)
                .accessibilityHidden(true)
            VStack(spacing: 9) {
                HStack {
                    Text("Ordem dos estilos").font(.headline)
                    Spacer()
                    Button("Concluir", action: onClose).font(.subheadline.weight(.semibold))
                }.padding(.horizontal, 14)
                Text("Arraste pelas alças. Para sair, toque fora.")
                    .font(.footnote).foregroundStyle(.secondary)
                List {
                    ForEach(PhotoStyleOrder.resolve(savedOrder, usage: styleUsage)) { style in
                        Text(style.rawValue).font(.subheadline)
                            .listRowBackground(Color.clear)
                    }
                    .onMove { source, target in
                        var order = PhotoStyleOrder.resolve(savedOrder, usage: styleUsage)
                        order.move(fromOffsets: source, toOffset: target)
                        savedOrder = PhotoStyleOrder.store(order)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                if !savedOrder.isEmpty {
                    Button("Restaurar ordem") { savedOrder = "" }
                        .font(.footnote).padding(.bottom, 4)
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: 345, maxHeight: 460)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 21))
            .padding(.horizontal, 24)
        }
    }
}

/// Camera tray editor; changes are stored immediately and frozen for each capture.
struct CameraPhotoStylesView: View {
    @Binding var selected: String
    @Binding var tone: Double
    @Binding var color: Double
    @Binding var palette: Double
    @State private var customizing = false
    @State private var reordering = false
    @AppStorage(PhotoStyleOrder.storageKey) private var savedOrder = ""
    @AppStorage(PhotoStyleOrder.usageKey) private var styleUsage = Data()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button {
                    FotomarcoHaptics.play(.buttons)
                    if customizing { withAnimation { customizing = false } } else { dismiss() }
                } label: {
                    Image(systemName: "chevron.left").font(PhotomarkControlMetrics.backSymbolFont).frame(width: PhotomarkControlMetrics.controlHeight, height: PhotomarkControlMetrics.controlHeight)
                        .modifier(GalleryControlSurface(rounded: true, tint: .white))
                }.accessibilityLabel("Voltar").accessibilityIdentifier("camera.styles.back")
                Spacer(minLength: 0)
                if customizing {
                    Text("TOM \(Int(tone))   COR \(Int(color))   PALETA \(Int(palette))")
                        .font(.caption.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    CameraStyleName(name: selected)
                }
                Spacer(minLength: 0)
                Color.clear.frame(width: PhotomarkControlMetrics.controlHeight, height: PhotomarkControlMetrics.controlHeight).accessibilityHidden(true)
            }.padding(.horizontal, 16)
            if customizing {
                GeometryReader { geometry in
                    let side = min(geometry.size.width, geometry.size.height)
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 15)
                            .fill(LinearGradient(colors: [.white.opacity(0.4), .blue.opacity(0.35), .black.opacity(0.8)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        Circle().fill(.white).frame(width: 16, height: 16)
                            .position(x: side * CGFloat((color + 100) / 200), y: side * CGFloat((100 - tone) / 200))
                    }
                    .frame(width: side, height: side)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        guard side > 0 else { return }
                        color = max(-100, min(100, Double(value.location.x / side) * 200 - 100)).rounded()
                        tone = max(-100, min(100, 100 - Double(value.location.y / side) * 200)).rounded()
                    })
                    .accessibilityLabel("Ajustar tom e cor")
                }.frame(width: 94, height: 94)
                HStack {
                    Image(systemName: "minus")
                    Slider(value: $palette, in: 0...200, step: 1).tint(.yellow)
                        .accessibilityLabel("Paleta")
                    Image(systemName: "plus")
                }.padding(.horizontal, 32)
                Button("Redefinir") { tone = 0; color = 0; palette = 100 }
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                CameraStyleStrip(selected: $selected, order: PhotoStyleOrder.resolve(savedOrder, usage: styleUsage)) {
                    FotomarcoHaptics.play(.galleryHold)
                    reordering = true
                }
                if selected != MomentraPhotoStyle.disabled.rawValue {
                    Button("Personalizar") { withAnimation { customizing = true } }
                        .accessibilityIdentifier("camera.styles.customize")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 18).padding(.vertical, 6)
                        .background(.black.opacity(0.5), in: Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
        .background(Color.clear)
        .sheet(isPresented: $reordering) {
            PhotoStyleOrderOverlay(savedOrder: $savedOrder) { reordering = false }
                .presentationDetents([.large])
                .presentationBackground(.clear)
                .preferredColorScheme(.dark)
        }
    }
}

struct CameraStyleName: View {
    let name: String

    var body: some View {
        Text(name.uppercased())
            .font(.subheadline.weight(.semibold))
            .tracking(1)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }
}

struct CameraStyleStrip: View {
    @Binding var selected: String
    let order: [MomentraPhotoStyle]
    var onScrollActivity: (Bool) -> Void = { _ in }
    let onReorder: () -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(order) { style in
                        Button {
                            FotomarcoHaptics.play(.buttons)
                            selected = style.rawValue
                        } label: {
                            VStack(spacing: 5) {
                                StylePreview(style: style, showsName: false)
                                    .frame(width: 65, height: 65)
                                    .clipShape(RoundedRectangle(cornerRadius: 11))
                                    .overlay(RoundedRectangle(cornerRadius: 11)
                                        .strokeBorder(selected == style.rawValue ? .yellow : .clear, lineWidth: 2))
                                Text(style.rawValue).font(.caption2).foregroundStyle(.white).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        .id(style.rawValue)
                        .accessibilityIdentifier("camera.style.\(style.rawValue)")
                        .accessibilityAddTraits(selected == style.rawValue ? .isSelected : [])
                    }
                    Button(action: onReorder) {
                        VStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 24, weight: .semibold))
                                .frame(width: 65, height: 65)
                                .modifier(GalleryControlSurface(rounded: false, tint: .white))
                            Text("Ordenar").font(.caption2)
                        }
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("camera.styles.reorder")
                }
                .padding(.horizontal, 16)
            }
            .modifier(CameraStyleScrollActivity(onActivity: onScrollActivity))
            .onAppear { scroll.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, value in scroll.scrollTo(value, anchor: .center) }
        }
    }
}

private struct CameraStyleScrollActivity: ViewModifier {
    let onActivity: (Bool) -> Void
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        if #available(iOS 18, *) {
            content.onScrollPhaseChange { _, phase in onActivity(phase != .idle) }
        } else {
            content
                .simultaneousGesture(DragGesture(minimumDistance: 5)
                    .updating($dragging) { _, active, _ in active = true })
                .onChange(of: dragging) { _, active in onActivity(active) }
        }
    }
}

struct PhotoStylesView: View {
    @Binding var selected: String
    @State private var candidate: MomentraPhotoStyle = .natural
    @AppStorage(PhotoStyleOrder.storageKey) private var savedOrder = ""
    @AppStorage(PhotoStyleOrder.usageKey) private var styleUsage = Data()
    @State private var reordering = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 20) {
            Text("Deslize para escolher um estilo. Toque e segure para reordenar.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal)
            TabView(selection: $candidate) {
                ForEach(PhotoStyleOrder.resolve(savedOrder, usage: styleUsage)) { style in
                    StylePreview(style: style)
                        .onLongPressGesture(minimumDuration: 0.4) { startReordering() }
                        .accessibilityAction(named: Text("Reordenar estilos")) { startReordering() }
                        .tag(style).padding(.horizontal, 16)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .frame(maxHeight: 450)
            Text(candidate.detail).multilineTextAlignment(.center).frame(minHeight: 44).padding(.horizontal)
            Button {
                FotomarcoHaptics.play(.editor)
                selected = candidate.rawValue
                dismiss()
            } label: {
                Text("Usar \(candidate.rawValue)")
                    .padding(.horizontal, 20).frame(minHeight: 44)
                    .contentShape(Capsule())
                    .modifier(GalleryControlSurface(rounded: true))
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            Text("O estilo é aplicado à foto processada. Para guardar também a versão sem estilo e sem carimbo, ative “Manter também o original sem carimbo” nos ajustes de armazenamento.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
        }
        .padding(.vertical)
        .overlay {
            if reordering {
                PhotoStyleOrderOverlay(savedOrder: $savedOrder) { reordering = false }
            }
        }
        .navigationTitle("Estilos fotográficos")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { candidate = MomentraPhotoStyle(rawValue: selected) ?? .natural }
    }

    private func startReordering() {
        guard !reordering else { return }
        FotomarcoHaptics.play(.galleryHold)
        reordering = true
    }
}

@MainActor
private enum StylePreviewCache {
    static let images = NSCache<NSString, UIImage>()
}

private struct StylePreview: View {
    let style: MomentraPhotoStyle
    var showsName = true
    @State private var image: UIImage?
    var body: some View {
        ZStack(alignment: .bottom) {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Color.gray.opacity(0.3) }
            if showsName {
                Text(style.rawValue.uppercased()).font(.caption.bold())
                .padding(.horizontal, 12).padding(.vertical, 6)
                .modifier(GalleryControlSurface(rounded: true, tint: .white, interactive: false))
                .environment(\.colorScheme, .dark)
                .padding(.bottom, 45)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .task(id: style) {
            let key = style.rawValue as NSString
            if let cached = StylePreviewCache.images.object(forKey: key) { image = cached; return }
            guard let source = UIImage(named: "StyleSample") else { return }
            let rendered = await Task.detached(priority: .userInitiated) { style.apply(to: source) }.value
            guard !Task.isCancelled else { return }
            StylePreviewCache.images.setObject(rendered, forKey: key)
            image = rendered
        }
    }
}
