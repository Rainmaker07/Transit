import SwiftUI
import TransitKit
import UserNotifications
import WatchKit

@main
struct FlinkWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate
    @State private var store = WatchStore.shared
    @State private var location = LocationProvider()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRoot()
                .environment(store)
                .environment(location)
                .tint(.blue)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            #if DEBUG
            // The system's question about the location would cover the screenshots.
            if WatchSample.requested != nil { return }
            #endif
            location.request()
            Task { await store.refreshIfStale() }
        }
    }
}

private struct WatchRoot: View {
    var body: some View {
        #if DEBUG
        if let screen = WatchSample.requested {
            WatchSample.view(screen)
        } else {
            WatchHomeView()
        }
        #else
        WatchHomeView()
        #endif
    }
}

@MainActor
final class WatchDelegate: NSObject, WKApplicationDelegate, @preconcurrency UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching() {
        UNUserNotificationCenter.current().delegate = self
        // Here rather than with the first view: the iPhone's news can wake the app in the background.
        PhoneLink.shared.start()
    }

    /// News from the iPhone arrived while the app wasn't open. It is read as soon as the link is up.
    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        Task {
            try? await Task.sleep(for: .seconds(3))
            for task in backgroundTasks { task.setTaskCompletedWithSnapshot(false) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
}
