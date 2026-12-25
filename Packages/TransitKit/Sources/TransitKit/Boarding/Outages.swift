import Foundation

/// Lifts and escalators reported out of order, from the timetable's remarks.
public enum AccessOutage {
    private static let liftWords = ["aufzug", "fahrstuhl", "lift", "elevator"]
    private static let escalatorWords = ["fahrtreppe", "rolltreppe", "escalator"]
    private static let brokenWords = ["außer betrieb", "ausser betrieb", "defekt", "gestört", "störung", "nicht nutzbar",
                                      "out of order", "out of service", "not in service", "not available", "ausfall"]

    /// The kind of access a remark reports broken, if it does.
    public static func kind(of remark: Remark) -> ExitKind? {
        let text = [remark.summary, remark.text].compactMap { Remark.plain($0) }.joined(separator: " ").lowercased()
        guard brokenWords.contains(where: text.contains) else { return nil }
        if liftWords.contains(where: text.contains) { return .elevator }
        if escalatorWords.contains(where: text.contains) { return .escalator }
        return nil
    }

    /// A remark reporting the lift or escalator kind of `exit` broken at `station`. Remarks that
    /// name no station count only when they come from the stop itself (`atStation`).
    public static func outage(for exit: PlatformExit, at station: String, in remarks: [Remark],
                              atStation: Bool = false) -> Remark? {
        guard exit.kind == .elevator || exit.kind == .escalator else { return nil }
        let key = stationKey(station)
        return remarks.first { remark in
            guard kind(of: remark) == exit.kind else { return false }
            if atStation { return true }
            let text = stationKey([remark.summary, remark.text].compactMap { $0 }.joined(separator: " "))
            return !key.isEmpty && text.contains(key)
        }
    }

    /// Another exit, not of the broken kind, nearest the recommended one.
    public static func alternative(to option: BoardingOption, in options: [BoardingOption]) -> BoardingOption? {
        options
            .filter { $0.exit.kind != option.exit.kind && $0.id != option.id && $0.exit.isWayOff }
            .min { abs($0.positionAlongTrain - option.positionAlongTrain) < abs($1.positionAlongTrain - option.positionAlongTrain) }
    }

    /// "S+U Alexanderplatz Bhf (Berlin)" → "alexanderplatz".
    static func stationKey(_ name: String) -> String {
        var name = name.lowercased()
        for noise in ["s+u ", "s ", "u ", " bhf", "bahnhof ", "(berlin)", "berlin "] {
            name = name.replacingOccurrences(of: noise, with: " ")
        }
        name = name.replacingOccurrences(of: "str.", with: "straße")
        return name.split(whereSeparator: { $0 == " " || $0 == "," }).joined(separator: " ")
    }
}
