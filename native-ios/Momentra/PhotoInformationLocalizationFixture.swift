#if DEBUG
import SwiftUI
import UIKit

/// A synthetic screen for UI validation; it never accesses the photo library.
struct PhotoInformationLocalizationFixture: View {
    @State private var showing = true
    private let date = Date(timeIntervalSince1970: 1_798_112_400)
    private let photo = GalleryOpenedPhoto(
        image: UIImage(systemName: "photo")!,
        details: GalleryPhotoMetadata(properties: [
            "PixelWidth": 4032, "PixelHeight": 3024,
            "{TIFF}": ["Make": "Exemplo", "Model": "Modelo sintético"],
            "{Exif}": ["LensModel": "Synthetic front camera 2.715mm f/1.9", "FocalLenIn35mmFilm": 35]
        ], bytes: 2_700_000, format: "JPEG"),
        filename: "exemplo.jpg", variant: "Processada", availability: .device
    )

    var body: some View {
        Button("Abrir informações") { showing = true }
            .sheet(isPresented: $showing) {
                GalleryPhotoInformation(photo: photo, date: date, origin: "Capturas do Photomark", profile: nil,
                    allowsExternalSearch: false, failed: false, retry: {}) { EmptyView() }
            }
            .environment(\.locale, PhotomarkLocalization.locale)
    }
}
#endif
