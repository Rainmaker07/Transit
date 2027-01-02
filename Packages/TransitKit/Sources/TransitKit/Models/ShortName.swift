import Foundation

public enum ShortName {
    /// The name without the city, which says nothing in a Berlin app: "(Berlin)" after a stop,
    /// and "Berlin-" before a district in an address. "Berlin Hauptbahnhof" is a name and stays.
    public static func withoutCity(_ raw: String) -> String {
        // Called for every stop of every answer; most names need no change.
        guard raw.contains("(") || raw.contains("Berlin") || raw.contains("  ")
                || raw.first == " " || raw.last == " " else { return raw }
        var name = raw
        for suffix in [" (Berlin)", " (Bln)", "(Bln)", "(Berlin)"] {
            name = name.replacingOccurrences(of: suffix, with: "")
        }
        name = name.replacingOccurrences(of: #"(^|, )(\d{5} )?Berlin-"#, with: "$1$2", options: .regularExpression)
        name = name.replacingOccurrences(of: #", Berlin$"#, with: "", options: .regularExpression)
        return name.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// "S+U Zoologischer Garten via Potsdamer Platz" is "S+U Zoologischer Garten" where room is short.
    public static func direction(_ name: String) -> String {
        name.range(of: " via ").map { String(name[..<$0.lowerBound]) } ?? name
    }

    /// "Dussmann das KulturKaufhaus, Friedrichstraße 90, 10117 Berlin-Mitte" is "Dussmann das KulturKaufhaus"
    /// where room is short. Only addresses (with a postcode) are cut: stop names have commas of their own.
    public static func destination(_ full: String) -> String {
        let name = withoutCity(full)
        guard name.range(of: #"\b\d{5}\b"#, options: .regularExpression) != nil,
              let first = name.split(separator: ",").first, first.count < name.count else { return name }
        return first.trimmingCharacters(in: .whitespaces)
    }
}
