import Foundation

public enum ShortName {
    /// "Dussmann das KulturKaufhaus, Friedrichstraße 90, 10117 Berlin-Mitte" is "Dussmann das KulturKaufhaus"
    /// where room is short. Only addresses (with a postcode) are cut: stop names have commas of their own.
    public static func destination(_ name: String) -> String {
        guard name.range(of: #"\b\d{5}\b"#, options: .regularExpression) != nil,
              let first = name.split(separator: ",").first, first.count < name.count else { return name }
        return first.trimmingCharacters(in: .whitespaces)
    }
}
