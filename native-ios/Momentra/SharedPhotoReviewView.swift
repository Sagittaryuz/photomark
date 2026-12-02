import ImageIO
import SwiftUI

struct SharedPhotoReviewView: View {
    let request: SharedPhotoIntake.Request
    let profile: StampProfile?
    let save: (SharedPhotoIntake.Request, Date) async throws -> Void
    let didSave: () -> Void
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var identity = BusinessIdentity.shared
    @State private var image: UIImage?
    @State private var date = Date()
    @State private var hasDate = false
    @State private var choosingDate = false
    @State private var dateIsLocked = false
    @State private var loading = true
    @State private var saving = false
    @State private var error: String?
    private var authorized: Bool {
        request.ownerUserID == nil || (identity.emailVerified && identity.userID == request.ownerUserID)
    }

    var body: some View {
        NavigationStack {
            Form {
                if authorized, let image { Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260).frame(maxWidth: .infinity) }
                if loading { ProgressView("Abrindo foto…") }
                Section("Carimbo") {
                    if authorized, let profile { LabeledContent("Perfil", value: profile.name.isEmpty ? "Sem nome" : profile.name) }
                    else { Text("O perfil escolhido não está disponível. Entre na conta correta ou atualize os perfis da organização.").foregroundStyle(.secondary) }
                    if hasDate {
                        DatePicker("Data e hora da foto", selection: $date, displayedComponents: [.date, .hourAndMinute])
                            .disabled(dateIsLocked)
                        Text("Confira a data e a hora antes de aplicar o carimbo.").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("A data original não está disponível nesta imagem.").font(.footnote).foregroundStyle(.secondary)
                        if choosingDate {
                            DatePicker("Data e hora da foto", selection: $date, displayedComponents: [.date, .hourAndMinute])
                            Button("Confirmar data e hora") { hasDate = true }
                        } else { Button("Escolher data e hora") { choosingDate = true } }
                    }
                }
                Section {
                    Button("Aplicar carimbo e salvar") { submit() }
                        .disabled(saving || loading || image == nil || profile == nil || !hasDate || !authorized)
                    if saving { ProgressView("Preparando foto…") }
                    if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
                } footer: { Text("O Photomark cria uma cópia. A foto original no Fotos não é alterada.") }
            }
            .navigationTitle("Foto compartilhada")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Depois") { dismiss() }.disabled(saving) } }
            .interactiveDismissDisabled(saving)
            .task { await load() }
            .onChange(of: identity.userID) { _, _ in if !authorized { image = nil; hasDate = false } }
        }
        .preferredColorScheme(.dark)
    }

    private func load() async {
        guard authorized else { loading = false; return }
        do {
            let root = try SharedPhotoIntake.groupRoot()
            let (_, file) = try await Task.detached(priority: .utility) { try SharedPhotoIntake.read(request.id, root: root) }.value
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1000] as CFDictionary) else {
                throw SharedPhotoIntake.Failure.invalidFile
            }
            guard authorized else { loading = false; return }
            image = UIImage(cgImage: thumbnail)
            if let frozen = request.captureDate { date = frozen; hasDate = true; dateIsLocked = true }
            else if let original = Self.captureDate(source) { date = original; hasDate = true }
        } catch { self.error = "Não foi possível abrir a foto compartilhada. A original foi preservada." }
        loading = false
    }

    private func submit() {
        guard !saving, hasDate else { return }
        saving = true; error = nil
        Task {
            do { try await save(request, date); saving = false; didSave(); dismiss() }
            catch {
                if let root = try? SharedPhotoIntake.groupRoot(),
                   let reopened = try? await Task.detached(priority: .utility, operation: { try SharedPhotoIntake.read(request.id, root: root).0 }).value,
                   let frozen = reopened.captureDate {
                    date = frozen; hasDate = true; dateIsLocked = true
                }
                saving = false
                self.error = "Não foi possível preparar a cópia. Confira o perfil, a conta e o espaço disponível e tente novamente."
            }
        }
    }

    /// EXIF dates without an offset are interpreted in the device's current
    /// time zone and shown for confirmation rather than silently invented.
    static func captureDate(_ source: CGImageSource) -> Date? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
              let raw = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.isLenient = false
        if let offset = exif["OffsetTimeOriginal"] as? String,
           offset.range(of: #"^[+-]\d{2}:\d{2}$"#, options: .regularExpression) != nil {
            formatter.dateFormat = "yyyy:MM:dd HH:mm:ssXXXXX"
            return formatter.date(from: raw + offset)
        }
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        return formatter.date(from: raw)
    }
}
