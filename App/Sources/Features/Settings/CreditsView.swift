import SwiftUI
import TransitKit

/// Where Flink's data comes from, with the licences that ask to be credited.
struct CreditsView: View {
    @Environment(ExitStore.self) private var exits

    var body: some View {
        List {
            Section {
                credit(
                    title: "VBB and BVG",
                    detail: "Timetables, real-time departures, delays, trip planning and vehicle positions for Berlin and Brandenburg.",
                    links: [("vbb.de", "https://www.vbb.de"), ("bvg.de", "https://www.bvg.de")]
                )
                credit(
                    title: "transport.rest",
                    detail: "The free, community-run BVG and VBB APIs that Flink uses to read that data (v6.bvg.transport.rest and v6.vbb.transport.rest), built on hafas-client.",
                    links: [("transport.rest", "https://transport.rest"), ("hafas-client", "https://github.com/public-transport/hafas-client")]
                )
            } header: {
                Text("Timetable data")
            }

            Section {
                credit(
                    title: "© OpenStreetMap contributors",
                    detail: "Platforms, stairs, escalators, lifts and station entrances, used for the boarding advice; escalator positions at stations; bus and ferry lines with their stops. Available under the Open Database License (ODbL).",
                    links: [("openstreetmap.org/copyright", "https://www.openstreetmap.org/copyright")]
                )
                if exits.attribution?.contains("Deutsche Bahn") == true {
                    credit(
                        title: "Deutsche Bahn AG",
                        detail: "Lifts and escalators at S-Bahn and regional stations from the FaSta API, under CC BY 4.0.",
                        links: [("developers.deutschebahn.com", "https://developers.deutschebahn.com")]
                    )
                }
                credit(
                    title: "accessibility.cloud (Sozialhelden)",
                    detail: "Live status of lifts and escalators, when you add an app token in Settings. The licence depends on each data source; most are open data.",
                    links: [("accessibility.cloud", "https://www.accessibility.cloud")]
                )
                credit(
                    title: "Wikipedia",
                    detail: "The list of Berlin bus lines, from the article \"Busverkehr in Berlin\" (as of 13 December 2026), under CC BY-SA 4.0. Used for the lines you have ridden in your trips.",
                    links: [("de.wikipedia.org", "https://de.wikipedia.org/wiki/Busverkehr_in_Berlin")]
                )
                credit(
                    title: "Verkehrsverbund Berlin-Brandenburg (VBB)",
                    detail: "The streets each station exit leads to (CC BY 4.0), and stops of bus and ferry lines missing from OpenStreetMap, from the VBB timetable file.",
                    links: [("vbb.de", "https://www.vbb.de")]
                )
                credit(
                    title: "Deutscher Wetterdienst (DWD) · Bright Sky",
                    detail: "Warnings of black ice, snow and frost, from the German Weather Service's open data, served by the Bright Sky API.",
                    links: [("brightsky.dev", "https://brightsky.dev"), ("dwd.de", "https://www.dwd.de")]
                )
                credit(
                    title: "Apple Weather",
                    detail: "The rain forecast for the next hour, when this install may use WeatherKit.",
                    links: [("Apple Weather legal attribution", WeatherKitSource.attributionURL.absoluteString)]
                )
                credit(
                    title: "Open-Meteo",
                    detail: "Rain forecasts for walking hints, from open weather data including the German Weather Service (DWD). Free for non-commercial use, under CC BY 4.0.",
                    links: [("open-meteo.com", "https://open-meteo.com")]
                )
                if let date = exits.generatedAt {
                    LabeledContent("Exit data updated", value: date.formatted(date: .abbreviated, time: .omitted))
                }
            } header: {
                Text("Platform exits")
            } footer: {
                Text("Wrong exit data can be fixed in Settings › Advanced › Exits by platform, or in OpenStreetMap itself, which helps everyone.")
            }

            Section {
                credit(
                    title: "Apple Maps",
                    detail: "Maps in Explore and in connections. Map data from Apple and its partners; see Legal in the corner of each map.",
                    links: []
                )
            } header: {
                Text("Maps")
            }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("credits")
    }

    private func credit(title: String, detail: String, links: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.footnote).foregroundStyle(.secondary)
            ForEach(links, id: \.1) { label, url in
                if let destination = URL(string: url) {
                    Link(label, destination: destination).font(.footnote)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
