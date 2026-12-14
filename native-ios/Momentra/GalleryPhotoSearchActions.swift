import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct GalleryPhotoSearchActions: View {
    let image: UIImage
    @State private var failed = false

    var body: some View {
        Button(action: openLens) {
            Label("Google Lens", systemImage: "photo.badge.magnifyingglass")
                .frame(maxWidth: .infinity, minHeight: 48)
                .modifier(GalleryControlSurface(rounded: true))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Copia a imagem para colar na pesquisa do Google Imagens")
        .alert("Não foi possível abrir o Google Lens", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        }
    }

    private func openLens() {
        guard let jpeg = searchJPEG(), let url = URL(string: "https://images.google.com") else {
            failed = true
            return
        }
        // Keep the search copy on this device and let iOS expire it.
        UIPasteboard.general.setItems([[UTType.jpeg.identifier: jpeg]], options: [
            .localOnly: true,
            .expirationDate: Date().addingTimeInterval(180)
        ])
        UIApplication.shared.open(url) { opened in
            if !opened { failed = true }
        }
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
