import SwiftUI
import TransitKit
import WidgetKit

/// What the widgets and the Live Activity look like, and how to add them.
struct GlancePreviewView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Lock screen, while you follow a trip")
                        .font(.headline)
                    TripLockScreenView(destination: "S Ostkreuz", state: GlanceSamples.trip(now: context.date), now: context.date)
                        .foregroundStyle(.white)
                        .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .environment(\.colorScheme, .dark)
                        .accessibilityIdentifier("liveActivityPreview")

                    Text("Home screen widgets").font(.headline)
                    HStack(alignment: .top, spacing: 14) {
                        tile(width: 160) {
                            DeparturesWidgetView(stopName: "S+U Alexanderplatz", departures: GlanceSamples.departures(now: context.date),
                                                 now: context.date, family: .systemSmall)
                        }
                        tile(width: 160) {
                            ConnectionWidgetView(from: "U Hermannplatz", to: "S+U Alexanderplatz",
                                                 journeys: GlanceSamples.journeys(now: context.date), now: context.date, family: .systemSmall)
                        }
                    }
                    tile(width: nil) {
                        DeparturesWidgetView(stopName: "S+U Alexanderplatz", departures: GlanceSamples.departures(now: context.date),
                                             now: context.date, family: .systemMedium)
                    }
                    .accessibilityIdentifier("widgetPreview")

                    VStack(alignment: .leading, spacing: 8) {
                        Text("To add one").font(.headline)
                        Text("Touch and hold the home screen, tap Edit, then Add Widget, and pick Flink. Touch and hold the widget and choose Edit Widget to pick the stop, or the two stops of a connection. Departures shows the nearest station unless you pick a stop, if Flink may see your location. The lock screen takes the small Departures and Connection widgets too.")
                        Text("The Live Activity starts when you tick \"I took this\" on a connection that hasn't arrived yet. It updates when Flink is open or iOS gives it time in the background, and by itself at any time with push notifications on (Settings, Advanced).")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .padding(16)
            }
        }
        .background(GlassBackdrop())
        .navigationTitle("Widgets and lock screen")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func tile<Content: View>(width: CGFloat?, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(width: width, height: 160, alignment: .topLeading)
            .frame(maxWidth: width == nil ? .infinity : nil)
            .background(.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
    }
}
