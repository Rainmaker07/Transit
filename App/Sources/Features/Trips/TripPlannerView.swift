import SwiftUI
import TransitKit

struct TripPlannerView: View {
    enum Field: String, Identifiable {
        case from, to
        var id: String { rawValue }
    }

    enum TimeMode: String, CaseIterable, Identifiable {
        case now = "Now", departAt = "Depart", arriveBy = "Arrive"
        var id: String { rawValue }
    }

    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location

    @State private var from: Place?
    @State private var to: Place?
    @State private var editing: Field?
    @State private var timeMode: TimeMode = .now
    @State private var date = Date()

    @State private var journeys: [Journey] = []
    @State private var earlierRef: String?
    @State private var laterRef: String?
    @State private var isLoading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    endpointRow(label: "From", place: from, field: .from)
                        .accessibilityIdentifier("fromField")
                    endpointRow(label: "To", place: to, field: .to)
                        .accessibilityIdentifier("toField")
                    Picker("When", selection: $timeMode) {
                        ForEach(TimeMode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if timeMode != .now {
                        DatePicker("Time", selection: $date)
                    }
                    Button {
                        Task { await search() }
                    } label: {
                        HStack {
                            Spacer()
                            if isLoading { ProgressView() } else { Text("Search").bold() }
                            Spacer()
                        }
                    }
                    .disabled(from == nil || to == nil || isLoading)
                    .accessibilityIdentifier("searchButton")
                }

                if let error {
                    Section { ErrorBanner(message: error) { Task { await search() } } }
                }

                if !journeys.isEmpty {
                    Section {
                        if earlierRef != nil {
                            Button("Earlier") { Task { await page(earlier: true) } }
                        }
                        ForEach(journeys) { journey in
                            NavigationLink(value: journey) { JourneyRow(journey: journey) }
                                .accessibilityIdentifier("journeyRow")
                        }
                        if laterRef != nil {
                            Button("Later") { Task { await page(earlier: false) } }
                        }
                    }
                }
            }
            .navigationTitle("Trips")
            .navigationDestination(for: Journey.self) { JourneyDetailView(journey: $0) }
            .sheet(item: $editing) { field in
                PlaceSearchView(title: field == .from ? "From" : "To") { place in
                    if field == .from { from = place } else { to = place }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        let previousFrom = from
                        from = to
                        to = previousFrom
                    } label: {
                        Label("Swap", systemImage: "arrow.up.arrow.down")
                    }
                    .disabled(from == nil && to == nil)
                }
            }
            .onChange(of: from) { _, _ in clearResults() }
            .onChange(of: to) { _, _ in clearResults() }
        }
    }

    private func endpointRow(label: String, place: Place?, field: Field) -> some View {
        Button {
            editing = field
        } label: {
            HStack {
                Text(label).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                Text(place?.name ?? "Choose…")
                    .foregroundStyle(place == nil ? Color.secondary : Color.primary)
                    .lineLimit(1)
                Spacer()
            }
        }
    }

    private func clearResults() {
        journeys = []
        earlierRef = nil
        laterRef = nil
        error = nil
    }

    private var timeReference: BVGClient.TimeReference? {
        switch timeMode {
        case .now: return nil
        case .departAt: return .departure(date)
        case .arriveBy: return .arrival(date)
        }
    }

    private func search() async {
        guard let from, let to else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let response = try await client.journeys(from: from, to: to, time: timeReference)
            journeys = response.journeys
            earlierRef = response.earlierRef
            laterRef = response.laterRef
            error = response.journeys.isEmpty ? "No connections found." : nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func page(earlier: Bool) async {
        guard let from, let to, let ref = earlier ? earlierRef : laterRef else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let response = try await client.journeys(
                from: from, to: to,
                page: earlier ? .earlier(ref) : .later(ref)
            )
            let known = Set(journeys.map(\.id))
            let fresh = response.journeys.filter { !known.contains($0.id) }
            if earlier {
                journeys.insert(contentsOf: fresh, at: 0)
                earlierRef = response.earlierRef
            } else {
                journeys.append(contentsOf: fresh)
                laterRef = response.laterRef
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct JourneyRow: View {
    let journey: Journey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(Format.time(journey.departure)) – \(Format.time(journey.arrival))")
                    .font(.headline)
                    .monospacedDigit()
                Spacer()
                Text(Format.duration(journey.duration))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(journey.legs.enumerated()), id: \.offset) { index, leg in
                        if index > 0 {
                            Image(systemName: "chevron.compact.right").foregroundStyle(.tertiary)
                        }
                        if leg.walking {
                            Image(systemName: "figure.walk").foregroundStyle(.secondary)
                        } else {
                            LineBadge(line: leg.line, compact: true)
                        }
                    }
                }
            }
            Text(journey.transfers == 0 ? "Direct" : "\(journey.transfers) transfer\(journey.transfers == 1 ? "" : "s")")
                .font(.caption)
                .foregroundStyle(.secondary)
            if journey.legs.contains(where: \.cancelled) {
                Label("Part of this trip is cancelled", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .padding(.vertical, 4)
    }
}
