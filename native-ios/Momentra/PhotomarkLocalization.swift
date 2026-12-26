import Foundation

/// The app's interface is in Brazilian Portuguese, independently of the
/// device's preferred language. Dates still use the device's local time zone.
enum PhotomarkLocalization {
    static let locale = Locale(identifier: "pt_BR")

    static func detailedDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        format(date, dateStyle: .complete, timeZone: timeZone)
    }

    static func abbreviatedDate(_ date: Date, timeZone: TimeZone = .current) -> String {
        format(date, dateStyle: .abbreviated, timeZone: timeZone)
    }

    private static func format(_ date: Date, dateStyle: Date.FormatStyle.DateStyle,
                               timeZone: TimeZone) -> String {
        var style = Date.FormatStyle(date: dateStyle, time: .shortened)
        style.locale = locale
        style.timeZone = timeZone
        return date.formatted(style)
    }

    /// Lens descriptions are supplied by the camera, not by the app. Translate
    /// only known camera terms and numeric units; keep unknown model names intact.
    static func lensDescription(_ value: String) -> String {
        let replacements: [(String, String)] = [
            (#"(?i)\bfront\s+camera\b"#, "câmera frontal"),
            (#"(?i)\b(?:rear|back)\s+camera\b"#, "câmera traseira"),
            (#"(?i)\bultra[ -]?wide\s+camera\b"#, "câmera ultra-angular"),
            (#"(?i)\bwide\s+camera\b"#, "câmera grande-angular"),
            (#"(?i)\btelephoto\s+camera\b"#, "câmera teleobjetiva"),
            (#"\b(\d+)\.(\d+)(?=\s*mm\b)"#, "$1,$2"),
            (#"([fƒ]/\d+)\.(\d+)"#, "$1,$2"),
            (#"(?<=\d)\s*mm\b"#, " mm")
        ]
        return replacements.reduce(value) { text, replacement in
            text.replacingOccurrences(of: replacement.0, with: replacement.1, options: .regularExpression)
        }
    }
}
