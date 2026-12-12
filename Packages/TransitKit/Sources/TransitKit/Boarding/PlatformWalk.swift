import Foundation

/// How long it takes from the train's doors to the top of an exit.
public struct ExitWalk: Hashable, Sendable {
    /// Metres along the platform from the doors to the exit.
    public var metres: Double
    /// Seconds from the doors you boarded at, the climb included.
    public var duration: TimeInterval
    /// Seconds from the middle of the train, to show what boarding in the right place saves.
    public var fromMiddle: TimeInterval
    /// Seconds from the far end of the train.
    public var fromFarEnd: TimeInterval

    /// Whole minutes, at least one.
    public var minutes: Int { max(1, Int((duration / 60).rounded())) }
    /// What boarding in the advised place saves against the middle of the train, in seconds.
    public var savedAgainstMiddle: TimeInterval { max(0, fromMiddle - duration) }
}

public enum PlatformWalk {
    /// The train fills the platform; cars are counted as in the train diagram.
    static let cars = 6

    /// The platform's length in metres: measured from its ends when known, else typical for the mode.
    public static func length(of platform: PlatformExitInfo, product: Product?) -> Double {
        if let ends = platform.ends, ends.count == 2 {
            let measured = ends[0].distance(to: ends[1])
            if (40...450).contains(measured) { return measured }
        }
        switch product {
        case .subway: return 110
        case .suburban: return 160
        case .regional, .express: return 210
        default: return 140
        }
    }

    /// Seconds to get from the platform to the level above or below.
    public static func climb(_ kind: ExitKind) -> TimeInterval {
        switch kind {
        case .stairs: return 20
        case .escalator: return 25
        case .ramp: return 25
        case .elevator: return 60
        }
    }

    /// Seconds from a point along the train (0 rear, 1 front) to the exit, the climb included.
    public static func duration(from position: Double, to option: BoardingOption, length: Double,
                                speed: WalkingSpeed) -> TimeInterval {
        let metres = abs(option.positionAlongTrain - position) * length
        return speed.duration(forMeters: metres) + climb(option.exit.kind)
    }

    /// The walk from the advised doors to the advised exit. You end up within about half a car of
    /// the exit, since the doors are spread along the cars.
    public static func walk(for advice: LegBoardingAdvice, product: Product?, speed: WalkingSpeed) -> ExitWalk? {
        guard let option = advice.recommended else { return nil }
        let length = length(of: advice.platform, product: product)
        let offset = length / Double(cars) / 2
        let far = option.positionAlongTrain >= 0.5 ? 0.0 : 1.0
        return ExitWalk(
            metres: offset,
            duration: speed.duration(forMeters: offset) + climb(option.exit.kind),
            fromMiddle: duration(from: 0.5, to: option, length: length, speed: speed),
            fromFarEnd: duration(from: far, to: option, length: length, speed: speed)
        )
    }

    /// Seconds on the platform after each ride with exit data, keyed by the ride's leg index: the
    /// walk from the doors to the advised exit. Used to judge changes.
    public static func platformTimes(_ advice: [Int: LegBoardingAdvice], in journey: Journey,
                                     speed: WalkingSpeed) -> [Int: TimeInterval] {
        var result: [Int: TimeInterval] = [:]
        for (index, legAdvice) in advice where journey.legs.indices.contains(index) {
            if let walk = walk(for: legAdvice, product: journey.legs[index].line?.product, speed: speed) {
                result[index] = walk.duration
            }
        }
        return result
    }
}
