import CoreLocation
import SwiftUI
import UIKit

struct CoordinatesSheetView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var latText: String
    @State private var lngText: String
    @State private var pasteFeedback: String?

    let onMovePin: (CLLocationCoordinate2D) -> Void
    let onMoveAndLock: (CLLocationCoordinate2D) -> Void

    init(
        initialCoordinate: CLLocationCoordinate2D?,
        onMovePin: @escaping (CLLocationCoordinate2D) -> Void,
        onMoveAndLock: @escaping (CLLocationCoordinate2D) -> Void
    ) {
        if let initialCoordinate {
            _latText = State(initialValue: String(format: "%.6f", initialCoordinate.latitude))
            _lngText = State(initialValue: String(format: "%.6f", initialCoordinate.longitude))
        } else {
            _latText = State(initialValue: "")
            _lngText = State(initialValue: "")
        }
        self.onMovePin = onMovePin
        self.onMoveAndLock = onMoveAndLock
    }

    private var parsedCoordinate: CLLocationCoordinate2D? {
        guard let lat = Double(latText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let lng = Double(lngText.trimmingCharacters(in: .whitespacesAndNewlines)),
              (-90.0...90.0).contains(lat),
              (-180.0...180.0).contains(lng)
        else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private var validationError: String? {
        if latText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || lngText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return "Enter both latitude and longitude."
        }
        if parsedCoordinate == nil {
            return "Latitude must be between -90 and 90; Longitude between -180 and 180."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button("Paste Coordinates from Clipboard", systemImage: "doc.on.clipboard") {
                        pasteFromClipboard()
                    }
                    .tint(.blue)

                    if let pasteFeedback {
                        Label(pasteFeedback, systemImage: pasteFeedback.contains("Found") ? "checkmark.circle.fill" : "info.circle")
                            .font(.footnote)
                            .foregroundStyle(pasteFeedback.contains("Found") ? .green : .orange)
                    }
                } header: {
                    Text("Quick Paste")
                } footer: {
                    Text("Accepts pairs like 37.774900, -122.419400 copied from Apple Maps or Google Maps.")
                }

                Section {
                    LabeledContent("Latitude") {
                        TextField("37.774900", text: $latText)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                    }
                    LabeledContent("Longitude") {
                        TextField("-122.419400", text: $lngText)
                            .keyboardType(.numbersAndPunctuation)
                            .multilineTextAlignment(.trailing)
                            .font(.body.monospacedDigit())
                    }

                    if let validationError {
                        Label(validationError, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("Coordinates (WGS-84)")
                }

                Section {
                    Button {
                        guard let coord = parsedCoordinate else { return }
                        store.selectionHaptic += 1
                        store.showToast(
                            "Moved Pin",
                            subtitle: String(format: "%.5f, %.5f", coord.latitude, coord.longitude),
                            icon: "mappin",
                            style: .info
                        )
                        onMovePin(coord)
                        dismiss()
                    } label: {
                        Label("Move Pin Here", systemImage: "mappin.and.ellipse")
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .disabled(parsedCoordinate == nil)

                    Button {
                        guard let coord = parsedCoordinate else { return }
                        onMoveAndLock(coord)
                        dismiss()
                    } label: {
                        Label("Move Pin & Lock Now", systemImage: "lock.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.blue)
                    .disabled(parsedCoordinate == nil)
                }
            }
            .navigationTitle("Enter Coordinates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func pasteFromClipboard() {
        guard let raw = UIPasteboard.general.string else {
            store.warningHaptic += 1
            pasteFeedback = "Clipboard is empty."
            return
        }

        let pattern = #"[-+]?\d+(?:\.\d+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        let nsRange = NSRange(raw.startIndex..<raw.endIndex, in: raw)
        let matches = regex.matches(in: raw, range: nsRange)
        let numbers = matches.compactMap { match -> Double? in
            guard let range = Range(match.range, in: raw) else { return nil }
            return Double(raw[range])
        }

        if numbers.count >= 2,
           (-90.0...90.0).contains(numbers[0]),
           (-180.0...180.0).contains(numbers[1])
        {
            latText = String(format: "%.6f", numbers[0])
            lngText = String(format: "%.6f", numbers[1])
            store.selectionHaptic += 1
            pasteFeedback = String(format: "Found: %.5f, %.5f", numbers[0], numbers[1])
        } else {
            store.warningHaptic += 1
            pasteFeedback = "No valid coordinates found in clipboard."
        }
    }
}
