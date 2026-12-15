import SwiftUI
import TransitKit

/// Why the connections are in this order: each one's cost, part by part. Lower comes first.
struct RankingExplanationView: View {
    @Environment(\.dismiss) private var dismiss
    let journeys: [Journey]
    let scores: [String: JourneyRanking.Score]
    var arriveBy = false
    var weatherOn = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(arriveBy
                         ? "Each connection gets a cost in minutes; the lowest comes first. For \"arrive by\", leaving as late as possible counts most, then the time on the way, walking, changes and what you took before."
                         : "Each connection gets a cost in minutes; the lowest comes first. Arriving early counts most, then the time on the way, walking, changes and what you took before.")
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(Array(journeys.enumerated()), id: \.element.id) { index, journey in
                    if let score = scores[journey.id] {
                        Section {
                            breakdown(score)
                        } header: {
                            header(index: index, journey: journey, score: score)
                        }
                    }
                }
                Section("Weights") {
                    weight(arriveBy ? "A minute leaving earlier" : "A minute arriving later", JourneyRanking.Weight.priority)
                    weight("A minute on the way", JourneyRanking.Weight.travel)
                    weight("A minute walking", JourneyRanking.Weight.walking)
                    weight("A change", JourneyRanking.Weight.change)
                    weight("A minute walking in rain or on ice", JourneyRanking.Weight.weather)
                    weight("You took this before", -JourneyRanking.Weight.tookBefore)
                    weight("Part of your usual way", -JourneyRanking.Weight.partOfUsual)
                    Text("A connection with a cancelled ride goes after all the others. On equal cost the shorter trip goes first.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .navigationTitle("Why this order")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func header(index: Int, journey: Journey, score: JourneyRanking.Score) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(index + 1). \(Format.time(journey.departure)) – \(Format.time(journey.arrival))")
                    .font(.headline)
                Spacer()
                Text(score.cancelled ? "last" : Self.number(score.total))
                    .font(.headline.monospacedDigit())
            }
            Text(journey.transitLegs.compactMap { $0.line?.name }.joined(separator: " › "))
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.primary)
        .textCase(nil)
    }

    @ViewBuilder private func breakdown(_ score: JourneyRanking.Score) -> some View {
        if score.cancelled {
            Label("A ride is cancelled, so it goes last", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
                .fixedSize(horizontal: false, vertical: true)
        }
        row(arriveBy ? "Leaves \(Self.minutes(score.priorityMinutes)) before the latest"
                     : "Arrives \(Self.minutes(score.priorityMinutes)) after the earliest", score.priority)
        row("\(Self.minutes(score.travelMinutes)) on the way", score.travel)
        row("\(Self.minutes(score.walkingMinutes)) walking", score.walking)
        row(score.changeCount == 1 ? "1 change" : "\(score.changeCount) changes", score.changes)
        if weatherOn {
            row("\(Self.minutes(score.weatherMinutes)) walking in rain or on ice", score.weather)
        }
        if score.learned != 0 {
            row(score.learnedTag ?? "Taken before", score.learned)
        }
    }

    private func row(_ label: String, _ value: Double) -> some View {
        LabeledContent {
            Text(Self.signed(value)).monospacedDigit()
                .foregroundStyle(value < 0 ? Color.green : Color.secondary)
        } label: {
            Text(label).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }

    private func weight(_ label: String, _ value: Double) -> some View {
        LabeledContent {
            Text(Self.signed(value)).monospacedDigit()
        } label: {
            Text(label).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
    }

    static func number(_ value: Double) -> String { String(format: "%.1f", value) }

    static func signed(_ value: Double) -> String {
        value < 0 ? String(format: "−%.1f", -value) : String(format: "+%.1f", value)
    }

    static func minutes(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        return rounded == 1 ? "1 min" : "\(rounded) min"
    }
}
