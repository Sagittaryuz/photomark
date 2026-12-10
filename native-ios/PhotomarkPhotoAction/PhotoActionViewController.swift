import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import UIKit

final class PhotoActionViewController: UIViewController {
    private var model: PhotoActionModel?

    override func viewDidLoad() {
        super.viewDidLoad()
        guard let context = extensionContext else { return }
        let model = PhotoActionModel(context: context)
        self.model = model
        let host = UIHostingController(rootView: PhotoActionView(model: model))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        host.didMove(toParent: self)
        model.load()
    }
}

@MainActor
private final class PhotoActionModel: ObservableObject {
    @Published var profiles: [SharedPhotoCatalog.Profile] = []
    @Published var selectedKey: String?
    @Published var preview: UIImage?
    @Published var loading = true
    @Published var saving = false
    @Published var prepared = false
    @Published var problem: String?

    private let context: NSExtensionContext
    private var source: URL?
    private var temporaryDirectory: URL?

    init(context: NSExtensionContext) { self.context = context }

    func load() {
        do {
            let root = try SharedPhotoIntake.groupRoot()
            let catalog = try SharedPhotoCatalog.load(root: root)
            guard !catalog.profiles.isEmpty else { throw SharedPhotoIntake.Failure.invalidRequest }
            profiles = catalog.profiles
            selectedKey = catalog.profiles.first(where: { $0.id == catalog.selectedID && $0.organizationOwnerUserID == catalog.selectedOwnerUserID })?.selectionKey ?? catalog.profiles.first?.selectionKey
        } catch {
            loading = false
            problem = "Os perfis não estão disponíveis para esta ação. Abra o Photomark e confira a configuração."
            return
        }
        let providers = context.inputItems.compactMap { $0 as? NSExtensionItem }.flatMap { $0.attachments ?? [] }
            .filter { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }
        guard providers.count == 1, let provider = providers.first else {
            loading = false; problem = "Selecione uma foto para adicionar o carimbo."; return
        }
        provider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] url, error in
            do {
                guard error == nil, let url else { throw SharedPhotoIntake.Failure.invalidFile }
                let attributes = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard attributes.isRegularFile == true, let size = attributes.fileSize,
                      size > 0, Int64(size) <= SharedPhotoIntake.maximumBytes else { throw SharedPhotoIntake.Failure.invalidFile }
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                let copy = directory.appendingPathComponent("photo")
                do { try FileManager.default.copyItem(at: url, to: copy) }
                catch { try? FileManager.default.removeItem(at: directory); throw error }
                let bitmap = CGImageSourceCreateWithURL(copy as CFURL, nil).flatMap {
                    CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 900] as CFDictionary)
                }
                DispatchQueue.main.async {
                    guard let self else { try? FileManager.default.removeItem(at: directory); return }
                    self.temporaryDirectory = directory
                    self.source = copy
                    self.preview = bitmap.map { UIImage(cgImage: $0) }
                    self.loading = false
                    if bitmap == nil { self.problem = "Não foi possível abrir esta foto." }
                }
            } catch {
                DispatchQueue.main.async { self?.loading = false; self?.problem = "Não foi possível receber esta foto." }
            }
        }
    }

    func prepare() {
        guard !saving, let source, let profile = profiles.first(where: { $0.selectionKey == selectedKey }) else { return }
        saving = true
        let id = profile.id, owner = profile.organizationOwnerUserID
        Task {
            do {
                let root = try SharedPhotoIntake.groupRoot()
                _ = try await Task.detached(priority: .userInitiated) {
                    try SharedPhotoIntake.enqueue(source: source, profileID: id, ownerUserID: owner, root: root)
                }.value
                saving = false; prepared = true
            } catch {
                saving = false; problem = "Não foi possível preparar a foto. A original foi preservada."
            }
        }
    }

    func close(completed: Bool) {
        if let directory = temporaryDirectory { try? FileManager.default.removeItem(at: directory) }
        if completed { context.completeRequest(returningItems: nil) }
        else { context.cancelRequest(withError: NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)) }
    }
}

private struct PhotoActionView: View {
    @ObservedObject var model: PhotoActionModel

    var body: some View {
        NavigationStack {
            Form {
                if let image = model.preview {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280).frame(maxWidth: .infinity)
                }
                if model.loading { ProgressView("Preparando foto…") }
                if !model.profiles.isEmpty && !model.prepared {
                    Picker("Perfil do carimbo", selection: $model.selectedKey) {
                        ForEach(model.profiles, id: \.selectionKey) { profile in
                            Label(profile.name, systemImage: profile.organizationOwnerUserID == nil ? "person.fill" : "building.2.fill")
                                .tag(Optional(profile.selectionKey))
                        }
                    }
                    Button("Continuar") { model.prepare() }.disabled(model.loading || model.saving || model.preview == nil)
                }
                if model.saving { ProgressView("Preparando cópia…") }
                if model.prepared {
                    Text("Foto preparada. Abra o Photomark para conferir e aplicar o carimbo.")
                    Button("Concluído") { model.close(completed: true) }
                }
                if let problem = model.problem { Text(problem).foregroundStyle(.secondary) }
            }
            .navigationTitle("Adicionar carimbo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { model.close(completed: model.prepared) }.disabled(model.saving) } }
        }
        .preferredColorScheme(.dark)
    }
}
