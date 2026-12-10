import MapKit
import SwiftUI
import UIKit

struct ContentView: View {
    @EnvironmentObject private var store: PinLockStore

    @State private var cameraPosition: MapCameraPosition = .region(
        MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060),
            span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
        )
    )
    @State private var selectedCoord = CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)

    @State private var searchQuery = ""
    @State private var searchResults: [MKMapItem] = []
    @State private var isSearching = false

    @State private var showSetup = false
    @State private var showFavorites = false
    @State private var showCoordSheet = false
    @State private var showSaveFavAlert = false
    @State private var newFavName = ""
    @State private var manualLatText = ""
    @State private var manualLngText = ""

    private var isLockActive: Bool {
        store.status.state != "idle"
    }

    var body: some View {
        ZStack {
            MapReader { proxy in
                Map(position: $cameraPosition) {
                    UserAnnotation()

                    Annotation("Target", coordinate: selectedCoord) {
                        VStack(spacing: 2) {
                            Image(systemName: store.status.state == "locked" ? "lock.fill" : "mappin.circle.fill")
                                .font(.title2)
                                .foregroundStyle(.white)
                                .padding(8)
                                .background(store.status.state == "locked" ? Color.green : Color.red)
                                .clipShape(Circle())
                                .shadow(radius: 4)
                        }
                    }
                }
                .mapStyle(.standard(elevation: .realistic))
                .onTapGesture { screenPoint in
                    if let coord = proxy.convert(screenPoint, from: .local) {
                        selectedCoord = coord
                        searchResults = []
                    }
                }
            }
            .ignoresSafeArea()

            VStack(spacing: 10) {
                topBar
                searchBar
                if !searchResults.isEmpty {
                    searchResultsList
                }
                Spacer()
                if !store.status.has_pairing_file || store.status.pairing_mode == "legacy_lockdown" {
                    setupReminderBanner
                }
                bottomPanel
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .sheet(isPresented: $showSetup) {
            SetupView()
                .environmentObject(store)
        }
        .sheet(isPresented: $showFavorites) {
            favoritesSheet
        }
        .sheet(isPresented: $showCoordSheet) {
            manualCoordinatesSheet
        }
        .alert("Save Favorite Location", isPresented: $showSaveFavAlert) {
            TextField("Label (e.g. Home, Work)", text: $newFavName)
            Button("Save") {
                store.addFavorite(name: newFavName, coordinate: selectedCoord)
                newFavName = ""
            }
            Button("Cancel", role: .cancel) {
                newFavName = ""
            }
        }
        .alert("PinLock", isPresented: Binding(
            get: { store.alertMessage != nil },
            set: { if !$0 { store.alertMessage = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.alertMessage ?? "")
        }
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            statusPill

            Spacer()

            Button {
                manualLatText = String(format: "%.6f", selectedCoord.latitude)
                manualLngText = String(format: "%.6f", selectedCoord.longitude)
                showCoordSheet = true
            } label: {
                Image(systemName: "number.square.fill")
                    .font(.title3)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }

            Button {
                showFavorites = true
            } label: {
                Image(systemName: "star.fill")
                    .font(.title3)
                    .foregroundStyle(.yellow)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }

            Button {
                showSetup = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.title3)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
    }

    private var statusPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusColor)
                .frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(statusTitle)
                    .font(.caption.bold())
                if let live = store.liveCoordinate {
                    Text(String(format: "iOS GPS: %.4f, %.4f", live.latitude, live.longitude))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text(store.status.message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
    }

    private var statusColor: Color {
        switch store.status.state {
        case "locked": return .green
        case "connecting", "mounting_ddi", "starting_vpn": return .orange
        case "error": return .red
        default: return .gray
        }
    }

    private var statusTitle: String {
        switch store.status.state {
        case "locked": return "Location Locked"
        case "pairing": return "Pairing..."
        case "starting_vpn": return "Starting WireGuard..."
        case "connecting": return "Connecting..."
        case "mounting_ddi": return "Mounting DDI..."
        case "error": return "Reconnecting / Error"
        default: return "Real GPS (Idle)"
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("Search city, address, or place...", text: $searchQuery)
                .textInputAutocapitalization(.words)
                .submitLabel(.search)
                .onSubmit {
                    runSearch()
                }
            if isSearching {
                ProgressView()
                    .scaleEffect(0.8)
            } else if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    searchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var searchResultsList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(searchResults.enumerated()), id: \.offset) { _, item in
                    Button {
                        selectSearchResult(item)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name ?? "Unknown Place")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            if let subtitle = item.placemark.title {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }
                    Divider()
                }
            }
        }
        .frame(maxHeight: 200)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private var setupReminderBanner: some View {
        Button {
            showSetup = true
        } label: {
            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.yellow)
                Text(
                    store.status.pairing_mode == "legacy_lockdown"
                        ? "iOS 27 needs Remote Pairing (.rppairing) — open Setup"
                        : "Setup needed: Import pairing file & WireGuard config"
                )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("Open Setup")
                    .font(.caption.bold())
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Selected Pin (tap map to move)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(format: "%.6f, %.6f", selectedCoord.latitude, selectedCoord.longitude))
                        .font(.subheadline.monospacedDigit().bold())
                }
                Spacer()
                Button {
                    showSaveFavAlert = true
                } label: {
                    Label("Save", systemImage: "star")
                        .font(.caption.bold())
                }
                .buttonStyle(.bordered)

                Button {
                    UIPasteboard.general.string = String(format: "%.6f, %.6f", selectedCoord.latitude, selectedCoord.longitude)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption.bold())
                }
                .buttonStyle(.bordered)
            }

            if store.status.state == "error" {
                Text(store.status.message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Button {
                    store.lockLocation(selectedCoord)
                } label: {
                    Label(
                        store.status.state == "locked" ? "Move Locked Location" : "Lock Location Here",
                        systemImage: "lock.fill"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)

                if isLockActive {
                    Button(role: .destructive) {
                        store.resetLocation()
                    } label: {
                        Label("Reset", systemImage: "location.slash.fill")
                            .font(.headline)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
    }

    private var favoritesSheet: some View {
        NavigationStack {
            List {
                if store.favorites.isEmpty {
                    Text("No saved locations yet. Tap Save on the bottom card to bookmark any pin.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.favorites) { fav in
                        Button {
                            let coord = CLLocationCoordinate2D(latitude: fav.latitude, longitude: fav.longitude)
                            movePinAndCamera(to: coord)
                            showFavorites = false
                        } label: {
                            VStack(alignment: .leading) {
                                Text(fav.name)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(String(format: "%.6f, %.6f", fav.latitude, fav.longitude))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: store.removeFavorites)
                }
            }
            .navigationTitle("Saved Locations")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { showFavorites = false }
                }
            }
        }
    }

    private var manualCoordinatesSheet: some View {
        NavigationStack {
            Form {
                Section("Enter Coordinates (WGS-84)") {
                    TextField("Latitude (-90 to 90)", text: $manualLatText)
                        .keyboardType(.numbersAndPunctuation)
                    TextField("Longitude (-180 to 180)", text: $manualLngText)
                        .keyboardType(.numbersAndPunctuation)
                }
                Section {
                    Button("Jump to Coordinates") {
                        if let lat = Double(manualLatText.trimmingCharacters(in: .whitespaces)),
                           let lng = Double(manualLngText.trimmingCharacters(in: .whitespaces)),
                           (-90.0...90.0).contains(lat),
                           (-180.0...180.0).contains(lng)
                        {
                            movePinAndCamera(to: CLLocationCoordinate2D(latitude: lat, longitude: lng))
                            showCoordSheet = false
                        } else {
                            store.alertMessage = "Enter valid numbers: Latitude [-90..90], Longitude [-180..180]."
                        }
                    }
                }
            }
            .navigationTitle("Coordinates")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { showCoordSheet = false }
                }
            }
        }
    }

    private func runSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        isSearching = true
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = query
        MKLocalSearch(request: req).start { response, _ in
            DispatchQueue.main.async {
                isSearching = false
                searchResults = response?.mapItems ?? []
            }
        }
    }

    private func selectSearchResult(_ item: MKMapItem) {
        let coord = item.placemark.coordinate
        movePinAndCamera(to: coord)
        searchResults = []
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func movePinAndCamera(to coord: CLLocationCoordinate2D) {
        selectedCoord = coord
        cameraPosition = .region(
            MKCoordinateRegion(
                center: coord,
                span: MKCoordinateSpan(latitudeDelta: 0.04, longitudeDelta: 0.04)
            )
        )
    }
}
