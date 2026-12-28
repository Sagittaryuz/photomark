import SwiftUI

struct StorageCacheSettings: View {
    @State private var gridBytes: Int?
    @State private var viewerBytes: Int?
    @State private var ownerUsage: GalleryOriginalStore.Usage?
    @State private var clearing = false
    @State private var message: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Miniaturas", value: formatted(gridBytes))
                LabeledContent("Prévias e originais em cache", value: formatted(viewerBytes))
            } header: { Text("Cache descartável") }
            footer: { Text("Fotos, arquivos aguardando envio e cópias marcadas para uso offline não são apagados por esta ação. Imagens em cache podem ser carregadas novamente. O acervo empresarial precisa confirmar o acesso online; cópias offline não substituem um backup.") }
            Section("Acervo empresarial") {
                LabeledContent("Originais neste aparelho", value: formatted(ownerUsage?.bytes))
                if let ownerUsage {
                    LabeledContent("Arquivos guardados", value: "\(ownerUsage.count.formatted()) / \(ownerUsage.countLimit.formatted())")
                }
                Text("O cache de originais guarda até 4 GB ou 2.048 arquivos. Ao atingir o limite, novas fotos podem ser abertas sem permanecer no cache. O acesso continua sendo confirmado online; o cache não substitui um backup.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Button("Limpar cache descartável") {
                    FotomarcoHaptics.play(.buttons)
                    Task { await clear() }
                }.disabled(clearing || gridBytes == nil || viewerBytes == nil)
                if clearing { ProgressView("Limpando cache…") }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Uso do cache")
        .task { await refresh() }
    }

    private func formatted(_ bytes: Int?) -> String {
        guard let bytes else { return "Calculando…" }
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func refresh() async {
        async let grid = GalleryThumbnailCache.shared.disposableDiskBytes()
        async let viewer = GalleryThumbnailCache.viewer.disposableDiskBytes()
        async let originals = GalleryOriginalStore.shared.trim(clear: false)
        async let owner = GalleryOriginalStore.ownerOriginals.usage()
        (gridBytes, viewerBytes, ownerUsage) = await (grid, viewer + originals, owner)
    }

    private func clear() async {
        guard !clearing else { return }
        clearing = true
        message = nil
        async let grid = GalleryThumbnailCache.shared.clearDisposableEntries()
        async let viewer = GalleryThumbnailCache.viewer.clearDisposableEntries()
        async let originals = GalleryOriginalStore.shared.trim(clear: true)
        let remaining = await (grid, viewer + originals)
        gridBytes = remaining.0
        viewerBytes = remaining.1
        message = remaining.0 + remaining.1 == 0 ? "Cache limpo." : "Parte do cache não pôde ser removida. Tente novamente."
        clearing = false
    }
}
