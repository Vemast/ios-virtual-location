import MapKit
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
    @State private var hasSearchedWithNoResults = false

    @State private var activeSheet: ActiveSheet?
    @State private var showSaveFavoriteAlert = false
    @State private var newFavoriteName = ""

    private var lockedCoordinate: CLLocationCoordinate2D? {
        guard store.isLocked,
              let lat = store.status.locked_lat,
              let lng = store.status.locked_lng
        else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private var showSeparateSelectedPin: Bool {
        !store.isCoordinateAlreadyLocked(selectedCoord)
    }

    var body: some View {
        ZStack {
            mapLayer

            VStack(spacing: PinLockDesign.Spacing.xSmall) {
                topBar

                if let toast = store.activeToast {
                    ToastBannerView(toast: toast) {
                        dismissToastAnimated()
                    }
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .top).combined(with: .opacity)
                    )
                }

                SearchBarView(
                    query: $searchQuery,
                    results: $searchResults,
                    isSearching: $isSearching,
                    hasSearchedWithNoResults: $hasSearchedWithNoResults,
                    onSubmitSearch: runSearch,
                    onSelectResult: selectSearchResult,
                    onClearSearch: clearSearch,
                    onOpenOfflineHelpers: { sheet in
                        store.selectionHaptic += 1
                        activeSheet = sheet
                    }
                )

                Spacer()

                BottomActionCard(
                    selectedCoord: selectedCoord,
                    onRequestSaveFavorite: {
                        store.selectionHaptic += 1
                        newFavoriteName = store.selectedPlaceName ?? ""
                        showSaveFavoriteAlert = true
                    },
                    onOpenSetup: {
                        store.selectionHaptic += 1
                        activeSheet = .onboarding
                    },
                    onOpenSettings: {
                        store.selectionHaptic += 1
                        activeSheet = .settings
                    }
                )
            }
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.vertical, PinLockDesign.Spacing.xSmall)
            .animation(PinLockDesign.smoothAnimation, value: store.activeToast)
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .settings:
                SettingsView()
            case .onboarding:
                OnboardingView()
            case .favorites:
                FavoritesSheetView(
                    onSelect: { coord, name in
                        movePinAndCamera(to: coord, placeName: name)
                    },
                    onSelectAndLock: { coord, name in
                        movePinAndCamera(to: coord, placeName: name)
                        store.lockLocation(coord)
                    }
                )
            case .coordinates:
                CoordinatesSheetView(
                    initialCoordinate: selectedCoord,
                    onMovePin: { coord in
                        movePinAndCamera(to: coord)
                    },
                    onMoveAndLock: { coord in
                        movePinAndCamera(to: coord)
                        store.lockLocation(coord)
                    }
                )
            }
        }
        .alert("Save Place", isPresented: $showSaveFavoriteAlert) {
            TextField("Name (e.g. Home, Downtown)", text: $newFavoriteName)
            Button("Save") {
                store.addFavorite(name: newFavoriteName, coordinate: selectedCoord)
                newFavoriteName = ""
            }
            Button("Cancel", role: .cancel) {
                newFavoriteName = ""
            }
        } message: {
            Text("Saved places let you lock with one tap—even offline in the subway.")
        }
        .onAppear {
            if !store.isReadyToLock && !store.hasSeenOnboarding {
                activeSheet = .onboarding
            }
        }
        .sensoryFeedback(.success, trigger: store.successHaptic)
        .sensoryFeedback(.warning, trigger: store.warningHaptic)
        .sensoryFeedback(.error, trigger: store.errorHaptic)
        .sensoryFeedback(.selection, trigger: store.selectionHaptic)
    }

    private var mapLayer: some View {
        MapReader { proxy in
            Map(position: $cameraPosition) {
                UserAnnotation()

                if let lockedCoord = lockedCoordinate {
                    Annotation("Locked Location", coordinate: lockedCoord, anchor: .bottom) {
                        MapPinView(variant: .locked, label: "Locked")
                    }
                }

                if showSeparateSelectedPin {
                    Annotation("Target Pin", coordinate: selectedCoord, anchor: .bottom) {
                        MapPinView(
                            variant: .selected(isBusy: store.isBusy),
                            label: store.selectedPlaceName ?? "Pin"
                        )
                    }
                }
            }
            .mapStyle(.standard(elevation: .realistic))
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onTapGesture { screenPoint in
                guard let coord = proxy.convert(screenPoint, from: .local) else { return }
                handleMapTap(coord)
            }
        }
        .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            StatusPillView {
                store.selectionHaptic += 1
                activeSheet = store.isReadyToLock ? .settings : .onboarding
            }

            Spacer(minLength: PinLockDesign.Spacing.xSmall)

            topActionButtons
        }
    }

    @ViewBuilder
    private var topActionButtons: some View {
        if #available(iOS 26, *) {
            GlassEffectContainer(spacing: PinLockDesign.Layout.glassContainerSpacing) {
                actionButtonRow
            }
        } else {
            actionButtonRow
        }
    }

    private var actionButtonRow: some View {
        HStack(spacing: PinLockDesign.Layout.glassContainerSpacing) {
            Button("Enter coordinates", systemImage: "number") {
                store.selectionHaptic += 1
                activeSheet = .coordinates
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .foregroundStyle(.primary)
            .pinLockGlassCircleButton()
            .accessibilityHint("Type or paste latitude and longitude")

            Button("Saved places", systemImage: "star.fill") {
                store.selectionHaptic += 1
                activeSheet = .favorites
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .foregroundStyle(.yellow)
            .pinLockGlassCircleButton()
            .overlay(alignment: .topTrailing) {
                if !store.favorites.isEmpty {
                    Text("\(min(store.favorites.count, 99))")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.blue, in: Capsule())
                        .offset(x: 4, y: -4)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint("\(store.favorites.count) saved places")

            Button("Settings", systemImage: "gearshape.fill") {
                store.selectionHaptic += 1
                activeSheet = .settings
            }
            .labelStyle(.iconOnly)
            .font(.headline)
            .foregroundStyle(.primary)
            .pinLockGlassCircleButton()
            .overlay(alignment: .topTrailing) {
                if store.needsSetupAttention {
                    Circle()
                        .fill(.orange)
                        .frame(width: 11, height: 11)
                        .overlay {
                            Circle().strokeBorder(.white, lineWidth: 1.5)
                        }
                        .offset(x: 2, y: -2)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint(store.needsSetupAttention ? "Setup attention needed" : "Open settings and help")
        }
    }

    private func handleMapTap(_ coord: CLLocationCoordinate2D) {
        selectedCoord = coord
        searchResults = []
        hasSearchedWithNoResults = false
        store.selectionHaptic += 1
        store.resolvePlaceName(for: coord)
        dismissKeyboard()
    }

    private func runSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        if !store.isOnline {
            searchResults = []
            hasSearchedWithNoResults = true
            store.warningHaptic += 1
            return
        }

        isSearching = true
        hasSearchedWithNoResults = false
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        MKLocalSearch(request: request).start { response, _ in
            Task { @MainActor in
                isSearching = false
                let items = response?.mapItems ?? []
                searchResults = items
                hasSearchedWithNoResults = items.isEmpty
            }
        }
    }

    private func selectSearchResult(_ item: MKMapItem) {
        let coord = item.placemark.coordinate
        let name = item.name ?? "Selected Place"
        movePinAndCamera(to: coord, placeName: name)
        searchResults = []
        hasSearchedWithNoResults = false
        store.selectionHaptic += 1
        store.showToast("Selected \(name)", subtitle: "Tap Lock Location Here to pin GPS", icon: "mappin.and.ellipse", style: .info)
        dismissKeyboard()
    }

    private func clearSearch() {
        searchQuery = ""
        searchResults = []
        hasSearchedWithNoResults = false
        store.selectionHaptic += 1
        dismissKeyboard()
    }

    private func movePinAndCamera(to coord: CLLocationCoordinate2D, placeName: String? = nil) {
        selectedCoord = coord
        store.resolvePlaceName(for: coord, knownName: placeName)
        let region = MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(latitudeDelta: 0.035, longitudeDelta: 0.035)
        )
        if reduceMotion {
            cameraPosition = .region(region)
        } else {
            withAnimation(PinLockDesign.smoothAnimation) {
                cameraPosition = .region(region)
            }
        }
    }

    private func dismissToastAnimated() {
        if reduceMotion {
            store.dismissToast()
        } else {
            withAnimation(PinLockDesign.smoothAnimation) {
                store.dismissToast()
            }
        }
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}
