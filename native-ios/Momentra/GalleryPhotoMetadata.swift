import Foundation
#if canImport(ImageIO)
import ImageIO
import UniformTypeIdentifiers
#endif

struct GalleryPhotoMetadata {
    let latitude: Double?
    let longitude: Double?
    let camera, lens, format, summary, date, coordinates, caption, keywords: String?
    let exposure: [String]

    #if canImport(ImageIO)
    init(source: CGImageSource, bytes: Int) {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] ?? [:]
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let format = type?.conforms(to: .jpeg) == true ? "JPEG" : type?.preferredFilenameExtension?.uppercased()
        self.init(properties: properties, bytes: bytes, format: format)
    }
    #endif

    // The ImageIO property dictionaries are optional, including for Photos
    // exports. Preserve zero EV and hide genuinely missing values.
    init(properties: [String: Any], bytes: Int, format: String?) {
        self.format = format
        let tiff = properties["{TIFF}"] as? [String: Any] ?? [:]
        let exif = properties["{Exif}"] as? [String: Any] ?? [:]
        let iptc = properties["{IPTC}"] as? [String: Any] ?? [:]
        let gps = properties["{GPS}"] as? [String: Any] ?? [:]
        func text(_ value: Any?) -> String? {
            guard let string = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !string.isEmpty else { return nil }
            return string
        }
        func number(_ value: Any?) -> Double? {
            guard let value = (value as? NSNumber)?.doubleValue, value.isFinite else { return nil }
            return value
        }
        func decimal(_ value: Double, places: Int = 1) -> String {
            value.formatted(.number.locale(Locale(identifier: "pt_BR")).precision(.fractionLength(0...places)).grouping(.never))
        }
        func join(_ values: [String?], separator: String = " • ") -> String? {
            let present = values.compactMap { $0 }
            return present.isEmpty ? nil : present.joined(separator: separator)
        }
        let make = text(tiff["Make"]), model = text(tiff["Model"])
        camera = make.map { model?.lowercased().hasPrefix($0.lowercased()) == true } == true
            ? model : join([make, model], separator: " ")
        let equivalent = number(exif["FocalLenIn35mmFilm"]).flatMap { $0 > 0 ? "\(decimal($0)) mm (equiv. em 35 mm)" : nil }
        lens = join([text(exif["LensModel"]).map(PhotomarkLocalization.lensDescription), equivalent])
        date = text(exif["DateTimeOriginal"])
        var dimensions: String?
        if let width = properties["PixelWidth"] as? Int, let height = properties["PixelHeight"] as? Int,
           width > 0, height > 0 {
            let rotated = (5...8).contains(properties["Orientation"] as? Int ?? 1)
            let pixels = rotated ? "\(height) × \(width)" : "\(width) × \(height)"
            let mp = Double(width) * Double(height) / 1_000_000
            dimensions = "\(decimal(mp, places: mp < 1 ? 2 : 0)) MP • \(pixels)"
        }
        let size = bytes >= 1_000_000 ? "\(decimal(Double(bytes) / 1_000_000)) MB" :
            (bytes >= 1000 ? "\(decimal(Double(bytes) / 1000)) KB" : "\(bytes) B")
        summary = join([dimensions, bytes > 0 ? size : nil])
        var values: [String] = []
        if let iso = number((exif["ISOSpeedRatings"] as? [Any])?.first ?? exif["PhotographicSensitivity"]), iso > 0 {
            values.append("ISO \(decimal(iso))")
        }
        if let focal = number(exif["FocalLength"]), focal > 0 { values.append("\(decimal(focal, places: 2)) mm") }
        if let ev = number(exif["ExposureBiasValue"]) { values.append("\(ev > 0 ? "+" : "")\(decimal(ev, places: 2)) EV") }
        if let aperture = number(exif["FNumber"]), aperture > 0 { values.append("ƒ/\(decimal(aperture, places: 2))") }
        if let time = number(exif["ExposureTime"]), time > 0 {
            let reciprocal = 1 / time
            values.append(time < 1 && reciprocal.isFinite && abs(reciprocal.rounded() - reciprocal) < 0.05
                ? "1/\(decimal(reciprocal, places: 0)) s" : "\(decimal(time, places: 6)) s")
        }
        exposure = values
        caption = text(iptc["Caption/Abstract"]) ?? text(tiff["ImageDescription"])
        keywords = join((iptc["Keywords"] as? [String] ?? []).map(text), separator: ", ")
        if let lat = number(gps["Latitude"]), let lon = number(gps["Longitude"]),
           let ns = text(gps["LatitudeRef"]), let ew = text(gps["LongitudeRef"]),
           (0...90).contains(lat), (0...180).contains(lon), ["N","S"].contains(ns), ["E","W"].contains(ew) {
            coordinates = "\(decimal(lat, places: 6))° \(ns) · \(decimal(lon, places: 6))° \(ew)"
            latitude = ns == "S" ? -lat : lat
            longitude = ew == "W" ? -lon : lon
        } else {
            coordinates = nil
            latitude = nil
            longitude = nil
        }
    }
}
