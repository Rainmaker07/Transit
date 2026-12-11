import SwiftUI
import TransitKit

@main
struct TransitApp: App {
    @State private var exitStore = ExitStore()
    @State private var location = LocationProvider()
    @State private var recents = RecentPlaces()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(exitStore)
                .environment(location)
                .environment(recents)
        }
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            TripPlannerView()
                .tabItem { Label("Trips", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            DeparturesView()
                .tabItem { Label("Departures", systemImage: "clock") }
            NetworkMapView()
                .tabItem { Label("Map", systemImage: "map") }
            ExitsView()
                .tabItem { Label("Exits", systemImage: "figure.walk.departure") }
        }
    }
}

private struct BVGClientKey: EnvironmentKey {
    static let defaultValue = BVGClient()
}

extension EnvironmentValues {
    var bvgClient: BVGClient {
        get { self[BVGClientKey.self] }
        set { self[BVGClientKey.self] = newValue }
    }
}
