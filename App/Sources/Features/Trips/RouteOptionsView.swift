import os
import SwiftUI
import TransitKit

/// The Routes tab's options, saved between searches.
enum RouteOptions {
    static let key = "routePreferences"

    /// The options read last: the connection list asks for them many times per redraw.
    private static let last = OSAllocatedUnfairLock<(data: Data, preferences: ConnectionPreferences)?>(initialState: nil)

    static func load(_ data: Data) -> ConnectionPreferences {
        if let hit = last.withLock({ $0 }), hit.data == data { return hit.preferences }
        let preferences = (try? JSONDecoder().decode(ConnectionPreferences.self, from: data)) ?? ConnectionPreferences()
        last.withLock { $0 = (data, preferences) }
        return preferences
    }

    static func save(_ preferences: ConnectionPreferences) -> Data {
        (try? JSONEncoder().encode(preferences)) ?? Data()
    }

    /// How many options differ from the defaults, for the badge on the button.
    static func activeCount(_ preferences: ConnectionPreferences) -> Int {
        [preferences.via != nil, !preferences.mustUse.isEmpty, !preferences.avoid.isEmpty, preferences.maxTransfers != nil,
         preferences.transferBuffer > 0, preferences.stepFree, preferences.bike, preferences.avoidsRain, preferences.avoidsIce].filter { $0 }.count
    }
}

/// Step-free, fewer changes, more time to change, a via stop, modes, bike and your ticket.
struct RouteOptionsView: View {
    @Binding var preferences: ConnectionPreferences
    @AppStorage("hasDeutschlandticket") private var hasDeutschlandticket = false
    @AppStorage("vbbOnly") private var vbbOnly = true
    @Environment(\.dismiss) private var dismiss
    @State private var pickingVia = false
    /// The required lines as typed; applied when the keyboard's return key, Done or leaving the screen commits them.
    @State private var requiredText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $preferences.stepFree) {
                        Label("Step-free only", systemImage: "figure.roll")
                    }
                    .accessibilityIdentifier("stepFreeToggle")
                    Picker(selection: $preferences.maxTransfers) {
                        Text("Any").tag(Int?.none)
                        Text("Direct only").tag(Int?.some(0))
                        ForEach(1...3, id: \.self) { n in Text("At most \(n)").tag(Int?.some(n)) }
                    } label: {
                        Label("Changes", systemImage: "arrow.triangle.swap")
                    }
                    .accessibilityIdentifier("changesPicker")
                    Stepper(value: $preferences.transferBuffer, in: 0...15) {
                        // A row of its own: inside a stepper, a labelled value puts the icon above the words.
                        HStack {
                            Label("Minimum time to change", systemImage: "timer")
                            Spacer(minLength: 8)
                            Text(preferences.transferBuffer == 0 ? "None" : "\(preferences.transferBuffer) min")
                                .foregroundStyle(.secondary)
                                .fixedSize()
                        }
                    }
                } header: {
                    Text("Getting about")
                } footer: {
                    Text("The timetable is asked for lifts and ramps only, but doesn't always keep to it. Connections say where Flink's station data doesn't confirm step-free access.")
                }

                Section {
                    Toggle(isOn: Binding(get: { preferences.avoidsRain }, set: { preferences.rainAware = $0 ? true : nil })) {
                        Label("Walk less in rain", systemImage: "cloud.rain")
                    }
                    .accessibilityIdentifier("rainAwareToggle")
                    Toggle(isOn: Binding(get: { preferences.avoidsIce }, set: { preferences.winterAware = $0 ? true : nil })) {
                        Label("Walk less on ice and snow", systemImage: "snowflake")
                    }
                    .accessibilityIdentifier("winterAwareToggle")
                    Toggle(isOn: Binding(get: { preferences.putsLearnedFirst }, set: { preferences.learnedFirst = $0 ? nil : false })) {
                        Label("Put what I usually take first", systemImage: "sparkles")
                    }
                    .accessibilityIdentifier("learnedFirstToggle")
                } header: {
                    Text("Weather and habits")
                } footer: {
                    Text("When rain is forecast where you start, connections with less walking in it come first, and each shows how long you would walk in rain. When ice or snow is likely where you walk (a guess from temperatures, rain and snow, and German Weather Service warnings), connections with less walking on it come first. Connections like ones you took before between the same two stations show a note and come next. Slow detours never jump ahead. Flink asks for up to 8 connections so there is a choice. Turn the second switch off to keep the list in time order.")
                }

                Section {
                    Button { pickingVia = true } label: {
                        LabeledContent("Travel via") {
                            Text(preferences.via?.name ?? "Any stop").foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("viaButton")
                    if preferences.via != nil {
                        Button("Remove via stop", role: .destructive) { preferences.via = nil }
                    }
                } header: {
                    Text("Via")
                } footer: {
                    Text("The via stop, modes, bike and change limit are for one search: they clear themselves an hour after you set them.")
                }

                Section {
                    TextField("e.g. S5, M41", text: $requiredText)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(commitRequiredLines)
                        .accessibilityIdentifier("requiredLinesField")
                } header: {
                    Text("Must include")
                } footer: {
                    Text("Only connections that ride all of these lines are shown. Separate several with commas. Flink looks through later departures to find them, so this can take a moment. Clears itself an hour after you set it.")
                }

                Section {
                    Toggle(isOn: $preferences.bike) {
                        Label("I'm taking my bike", systemImage: "bicycle")
                    }
                    ForEach([Product.suburban, .subway, .tram, .bus, .regional, .ferry], id: \.self) { product in
                        Toggle(product.displayName, isOn: Binding(
                            get: { !preferences.avoid.contains(product) },
                            set: { use in
                                if use { preferences.avoid.remove(product) } else { preferences.avoid.insert(product) }
                            }
                        ))
                    }
                } header: {
                    Text("Modes")
                } footer: {
                    Text("With a bike, only connections that carry bikes are shown. In Berlin you need a bike ticket on top of yours.")
                }

                Section {
                    Toggle(isOn: $vbbOnly) {
                        Label("VBB ticket only", systemImage: "checkmark.seal")
                    }
                    .accessibilityIdentifier("vbbOnlyToggle")
                    Toggle(isOn: $hasDeutschlandticket) {
                        Label("I have a Deutschlandticket", systemImage: "ticket")
                    }
                    .accessibilityIdentifier("deutschlandticketToggle")
                } header: {
                    Text("Ticket")
                } footer: {
                    Text("VBB ticket only leaves out ICE, IC and other long-distance trains. Each connection shows the ticket it needs: the fare zones (AB, BC or ABC) and the price of a single ticket, or whether your Deutschlandticket covers it.")
                }

                if RouteOptions.activeCount(preferences) > 0 {
                    Section {
                        Button("Reset options", role: .destructive) {
                            preferences = ConnectionPreferences()
                            // Else leaving the screen would set the typed lines again.
                            requiredText = ""
                        }
                    }
                }
            }
            .navigationTitle("Route options")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { commitRequiredLines(); dismiss() }.accessibilityIdentifier("routeOptionsDone")
                }
            }
            .sheet(isPresented: $pickingVia) {
                PlaceSearchView(title: "Via", offerCurrentLocation: false) { place in
                    preferences.via = place
                }
            }
            .onAppear { requiredText = preferences.mustUse.joined(separator: ", ") }
            .onDisappear(perform: commitRequiredLines)
        }
    }

    /// Typing doesn't search; the lines count once they are committed.
    private func commitRequiredLines() {
        let lines = requiredText.split(whereSeparator: { ",;".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
            .filter { !$0.isEmpty }
        let value = lines.isEmpty ? nil : lines
        if value != preferences.requiredLines { preferences.requiredLines = value }
    }
}

/// "Berlin AB · €3.80" under a connection.
struct FareLine: View {
    let journey: Journey
    @AppStorage("hasDeutschlandticket") private var hasDeutschlandticket = false

    var body: some View {
        Label(FareAdvice.of(journey).summary(hasDeutschlandticket: hasDeutschlandticket), systemImage: "ticket")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("fareLine")
    }
}
