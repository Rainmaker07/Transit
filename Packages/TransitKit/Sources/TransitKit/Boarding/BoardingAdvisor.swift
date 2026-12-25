import Foundation

public enum TrainSection: String, Codable, CaseIterable, Hashable, Sendable {
    case back, middle, front

    public var displayName: String {
        switch self {
        case .front: return "Front"
        case .middle: return "Middle"
        case .back: return "Back"
        }
    }

    public var instruction: String {
        switch self {
        case .front: return "Board at the front"
        case .middle: return "Board in the middle"
        case .back: return "Board at the back"
        }
    }

    /// The section for a position along the train, where 0 is its rear and 1 its front.
    public static func at(_ position: Double) -> TrainSection {
        switch position {
        case ..<(1.0 / 3.0): return .back
        case ..<(2.0 / 3.0): return .middle
        default: return .front
        }
    }
}

public struct BoardingOption: Hashable, Identifiable, Sendable {
    public var exit: PlatformExit
    /// Position of the exit along the arriving train, 0 = rear, 1 = front.
    public var positionAlongTrain: Double
    public var section: TrainSection { .at(positionAlongTrain) }
    public var id: String { exit.id }
}

public struct LegBoardingAdvice: Hashable, Sendable {
    public enum Reason: Hashable, Sendable {
        /// The next leg leaves from the same station; this exit leads to it.
        case transfer(line: String)
        /// The platform has a single exit.
        case onlyExit
        /// This exit is nearest the way on: the walk to the next stop or to the destination.
        case towards(place: String)
        /// The user picked this exit after an earlier trip.
        case yourChoice
    }

    public var legIndex: Int
    public var platform: PlatformExitInfo
    /// The direction the train runs along the platform: towards `platform.towardsStopName` or away from it.
    public var travelsTowardsReference: Bool
    /// Every exit of the arrival platform, ordered from the front of the train to the back.
    public var options: [BoardingOption]
    public var recommended: BoardingOption?
    public var reason: Reason?
    /// Where the trip goes after this ride: "line:U8", "to:Varian-Fry-Str." or "end".
    public var onward: String = "end"
    /// Identifies this platform and onward direction, for remembering the exit the user prefers.
    public var preferenceKey: String { "\(platform.id)|\(onward)" }

    /// The side the doors open at the arrival platform, when the data says.
    public var doorSide: DoorSide? { platform.doorSide(travellingTowards: travelsTowardsReference) }

    /// Said when the escalator at the advised exit runs against you, with the nearest one that doesn't.
    public var escalatorNote: String? {
        guard let recommended, recommended.exit.escalator == .arriving else { return nil }
        let runs = recommended.exit.escalatorDirection.map { "only runs \($0.rawValue)" } ?? "only runs to the platform"
        var text = "\(recommended.exit.kind == .escalator ? "This escalator" : "The escalator here") \(runs)."
        let others = options.filter { $0.exit.kind == .escalator && $0.exit.escalator == .leaving && $0.id != recommended.id }
        guard let nearest = others.min(by: {
            abs($0.positionAlongTrain - recommended.positionAlongTrain) < abs($1.positionAlongTrain - recommended.positionAlongTrain)
        }) else { return text }
        let along = (nearest.positionAlongTrain - recommended.positionAlongTrain) * PlatformWalk.length(of: platform, product: nil)
        let metres = Int((abs(along) / 5).rounded()) * 5
        if (5...80).contains(metres) {
            let kind = nearest.exit.escalatorDirection.map { "The nearest escalator \($0.rawValue)" } ?? "The nearest escalator off the platform"
            text += " \(kind) is about \(metres) m further \(along > 0 ? "forward" : "back")."
        }
        return text
    }

    public func option(for exitId: String) -> BoardingOption? {
        options.first { $0.exit.id == exitId }
    }
}

public enum BoardingAdvisor {
    /// Where to board each ride of `journey`, keyed by leg index. Rides without platform data are left out.
    public static func advice(for journey: Journey, database: ExitDatabase) -> [Int: LegBoardingAdvice] {
        var result: [Int: LegBoardingAdvice] = [:]
        for index in journey.legs.indices {
            if let advice = advice(forLegAt: index, of: journey.legs, database: database) {
                result[index] = advice
            }
        }
        return result
    }

    public static func advice(forLegAt index: Int, of legs: [Leg], database: ExitDatabase) -> LegBoardingAdvice? {
        let leg = legs[index]
        guard leg.isTransit, let line = leg.line else { return nil }
        if let product = line.product, !product.hasPlatformPositions { return nil }

        let candidates = database.platforms(at: leg.destination, line: line.name, platformNumber: leg.arrivalPlatform)
        guard !candidates.isEmpty else { return nil }
        let (previous, next) = neighbours(of: leg.destination, in: leg)

        for platform in candidates {
            guard let towards = travelsTowards(platform, previousStop: previous, nextStop: next) else { continue }

            let options = Self.options(for: platform, towardsReference: towards)

            // Never up an escalator that runs down, unless there is nothing else.
            let ways = options.filter(\.exit.isWayOff)
            let usable = ways.isEmpty ? options : ways

            var recommended: BoardingOption?
            var reason: LegBoardingAdvice.Reason?
            if let connection = connectingLeg(after: index, in: legs), let nextLine = connection.line?.name {
                let normalized = PlatformExitInfo.normalizeLine(nextLine)
                if let match = usable.first(where: { option in
                    option.exit.transfers.contains { PlatformExitInfo.normalizeLine($0) == normalized }
                }) {
                    recommended = match
                } else if let target = database.platforms(
                    at: connection.origin, line: nextLine, platformNumber: connection.departurePlatform
                ).first(where: { $0.id != platform.id })?.center {
                    // No exit is labelled with the line: take the one nearest to its platform.
                    recommended = usable
                        .filter { $0.exit.coordinate != nil }
                        .min { $0.exit.coordinate!.distance(to: target) < $1.exit.coordinate!.distance(to: target) }
                } else if connection.line?.product == .bus || connection.line?.product == .tram,
                          let stop = connection.origin.coordinate {
                    // Buses and trams have no platform data: take the exit nearest to their stop, when
                    // the stop is close. A far stop is handled by the direction of the walk below.
                    if let nearest = usable
                        .filter({ $0.exit.coordinate != nil })
                        .min(by: { $0.exit.coordinate!.distance(to: stop) < $1.exit.coordinate!.distance(to: stop) }),
                       nearest.exit.coordinate!.distance(to: stop) <= 300 {
                        recommended = nearest
                    }
                }
                if recommended != nil { reason = .transfer(line: nextLine) }
            }
            if recommended == nil, let target = onwardTarget(after: index, in: legs) {
                if let nearest = usable
                    .filter({ $0.exit.coordinate != nil })
                    .min(by: { $0.exit.coordinate!.distance(to: target.coordinate) < $1.exit.coordinate!.distance(to: target.coordinate) }) {
                    recommended = nearest
                    reason = .towards(place: target.name)
                }
            }
            if recommended == nil, usable.count == 1 {
                recommended = usable[0]
                reason = .onlyExit
            }

            var advice = LegBoardingAdvice(
                legIndex: index,
                platform: platform,
                travelsTowardsReference: towards,
                options: options,
                recommended: recommended,
                reason: reason,
                onward: onward(after: index, in: legs)
            )
            if let preferred = database.preferences[advice.preferenceKey], let option = advice.option(for: preferred) {
                advice.recommended = option
                advice.reason = .yourChoice
            }
            return advice
        }
        return nil
    }

    /// Positions along the train for a platform when the train runs towards (`true`) or away
    /// from (`false`) the platform's reference station, front first.
    public static func options(for platform: PlatformExitInfo, towardsReference: Bool) -> [BoardingOption] {
        platform.exits
            .map { BoardingOption(exit: $0, positionAlongTrain: towardsReference ? $0.position : 1 - $0.position) }
            .sorted { $0.positionAlongTrain > $1.positionAlongTrain }
    }

    /// Whether a train runs towards the platform's reference station, judged from the stops before
    /// and after this one. Nil when the leg has no stopovers to judge from.
    static func travelsTowards(_ platform: PlatformExitInfo, previousStop: Place?, nextStop: Place?) -> Bool? {
        // With the platform's ends known, the train runs away from the end nearer the stop it came from.
        if let ends = platform.ends, ends.count == 2 {
            if let from = previousStop?.coordinate {
                return from.distance(to: ends[0]) < from.distance(to: ends[1])
            }
            if let to = nextStop?.coordinate {
                return to.distance(to: ends[1]) < to.distance(to: ends[0])
            }
        }
        func isReference(_ place: Place) -> Bool {
            if let id = platform.towardsStopId, StopID.same(id, place.id) { return true }
            return NameMatch.same(place.name, platform.towardsStopName)
        }
        if let previousStop {
            // Coming from the reference station means running away from it.
            return !isReference(previousStop)
        }
        if let nextStop {
            return isReference(nextStop)
        }
        return nil
    }

    /// The stops just before and after `station` on the leg's route.
    static func neighbours(of station: Place, in leg: Leg) -> (previous: Place?, next: Place?) {
        guard let stopovers = leg.stopovers, !stopovers.isEmpty else { return (nil, nil) }
        let index = stopovers.lastIndex { StopID.same($0.stop.id, station.id) } ?? stopovers.count - 1
        let previous = index > 0 ? stopovers[index - 1].stop : nil
        let next = index + 1 < stopovers.count ? stopovers[index + 1].stop : nil
        return (previous, next)
    }

    /// The line of the next ride, when it is a transfer at the same station:
    /// it follows directly or after a single short walk.
    static func connectingLine(after index: Int, in legs: [Leg]) -> String? {
        connectingLeg(after: index, in: legs)?.line?.name
    }

    /// Where the trip goes after leaving the station: a point on the walk that follows (far enough
    /// along to show which side of the station it heads for), or the next ride's stop.
    static func onwardTarget(after index: Int, in legs: [Leg]) -> (coordinate: Coordinate, name: String)? {
        let i = index + 1
        guard i < legs.count else { return nil }
        let next = legs[i]
        guard next.walking else {
            return next.origin.coordinate.map { (coordinate: $0, name: next.origin.name) }
        }
        // The walk ends at the next ride's stop, or at the destination.
        let name = i + 1 < legs.count ? legs[i + 1].origin.name : next.destination.name
        if let start = legs[index].destination.coordinate ?? next.origin.coordinate,
           let path = next.polyline,
           let point = path.first(where: { $0.distance(to: start) >= walkDirectionDistance }) {
            return (coordinate: point, name: name)
        }
        return next.destination.coordinate.map { (coordinate: $0, name: name) }
    }

    /// A stable name for where the trip goes after the ride at `index`.
    static func onward(after index: Int, in legs: [Leg]) -> String {
        if let line = connectingLeg(after: index, in: legs)?.line?.name { return "line:\(line)" }
        if let target = onwardTarget(after: index, in: legs) { return "to:\(target.name)" }
        return "end"
    }

    /// How far along the walk to look to see which way it leaves the station.
    static let walkDirectionDistance: Double = 150

    /// The next ride, when it is a transfer at the same station.
    static func connectingLeg(after index: Int, in legs: [Leg]) -> Leg? {
        var i = index + 1
        if i < legs.count, legs[i].walking {
            if let distance = legs[i].distance, distance > 400 { return nil }
            i += 1
        }
        guard i < legs.count, legs[i].isTransit else { return nil }
        return legs[i]
    }
}
