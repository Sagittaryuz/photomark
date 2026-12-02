import Combine
import SwiftUI

enum GalleryUploadFilter: String, CaseIterable, Identifiable {
    case all = "Todos os envios"
    case pending = "Envio pendente"
    case cloud = "Disponível na nuvem"
    var id: Self { self }

    func includes(_ item: GalleryItem, pendingIDs: Set<UUID>) -> Bool {
        let pending = item.captureIDForUpload.map { pendingIDs.contains($0) } ?? false
        switch self {
        case .all: return true
        case .pending: return pending
        case .cloud: return !pending && item.storageBadges.contains { $0.origin != .local }
        }
    }
}

/// Progress changes at every percentage point. Publish only changes in the
/// pending IDs, so opening a gallery does not rebuild its projection per byte.
struct GalleryPendingObserver: ViewModifier {
    let update: (Set<UUID>) -> Void

    func body(content: Content) -> some View {
        content.onReceive(Publishers.CombineLatest(CloudUploadProgress.shared.$values,
                                                   CloudUploadProgress.shared.$destinations)
            .map { pair -> Set<UUID> in
                let (values, destinations) = pair
                let aggregate = Set(values.compactMap { $0.value < 1 ? $0.key : nil })
                let perDestination = Set(destinations.compactMap { id, states in
                    states.values.contains(where: { $0.fraction < 1 }) ? id : nil
                })
                return aggregate.union(perDestination)
            }
            .removeDuplicates(), perform: update)
    }
}
