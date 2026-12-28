import CryptoKit
import Foundation

enum GalleryOwnerFavoriteKey {
    static func make(owner: String, organization: String, capture: String, file: String,
                     digest: String, bytes: Int, business: Bool) -> String {
        let fields = [owner, organization.lowercased(), capture.lowercased(), file, digest,
                      String(bytes), business ? "business" : "private"]
        let data = Data(fields.map { "\($0.utf8.count):\($0)" }.joined().utf8)
        return "owner/v1/" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
