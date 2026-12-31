import SwiftUI
import TransitKit
import WidgetKit

@main
struct TransitApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// First of all, before the stores below read their files.
    private let hasRestored = BackupService.applyPending()
    @AppStorage(Welcome.doneKey) private var welcomed = false
    @State private var exitStore = ExitStore()
    @State private var location = LocationProvider()
    @State private var recents = RecentPlaces()
    @State private var history = TripHistory()
    @State private var takenTrips = TakenTripStore()
    @State private var planner = PlannerStore()
    @State private var walking = WalkingStore()
    @State private var commute = CommuteStore.shared
    @State private var liveTrip = LiveTripStore.shared
    @State private var lifts = LiftStatusStore()
    @State private var weather = WeatherStore()
    @State private var push = PushStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    @State private var saved = SavedPlaces()
    @State private var router = AppRouter()

    init() { Welcome.settle() }

    var body: some Scene {
        WindowGroup {
            Group {
                if welcomed { RootView() } else { WelcomeView { welcomed = true } }
            }
                .preferredColorScheme((Appearance(rawValue: appearance) ?? .system).colorScheme)
                .environment(exitStore)
                .environment(location)
                .environment(recents)
                .environment(history)
                .environment(takenTrips)
                .environment(planner)
                .environment(walking)
                .environment(commute)
                .environment(liveTrip)
                .environment(lifts)
                .environment(weather)
                .environment(push)
                .environment(saved)
                .environment(router)
                // A reinstall moves the expiry date, so the reminder is re-scheduled at each launch.
                .task { await ReinstallReminder.schedule() }
                .task { LiveActivityPush.start() }
                .task { CrashReports.shared.start() }
                .task { CloudSync.shared.attach(trips: takenTrips, planner: planner) }
                .task { WatchLink.shared.update() }
                .onReceive(NotificationCenter.default.publisher(for: .preferencesSynced)) { _ in
                    walking.reload()
                    saved.reload()
                    commute.reload()
                }
                // Read the bundled network, stopping points and bus lines in the background now,
                // instead of on the main thread the first time a screen needs them.
                .task(priority: .utility) {
                    await Task.detached(priority: .utility) {
                        _ = OfflineNetwork.shared
                        _ = StopPositions.index
                        _ = BusLineList.bundled
                        _ = BusNetwork.bundled
                        _ = LocalStopLines.bundled
                        _ = EscalatorIndex.bundled
                    }.value
                    // So the history opens at once.
                    await takenTrips.prepareHistory()
                }
                .onChange(of: scenePhase) { _, phase in
                    // Your places and commute as they are now, when the app opens and when you put the phone away.
                    if phase != .inactive {
                        WatchLink.shared.update()
                        AppGroup.publish(settings: .saved, plans: commute.plans)
                        // The widget for the nearest station looks again where the app was just used.
                        if phase == .background { WidgetCenter.shared.reloadTimelines(ofKind: "departures") }
                    }
                    if phase == .active {
                        CloudSync.shared.appBecameActive()
                        Task {
                            await LiveActivitySweep.run()
                            await LiveActivityPush.resync()
                        }
                        Task { await push.retryIfNeeded() }
                        Task { await StaleStops.repair(saved: saved, recents: recents, history: history, commute: commute, client: BVGClient()) }
                        Task { await takenTrips.settleDelays(client: BVGClient()) }
                        Task { await commute.checkIfStale(client: BVGClient(), speed: walking.speed) }
                        Task { await liveTrip.refreshIfStale(client: BVGClient(), speed: walking.speed) }
                        Task { await LineAlerts.shared.check(client: BVGClient(), trips: takenTrips.trips) }
                    }
                }
        }
        // iOS wakes the app now and then before a scheduled trip; see CommuteStore.scheduleBackgroundCheck.
        .backgroundTask(.appRefresh(CommuteStore.refreshTaskId)) {
            await CommuteStore.backgroundCheck()
            await LiveActivitySweep.run()
        }
        // And while a ticked trip is under way, to follow its delays.
        .backgroundTask(.appRefresh(LiveTripStore.refreshTaskId)) {
            await LiveTripStore.backgroundRefresh()
            await LiveActivitySweep.run()
        }
    }
}

struct RootView: View {
    @Environment(AppRouter.self) private var router
    @Environment(LiveTripStore.self) private var liveTrip

    var body: some View {
        @Bindable var router = router
        @Bindable var liveTrip = liveTrip
        TabView(selection: $router.tab) {
            TodayView()
                .tabItem { Label("Today", systemImage: "square.grid.2x2") }
                .tag(AppRouter.Tab.today)
            NetworkMapView()
                .tabItem { Label("Explore", systemImage: "map") }
                .tag(AppRouter.Tab.explore)
            TripPlannerView()
                .tabItem { Label("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                .tag(AppRouter.Tab.routes)
            DeparturesView()
                .tabItem { Label("Boards", systemImage: "clock") }
                .tag(AppRouter.Tab.boards)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppRouter.Tab.settings)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            OfflineBanner().frame(maxWidth: .infinity)
        }
        .animation(.default, value: OfflineNotice.shared.savedAt)
        .task { OfflineNotice.shared.connect() }
        .sheet(isPresented: $liveTrip.showAnotherWay) {
            if let journey = liveTrip.journey, let broken = TripBreak.of(journey) {
                AnotherWayView(old: journey, broken: broken)
            } else {
                // It works again meanwhile.
                ContentUnavailableView("Your trip works again", systemImage: "checkmark.circle",
                                       description: Text("The times have changed: stay on your connection."))
            }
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
