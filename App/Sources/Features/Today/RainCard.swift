import SwiftUI
import TransitKit

/// On Today: rain that is falling or about to fall where you are, for deciding how to walk.
struct RainCard: View {
    @Environment(LocationProvider.self) private var location
    @Environment(WeatherStore.self) private var weather
    @AppStorage(WeatherStore.enabledKey) private var enabled = true
    @State private var forecast: Forecast?

    private var place: Coordinate? { location.coordinate }
    private var taskKey: String {
        guard let place else { return "none" }
        return String(format: "%.3f,%.3f", place.latitude, place.longitude)
    }

    var body: some View {
        Group {
            if enabled, let forecast, let text = message(forecast) {
                HStack(spacing: 10) {
                    Image(systemName: "cloud.rain.fill").font(.title3).foregroundStyle(.blue)
                    Text(text).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(cornerRadius: 18)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("rainCard")
            }
        }
        .task(id: taskKey) {
            guard enabled, let place else { forecast = nil; return }
            // Again every ten minutes: staying in one place, nothing else would load it anew.
            while !Task.isCancelled {
                forecast = await weather.forecast(near: place)
                try? await Task.sleep(for: .seconds(610))
            }
        }
    }

    private func message(_ forecast: Forecast) -> String? {
        let now = Date.now
        if forecast.isWet(at: now) {
            let peak = forecast.rain(from: now, to: now.addingTimeInterval(900)).peak
            let raw = WalkRain.intensity(rate: peak)
            let kind = raw.prefix(1).uppercased() + raw.dropFirst()
            if let stops = forecast.rainStops(after: now) {
                return "\(kind) now, easing in about \(max(1, Int(stops.timeIntervalSince(now) / 60))) min"
            }
            return "\(kind) now, no break in the next hours"
        }
        if let start = forecast.nextRain(after: now, within: 3600) {
            return "Rain in about \(max(1, Int(start.timeIntervalSince(now) / 60))) min where you are"
        }
        return nil
    }
}

/// In a connection: the rain at the destination around the time you get there.
struct ArrivalRainLabel: View {
    let journey: Journey
    @Environment(WeatherStore.self) private var weather
    @AppStorage(WeatherStore.enabledKey) private var enabled = true
    @State private var note: String?

    var body: some View {
        Group {
            if enabled, let note {
                Label(note, systemImage: "cloud.rain.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("arrivalRain")
            }
        }
        .task(id: journey.arrival) {
            guard enabled, let last = journey.legs.last, let place = last.destination.coordinate,
                  let arrival = journey.arrival ?? last.plannedArrival, arrival > .now,
                  arrival < Date.now.addingTimeInterval(5 * 3600),
                  let forecast = await weather.forecast(near: place) else { note = nil; return }
            note = WalkRain.arrivalNote(forecast, at: arrival, place: last.destination.name)
        }
    }
}
