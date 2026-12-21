import SwiftUI
import TransitKit

/// On Today: ice or snow where you are, or a warning of the German Weather Service, for walking safely.
struct WinterCard: View {
    @Environment(LocationProvider.self) private var location
    @Environment(WeatherStore.self) private var weather
    @AppStorage(WeatherStore.enabledKey) private var enabled = true
    @AppStorage(WeatherStore.winterKey) private var winter = true
    @State private var advice: GroundAdvice?

    private var taskKey: String {
        guard let place = location.coordinate else { return "none" }
        return String(format: "%.3f,%.3f", place.latitude, place.longitude)
    }

    var body: some View {
        Group {
            if enabled, winter, let advice, advice.message != nil || advice.warning != nil {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "snowflake").font(.title3).foregroundStyle(.cyan)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(advice.message ?? "Weather warning").font(.subheadline.weight(.semibold))
                        if let warning = advice.warning, warning != advice.message {
                            Text("German Weather Service: \(warning)").font(.caption).foregroundStyle(.secondary)
                        }
                        if advice.slowdown > 1 {
                            Text("Allow about \(Int(((advice.slowdown - 1) * 100).rounded()))% more time for walks.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(cornerRadius: 18)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("winterCard")
            }
        }
        .task(id: taskKey) {
            guard enabled, winter, let place = location.coordinate else { advice = nil; return }
            while !Task.isCancelled {
                advice = await weather.groundAdvice(near: place, at: .now)
                try? await Task.sleep(for: .seconds(910))
            }
        }
    }
}
