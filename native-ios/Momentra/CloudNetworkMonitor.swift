import Combine
import Foundation
import Network

enum CloudNetworkState: Equatable { case unknown, available, unavailable }

struct CloudNetworkTransition {
    private(set) var state: CloudNetworkState = .unknown
    mutating func update(_ next: CloudNetworkState) -> Bool {
        let restored = state == .unavailable && next == .available
        state = next
        return restored
    }
}

extension Notification.Name {
    static let cloudNetworkRestored = Notification.Name("PhotomarkCloudNetworkRestored")
}

@MainActor
final class CloudNetworkMonitor: ObservableObject {
    @Published private(set) var state: CloudNetworkState = .unknown
    private var monitor: NWPathMonitor?
    private var transition = CloudNetworkTransition()
    private var generation = UUID()
    private let queue = DispatchQueue(label: "br.com.momentra.cloud-network", qos: .utility)

    func start() {
        guard monitor == nil else { return }
        let next = NWPathMonitor(), token = UUID()
        generation = token
        next.pathUpdateHandler = { [weak self] path in
            let state: CloudNetworkState = path.status == .satisfied ? .available : .unavailable
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                let restored = self.transition.update(state)
                if self.state != state { self.state = state }
                if restored { NotificationCenter.default.post(name: .cloudNetworkRestored, object: nil) }
            }
        }
        monitor = next
        next.start(queue: queue)
    }

    func stop() {
        generation = UUID()
        monitor?.cancel()
        monitor = nil
        transition = CloudNetworkTransition()
        state = .unknown
    }
}
