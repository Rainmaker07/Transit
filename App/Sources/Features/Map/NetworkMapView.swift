import MapKit
import SwiftUI
import TransitKit

/// The live network: stops and vehicles in view. Selecting a vehicle draws its line's route.
struct NetworkMapView: View {
    @Environment(\.bvgClient) private var client
    @Environment(LocationProvider.self) private var location
    @Environment(SavedPlaces.self) private var saved
    @Environment(AppRouter.self) private var router
    @State private var nearestStop: Place?

    private static let initialRegion = MKCoordinateRegion(
        center: .berlin, span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
    )
    @State private var position: MapCameraPosition = .region(initialRegion)
    @State private var region: MKCoordinateRegion? = initialRegion
    @State private var stops: [Place] = []
    @State private var vehicles: [Movement] = []
    @State private var products: Set<Product> = [.suburban, .subway, .tram, .regional]
    @State private var selectedVehicle: Movement?
    @State private var selectedRoute: Leg?
    @State private var selectedStop: Place?
    @State private var status: String?
    /// Whether the map was centred on the user since the tab was last opened.
    @State private var centredOnUser = false
    @State private var showingOffline = false

    /// Below this span, stops and vehicles are shown; above it, the map is too crowded.
    private let detailSpan = 0.08

    var body: some View {
        NavigationStack {
            Map(position: $position) {
                UserAnnotation()

                if let route = selectedRoute, let polyline = routeCoordinates(route), polyline.count > 1 {
                    MapPolyline(coordinates: polyline)
                        .stroke(LineColors.background(for: route.line), lineWidth: 6)
                }

                ForEach(stops) { stop in
                    if let coordinate = stop.coordinate {
                        Annotation(stop.name, coordinate: coordinate.cl, anchor: .center) {
                            Button { selectedStop = stop } label: {
                                Circle()
                                    .fill(.white)
                                    .stroke(stopColor(stop), lineWidth: 3)
                                    .frame(width: 12, height: 12)
                            }
                            .buttonStyle(.plain)
                        }
                        .annotationTitles(.hidden)
                    }
                }

                ForEach(visibleVehicles) { vehicle in
                    Annotation(vehicle.line?.name ?? "", coordinate: vehicle.location.cl, anchor: .center) {
                        Button { select(vehicle) } label: {
                            LineBadge(line: vehicle.line, compact: true)
                                .scaleEffect(vehicle.id == selectedVehicle?.id ? 1.3 : 1)
                                .shadow(radius: 2)
                        }
                        .buttonStyle(.plain)
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .mapControls {
                MapUserLocationButton()
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .onEnd) { context in
                region = context.region
            }
            .task(id: RegionKey(region)) { await refreshLoop() }
            .safeAreaInset(edge: .bottom) { bottomCard }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showingOffline = true } label: {
                        Label("Offline map", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    .accessibilityIdentifier("offlineMapButton")
                }
                ToolbarItem(placement: .topBarTrailing) { filterMenu }
            }
            .fullScreenCover(isPresented: $showingOffline) { OfflineNetworkView() }
            .navigationTitle("Explore")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $selectedStop) { StationDeparturesView(stop: $0) }
            .task(id: location.coordinate) {
                guard let coordinate = location.coordinate else { return }
                nearestStop = try? await client.nearbyStops(near: coordinate, results: 1, maxDistance: 1000).first
            }
            .onChange(of: location.coordinate) { _, _ in
                // The first fix after opening the tab; later ones leave the map where the user moved it.
                if !centredOnUser { centreOnUser() }
            }
        }
        // On the stack, not the map, so coming back from a station doesn't move the map.
        .onAppear {
            // Centre on the last known position now, and once more when the fresh fix comes in.
            centreOnUser()
            centredOnUser = false
            location.request()
        }
    }

    /// Opens the map on the user's position when location access is on.
    private func centreOnUser() {
        guard location.isAuthorized, let coordinate = location.coordinate else { return }
        let centred = MKCoordinateRegion(center: coordinate.cl, span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015))
        position = .region(centred)
        region = centred
        centredOnUser = true
    }

    // MARK: Pieces

    private var visibleVehicles: [Movement] {
        vehicles.filter { vehicle in
            guard let product = vehicle.line?.product else { return false }
            return products.contains(product)
        }
    }

    @ViewBuilder private var bottomCard: some View {
        if let vehicle = selectedVehicle {
            HStack {
                LineBadge(line: vehicle.line)
                Text(vehicle.direction ?? "").fixedSize(horizontal: false, vertical: true)
                Spacer()
                NavigationLink("Stops") {
                    TripDetailView(tripId: vehicle.tripId, line: vehicle.line, direction: vehicle.direction)
                }
                Button {
                    selectedVehicle = nil
                    selectedRoute = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close")
            }
            .padding()
            .glassPanel(cornerRadius: 26)
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        } else {
            VStack(spacing: 10) {
                if let status {
                    Text(status)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .glassCapsule()
                }
                HStack(spacing: 10) {
                    shortcut("Home", icon: "house.fill", color: .blue, place: saved.home)
                    shortcut("Work", icon: "briefcase.fill", color: .indigo, place: saved.work)
                }
                if let nearestStop {
                    FavouriteStopCard(stop: nearestStop)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
    }

    private func shortcut(_ title: String, icon: String, color: Color, place: Place?) -> some View {
        Button {
            if let place, let coordinate = location.coordinate {
                router.plan(from: .currentLocation(coordinate), to: place)
            } else {
                router.tab = .today
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.footnote)
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(color, in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.subheadline.bold())
                    Text(place == nil ? "Set on Today" : "Plan from here").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .glassPanel(cornerRadius: 22)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var filterMenu: some View {
        Menu {
            ForEach([Product.suburban, .subway, .tram, .bus, .ferry, .regional], id: \.self) { product in
                Toggle(product.displayName, isOn: Binding(
                    get: { products.contains(product) },
                    set: { isOn in
                        if isOn { products.insert(product) } else { products.remove(product) }
                    }
                ))
            }
        } label: {
            Label("Filter", systemImage: "line.3.horizontal.decrease.circle")
        }
    }

    private func stopColor(_ stop: Place) -> Color {
        let product = stop.products?.all.first
        return LineColors.background(for: product)
    }

    private func routeCoordinates(_ leg: Leg) -> [CLLocationCoordinate2D]? {
        if let polyline = leg.polyline, polyline.count > 1 { return polyline.map(\.cl) }
        return leg.stopovers?.compactMap(\.stop.coordinate).map(\.cl)
    }

    // MARK: Loading

    private func select(_ vehicle: Movement) {
        selectedVehicle = vehicle
        selectedRoute = nil
        Task {
            if let trip = try? await client.trip(id: vehicle.tripId), selectedVehicle?.id == vehicle.id {
                selectedRoute = trip
            }
        }
    }

    /// Loads stops once and vehicles every 15 seconds for the current region.
    private func refreshLoop() async {
        guard let region else { return }
        // Wait for the camera to settle before loading.
        try? await Task.sleep(for: .milliseconds(400))
        guard !Task.isCancelled else { return }

        guard region.span.latitudeDelta < detailSpan else {
            stops = []
            vehicles = []
            status = "Zoom in to see stops and vehicles"
            return
        }
        status = nil
        var hasStops = await loadStops(in: region)
        while !Task.isCancelled {
            let hasVehicles = await loadVehicles(in: region)
            if !hasStops { hasStops = await loadStops(in: region) }
            // An error goes away once loading works again.
            if hasStops, hasVehicles, !Task.isCancelled, status != nil { status = nil }
            try? await Task.sleep(for: .seconds(15))
        }
    }

    private func loadStops(in region: MKCoordinateRegion) async -> Bool {
        let center = Coordinate(latitude: region.center.latitude, longitude: region.center.longitude)
        // Half the diagonal of the region, in metres (1° latitude ≈ 111 km).
        let radius = Int(111_000 * hypot(region.span.latitudeDelta, region.span.longitudeDelta * 0.61) / 2)
        do {
            stops = try await client.nearbyStops(near: center, results: 80, maxDistance: max(300, radius))
            return true
        } catch is CancellationError {
        } catch {
            status = error.localizedDescription
        }
        return false
    }

    private func loadVehicles(in region: MKCoordinateRegion) async -> Bool {
        let halfLat = region.span.latitudeDelta / 2
        let halfLon = region.span.longitudeDelta / 2
        do {
            vehicles = try await client.radar(
                north: region.center.latitude + halfLat,
                west: region.center.longitude - halfLon,
                south: region.center.latitude - halfLat,
                east: region.center.longitude + halfLon
            )
            return true
        } catch is CancellationError {
        } catch {
            status = error.localizedDescription
        }
        return false
    }
}

/// An equatable stand-in for a map region, rounded so tiny camera moves don't reload.
private struct RegionKey: Equatable {
    var lat: Int, lon: Int, span: Int

    init(_ region: MKCoordinateRegion?) {
        lat = Int(((region?.center.latitude ?? 0) * 2000).rounded())
        lon = Int(((region?.center.longitude ?? 0) * 2000).rounded())
        span = Int(((region?.span.latitudeDelta ?? 0) * 2000).rounded())
    }
}
