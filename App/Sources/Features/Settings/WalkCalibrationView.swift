import SwiftUI
import TransitKit

/// Sets the walking speed from a walk the user timed: how far, and how long it took.
struct WalkCalibrationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(WalkingStore.self) private var walking

    @State private var distance: Int
    @State private var minutes = 0
    @State private var seconds = 0

    init(distance: Int? = nil) {
        _distance = State(initialValue: distance ?? 500)
    }

    private var result: WalkingSpeed? {
        WalkingSpeed(distance: Double(distance), duration: TimeInterval(minutes * 60 + seconds))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Stepper(value: $distance, in: 50...5000, step: 50) {
                        LabeledContent("Distance", value: "\(distance) m")
                    }
                    Stepper(value: $minutes, in: 0...90) {
                        LabeledContent("Minutes", value: "\(minutes)")
                    }
                    Stepper(value: $seconds, in: 0...55, step: 5) {
                        LabeledContent("Seconds", value: "\(seconds)")
                    }
                } header: {
                    Text("A walk you took")
                } footer: {
                    Text("Enter how far the walk was and how long it took you, door to door without stops.")
                }

                Section {
                    if let result {
                        LabeledContent("Your speed", value: result.label)
                            .accessibilityIdentifier("calibratedSpeed")
                        LabeledContent("300 m takes you", value: Format.duration(result.duration(forMeters: 300)))
                    } else {
                        Text("That doesn't look like walking. Check the distance and the time.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .onAppear {
                // Start from what the current speed predicts, so the numbers are plausible.
                let predicted = Int(walking.speed.duration(forMeters: Double(distance)).rounded())
                minutes = predicted / 60
                seconds = (predicted % 60) / 5 * 5
            }
            .navigationTitle("Time a walk")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") {
                        if let result { walking.speed = result }
                        dismiss()
                    }
                    .disabled(result == nil)
                    .accessibilityIdentifier("useCalibration")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
