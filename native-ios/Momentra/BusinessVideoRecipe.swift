import CoreLocation
import Foundation
import UIKit

/// A protected, capture-time recipe allows an interrupted export to resume
/// without consulting the currently selected profile or location.
struct BusinessVideoRecipe: Codable {
    let capturedAt: Date
    let layout: StampLayout
    let gpsEnabled: Bool, mapEnabled: Bool, addressEnabled: Bool
    let cachedAddress: String?, title: String, note: String
    let logo: Data?, extraLogos: [Data?]
    let logoCorner: String, compact: Bool, position: String, horizontal: String
    let longDate: Bool, fontStyle: String, mapScale: String, mapCorner: String
    let pressure: Double?, pressureDate: Date?
    let forecast: Forecast?
    let location: Data?, heading: Data?

    init(snapshot: StampSnapshot) throws {
        capturedAt = snapshot.capturedAt; layout = snapshot.layout
        gpsEnabled = snapshot.gpsEnabled; mapEnabled = snapshot.mapEnabled; addressEnabled = snapshot.addressEnabled
        cachedAddress = snapshot.cachedAddress; title = snapshot.title; note = snapshot.note
        func imageData(_ image: UIImage?) throws -> Data? {
            guard let image else { return nil }
            guard let data = image.pngData(), data.count <= 12 * 1024 * 1024 else { throw CocoaError(.fileWriteOutOfSpace) }
            return data
        }
        logo = try imageData(snapshot.logo); extraLogos = try snapshot.extraLogos.map(imageData)
        logoCorner = snapshot.logoCorner; compact = snapshot.compact; position = snapshot.position
        horizontal = snapshot.horizontal; longDate = snapshot.longDate; fontStyle = snapshot.fontStyle
        mapScale = snapshot.mapScale; mapCorner = snapshot.mapCorner
        pressure = snapshot.pressure?.hectopascals; pressureDate = snapshot.pressure?.observedAt
        forecast = snapshot.forecast
        location = try snapshot.location.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
        heading = try snapshot.heading.map { try NSKeyedArchiver.archivedData(withRootObject: $0, requiringSecureCoding: true) }
    }

    func snapshot() throws -> StampSnapshot {
        func image(_ data: Data?) throws -> UIImage? {
            guard let data else { return nil }
            guard data.count <= 12 * 1024 * 1024, let image = UIImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            return image
        }
        let decodedLocation: CLLocation? = try location.flatMap { try NSKeyedUnarchiver.unarchivedObject(ofClass: CLLocation.self, from: $0) }
        let decodedHeading: CLHeading? = try heading.flatMap { try NSKeyedUnarchiver.unarchivedObject(ofClass: CLHeading.self, from: $0) }
        guard location == nil || decodedLocation != nil, heading == nil || decodedHeading != nil,
              extraLogos.count <= 2, (pressure == nil) == (pressureDate == nil) else { throw CocoaError(.fileReadCorruptFile) }
        let sample = pressure.flatMap { value in pressureDate.map { PressureSample(hectopascals: value, observedAt: $0) } }
        return StampSnapshot(capturedAt: capturedAt, gpsEnabled: gpsEnabled, mapEnabled: mapEnabled,
            addressEnabled: addressEnabled, cachedAddress: cachedAddress, title: title, note: note,
            logo: try image(logo), extraLogos: try extraLogos.map(image), logoCorner: logoCorner,
            compact: compact, position: position, horizontal: horizontal, longDate: longDate, fontStyle: fontStyle,
            mapScale: mapScale, mapCorner: mapCorner, pressure: sample, forecast: forecast,
            location: decodedLocation, heading: decodedHeading, layout: layout)
    }

    static func url(root: URL, id: UUID) -> URL {
        root.appendingPathComponent("BusinessVideoRecipes", isDirectory: true).appendingPathComponent(id.uuidString + ".json")
    }

    func save(root: URL, id: UUID) throws {
        let file = Self.url(root: root, id: id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        guard !FileManager.default.fileExists(atPath: file.path) else { throw CocoaError(.fileWriteFileExists) }
        try JSONEncoder().encode(self).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func read(root: URL, id: UUID) throws -> Self {
        let file = url(root: root, id: id)
        let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, (1...52_000_000).contains(size) else { throw CocoaError(.fileReadCorruptFile) }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
    }
}
