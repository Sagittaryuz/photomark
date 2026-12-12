import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(WinSDK)
import WinSDK
#else
import Glibc
#endif

struct RecognitionWebURL: Equatable {
    let url: URL
    let domain: String

    init?(_ value: String) {
        // A QR payload is not search input. Never repair, shorten or infer a scheme.
        guard let url = URL(string: value, encodingInvalidCharacters: false),
              url.absoluteString == value, let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              value.dropFirst(scheme.count).hasPrefix("://"),
              let parsedHost = url.host, !parsedHost.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        let host = parsedHost.contains(":") && !parsedHost.hasPrefix("[") ? "[\(parsedHost)]" : parsedHost
        let authority = value.dropFirst(scheme.count + 3).prefix { !"/?#".contains($0) }
        guard !authority.contains("%"), !authority.contains("@"), !authority.hasSuffix(":"),
              !value.contains("\\"), host.utf8.count <= 253 else { return nil }
        let suffix = url.port.map { ":\($0)" } ?? ""
        guard authority.lowercased() == host.lowercased() + suffix,
              (1...65535).contains(url.port ?? 80) else { return nil }

        if host.hasPrefix("[") {
            guard host.hasSuffix("]"), Self.validIPv6(String(host.dropFirst().dropLast())) else { return nil }
        } else {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard labels.allSatisfy({ label in
                (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }) else { return nil }
            if let last = labels.last, last.allSatisfy(\.isNumber) || last.lowercased().hasPrefix("0x") {
                // Reject ambiguous integer, octal, abbreviated and hexadecimal IPv4 spellings.
                guard labels.count == 4, labels.allSatisfy({ label in UInt8(label).map { String($0) == label } == true }) else { return nil }
            }
        }
        self.url = url
        domain = host.lowercased()
    }

    private static func validIPv6(_ address: String) -> Bool {
        var result = in6_addr()
        return address.withCString { inet_pton(Int32(AF_INET6), $0, &result) } == 1
    }

    static func parse(_ value: String) -> URL? { Self(value)?.url }
}

struct LiveQRHit: Equatable {
    let value: String
    let rect: CGRect
    var link: RecognitionWebURL? { RecognitionWebURL(value) }
}

/// Only the current payload can receive an action, even if the next Vision result
/// arrives between touch-down and touch-up. A dismissed code must leave the frame.
struct LiveQRTracker {
    private(set) var current: LiveQRHit?
    private var dismissed: String?
    private var misses = 0
    var suppressesText: Bool { current != nil || dismissed != nil }

    mutating func update(_ hits: [LiveQRHit]) {
        if let dismissed, hits.contains(where: { $0.value == dismissed }) {
            misses = 0
            return
        }
        if let next = hits.first(where: { $0.value == current?.value }) ??
            hits.max(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }) {
            current = next
            dismissed = nil
            misses = 0
        } else {
            misses += 1
            if misses >= 3 { current = nil; dismissed = nil }
        }
    }

    mutating func dismiss(_ value: String) {
        guard current?.value == value else { return }
        dismissed = value
        current = nil
        misses = 0
    }

    func destination(for value: String) -> URL? {
        guard current?.value == value else { return nil }
        return current?.link?.url
    }
}

enum LiveQRGeometry {
    /// Vision uses the lower left of the rotated output buffer. Match the preview's
    /// relative rotation, horizontal reflection and centered aspect-fill crop.
    static func project(_ box: CGRect, buffer: CGSize, preview: CGSize,
                        rotation: CGFloat, mirror: Bool) -> CGRect? {
        guard buffer.width > 0, buffer.height > 0, preview.width > 0, preview.height > 0,
              !box.isEmpty, rotation.isFinite else { return nil }
        let radians = rotation * .pi / 180
        let c = cos(radians), s = sin(radians)
        let w = abs(c) * buffer.width + abs(s) * buffer.height
        let h = abs(s) * buffer.width + abs(c) * buffer.height
        let scale = max(preview.width / w, preview.height / h)
        let x = (box.midX - 0.5) * buffer.width, y = (0.5 - box.midY) * buffer.height
        let cx = preview.width / 2 + (mirror ? -1 : 1) * (x * c - y * s) * scale
        let cy = preview.height / 2 + (x * s + y * c) * scale
        let width = (abs(c) * box.width * buffer.width + abs(s) * box.height * buffer.height) * scale
        let height = (abs(s) * box.width * buffer.width + abs(c) * box.height * buffer.height) * scale
        let rect = CGRect(x: cx - width / 2, y: cy - height / 2, width: width, height: height)
        guard CGRect(origin: .zero, size: preview).contains(CGPoint(x: cx, y: cy)) else { return nil }
        return rect.insetBy(dx: -min(24, width * 0.16), dy: -4)
            .intersection(CGRect(origin: .zero, size: preview).insetBy(dx: 2, dy: 2))
    }

    static func capsuleCenter(preview: CGRect, shutterTop: CGFloat, hasZoom: Bool) -> CGPoint {
        let bottom = min(preview.maxY - 8, shutterTop - (hasZoom ? 70 : 16))
        return CGPoint(x: preview.midX, y: bottom - 22)
    }
}
