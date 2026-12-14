import AppIntents
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct GalleryPhotoSearchActions: View {
    let image: UIImage
    @Environment(\.scenePhase) private var phase
    @State private var siriPhoto: PhotomarkSiriPhoto?
    @State private var export: SearchImageDocument?
    @State private var exporting = false
    @State private var prompt: Prompt?

    private enum Prompt: String, Identifiable {
        case siri, google, openGoogle, failure
        var id: Self { self }

        var title: String {
            switch self {
            case .siri: return "Usar esta foto com a Siri?"
            case .google: return "Preparar foto para o Google Lens?"
            case .openGoogle: return "Cópia salva"
            case .failure: return "Não foi possível preparar a foto"
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }
                VStack(spacing: 8) { actions }
            }
            if siriPhoto != nil {
                Text("Acione a Siri no iPhone e diga “O que há nesta foto?”.")
                    .font(.footnote)
                Button("Encerrar acesso da Siri", action: clearSiri)
                    .font(.footnote)
            }
        }
        .modifier(PhotomarkSiriPhotoActivity(photo: siriPhoto))
        .alert(item: $prompt) { item in
            switch item {
            case .siri:
                return Alert(title: Text(item.title),
                    message: Text("Uma cópia sem metadados ficará disponível para a Siri por até dois minutos enquanto esta tela estiver aberta. A resposta depende do Apple Intelligence."),
                    primaryButton: .default(Text("Disponibilizar"), action: prepareSiri),
                    secondaryButton: .cancel(Text("Cancelar")))
            case .google:
                return Alert(title: Text(item.title),
                    message: Text("Salve uma cópia sem metadados em Arquivos e selecione-a no Google Lens. Só envie ao Google se quiser pesquisar essa imagem."),
                    primaryButton: .default(Text("Salvar cópia"), action: prepareGoogle),
                    secondaryButton: .cancel(Text("Cancelar")))
            case .openGoogle:
                return Alert(title: Text(item.title),
                    message: Text("No Google Imagens, toque no Lens e selecione a cópia salva em Arquivos."),
                    primaryButton: .default(Text("Abrir Google Imagens")) {
                        guard let url = URL(string: "https://images.google.com") else { return }
                        UIApplication.shared.open(url) { opened in
                            if !opened { prompt = .failure }
                        }
                    },
                    secondaryButton: .cancel(Text("Agora não")))
            case .failure:
                return Alert(title: Text(item.title), dismissButton: .default(Text("OK")))
            }
        }
        .fileExporter(isPresented: $exporting, document: export, contentType: .jpeg,
                      defaultFilename: "Photomark-Busca") { result in
            export = nil
            switch result {
            case .success: prompt = .openGoogle
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { prompt = .failure }
            }
        }
        .task(id: siriPhoto?.id) {
            guard let id = siriPhoto?.id else { return }
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            if siriPhoto?.id == id { clearSiri() }
        }
        .onChange(of: ObjectIdentifier(image)) { _, _ in clearSiri() }
        .onChange(of: phase) { _, next in if next == .background { clearSiri() } }
        .onDisappear(perform: clearSiri)
    }

    @ViewBuilder private var actions: some View {
        if #available(iOS 26.0, *) {
            action("Pedir à Siri", symbol: "waveform.circle") { prompt = .siri }
        }
        action("Google Lens", symbol: "photo.badge.magnifyingglass") { prompt = .google }
    }

    private func action(_ title: String, symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: symbol)
                .fixedSize(horizontal: true, vertical: false)
                .frame(maxWidth: .infinity, minHeight: 48)
                .padding(.horizontal, 12)
                .modifier(GalleryControlSurface(rounded: true))
        }
        .buttonStyle(.plain)
    }

    private func prepareSiri() {
        guard let data = searchJPEG() else { prompt = .failure; return }
        clearSiri()
        siriPhoto = PhotomarkSiriPhotoSession.shared.prepare(data)
    }

    private func clearSiri() {
        if let siriPhoto { PhotomarkSiriPhotoSession.shared.revoke(siriPhoto.id) }
        siriPhoto = nil
    }

    private func prepareGoogle() {
        guard let data = searchJPEG() else { prompt = .failure; return }
        export = SearchImageDocument(bytes: data)
        exporting = true
    }

    private func searchJPEG() -> Data? {
        let longest = max(image.size.width, image.size.height)
        guard longest.isFinite, longest > 0 else { return nil }
        let ratio = min(1, 1600 / longest)
        let size = CGSize(width: max(1, (image.size.width * ratio).rounded()),
                          height: max(1, (image.size.height * ratio).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.88) { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

private struct SearchImageDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.jpeg]
    let bytes: Data

    init(bytes: Data) { self.bytes = bytes }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.bytes = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct PhotomarkSiriPhotoActivity: ViewModifier {
    let photo: PhotomarkSiriPhoto?

    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.userActivity("br.com.momentra.camera.search-photo", element: photo) { photo, activity in
                activity.title = "Foto em exibição no Photomark"
                activity.appEntityIdentifier = EntityIdentifier(for: photo)
                activity.isEligibleForSearch = false
                activity.isEligibleForHandoff = false
                activity.isEligibleForPublicIndexing = false
                activity.expirationDate = .now.addingTimeInterval(120)
            }
        } else { content }
    }
}

struct PhotomarkSiriPhoto: AppEntity, Transferable {
    let id: UUID
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Foto em exibição"
    static let defaultQuery = Query()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "Foto em exibição no Photomark") }

    struct Query: EntityQuery {
        @MainActor func entities(for identifiers: [UUID]) async throws -> [PhotomarkSiriPhoto] {
            guard let photo = PhotomarkSiriPhotoSession.shared.current,
                  identifiers.contains(photo.id) else { return [] }
            return [photo]
        }
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .jpeg) { photo in
            try await PhotomarkSiriPhotoSession.shared.bytes(for: photo.id)
        }
    }
}

@MainActor final class PhotomarkSiriPhotoSession {
    static let shared = PhotomarkSiriPhotoSession()
    private var entry: (photo: PhotomarkSiriPhoto, bytes: Data, expires: Date)?
    private var expiryTask: Task<Void, Never>?

    var current: PhotomarkSiriPhoto? {
        guard let entry, entry.expires > .now else { return nil }
        return entry.photo
    }

    func prepare(_ bytes: Data) -> PhotomarkSiriPhoto {
        expiryTask?.cancel()
        let photo = PhotomarkSiriPhoto(id: UUID())
        entry = (photo, bytes, .now.addingTimeInterval(120))
        expiryTask = Task {
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            revoke(photo.id)
        }
        return photo
    }

    func revoke(_ id: UUID) {
        guard entry?.photo.id == id else { return }
        entry = nil
        expiryTask?.cancel()
        expiryTask = nil
    }

    func bytes(for id: UUID) throws -> Data {
        guard current?.id == id, let entry else { throw CocoaError(.fileReadNoPermission) }
        return entry.bytes
    }
}
