import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var cameraPosition: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selectedCoord: CLLocationCoordinate2D?
    @State private var visibleRegion: MKCoordinateRegion?
    @State private var hasCenteredInitially = false
    @State private var mapStyleChoice: MapStyleChoice = .standard

    @State private var searchQuery = ""
    @State private var searchCompleter = MapSearchCompleter()
    @State private var searchResults: [MKMapItem] = []
    @State private var isSearching = false
    @State private var hasSearchedWithNoResults = false

    @State private var pendingTapTask: Task<Void, Never>?
    @State private var cameraIdleTask: Task<Void, Never>?
    @State private var isCameraMoving = false
    @State private var lastTapTimestamp: Date = .distantPast
    @State private var lastCommittedTapTime: Date = .distantPast
    @State private var previousSelectedCoord: CLLocationCoordinate2D?
    @State private var previousPlaceName: String?

    @State private var activeSheet: ActiveSheet?
    @State private var showSaveFavoriteAlert = false
    @State private var newFavoriteName = ""

    @State private var topChromeFrame: CGRect = .zero
    @State private var floatingControlsFrame: CGRect = .zero
    @State private var bottomCardFrame: CGRect = .zero
    @State private var lastUIInteractionTime: Date = .distantPast

    private var lockedCoordinate: CLLocationCoordinate2D? {
        guard store.isLocked,
              let lat = store.status.locked_lat,
              let lng = store.status.locked_lng
        else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private var showSeparateSelectedPin: Bool {
        guard let selectedCoord else { return false }
        return !store.isCoordinateAlreadyLocked(selectedCoord)
    }

    private var isSearchDropdownOpen: Bool {
        !searchResults.isEmpty || !searchCompleter.suggestions.isEmpty || hasSearchedWithNoResults
    }

    var body: some View {
        ZStack {
            mapLayer

            VStack(spacing: PinLockDesign.Spacing.xSmall) {
                topChrome
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { newFrame in
                        topChromeFrame = newFrame
                    }

                Spacer()

                HStack {
                    Spacer()
                    floatingMapControls
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { newFrame in
                            floatingControlsFrame = newFrame
                        }
                }

                BottomActionCard(
                    selectedCoord: selectedCoord,
                    onUIInteraction: {
                        registerUIInteraction()
                    },
                    onRequestSaveFavorite: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        newFavoriteName = store.selectedPlaceName ?? ""
                        showSaveFavoriteAlert = true
                    },
                    onSelectCurrentLocation: {
                        registerUIInteraction()
                        recenterAndSelectCurrent()
                    },
                    onOpenFavorites: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .favorites
                    },
                    onOpenCoordinates: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .coordinates
                    },
                    onOpenSetup: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .onboarding
                    },
                    onOpenSettings: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .settings
                    }
                )
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { newFrame in
                    bottomCardFrame = newFrame
                }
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
            TextField("Name (e.g. Home, Office, Cafe)", text: $newFavoriteName)
            Button("Save") {
                if let coord = selectedCoord {
                    store.addFavorite(name: newFavoriteName, coordinate: coord)
                }
                newFavoriteName = ""
            }
            Button("Cancel", role: .cancel) {
                newFavoriteName = ""
            }
        } message: {
            Text("Saved places let you lock with one tap—even without cell service.")
        }
        .onAppear {
            centerInitiallyIfNeeded()
            if !store.isReadyToLock && !store.hasSeenOnboarding {
                activeSheet = .onboarding
            }
        }
        .onChange(of: store.liveCoordinateVersion) { _, _ in
            centerInitiallyIfNeeded()
        }
        .onChange(of: store.status.state) { oldState, newState in
            if oldState == "resetting" && newState == "idle" {
                selectedCoord = nil
                store.selectedPlaceName = nil
                store.cancelPendingGeocode()
                hasCenteredInitially = false
                centerInitiallyIfNeeded()
            }
        }
        .task(id: searchQuery) {
            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, store.isOnline else {
                searchCompleter.clear()
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            hasSearchedWithNoResults = false
            searchResults = []
            searchCompleter.update(query: trimmed, region: visibleRegion)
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

                if showSeparateSelectedPin, let selectedCoord {
                    Annotation("Target Pin", coordinate: selectedCoord, anchor: .bottom) {
                        MapPinView(
                            variant: .selected(isBusy: store.isBusy),
                            label: store.selectedPlaceName ?? "Pin"
                        )
                    }
                }
            }
            .mapStyle(mapStyleChoice.mapStyle)
            .mapControls {
                MapCompass()
                MapScaleView()
            }
            .onMapCameraChange(frequency: .continuous) { context in
                visibleRegion = context.region
                isCameraMoving = true
                pendingTapTask?.cancel()
                pendingTapTask = nil

                // If user started a slow double-tap or one-finger drag zoom right after a tap committed, revert that accidental pin.
                if Date().timeIntervalSince(lastCommittedTapTime) < 0.38 {
                    selectedCoord = previousSelectedCoord
                    store.selectedPlaceName = previousPlaceName
                    store.cancelPendingGeocode()
                    lastCommittedTapTime = .distantPast
                }

                cameraIdleTask?.cancel()
                cameraIdleTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    isCameraMoving = false
                }
            }
            .onTapGesture(coordinateSpace: .global) { globalPoint in
                handleRawMapTap(globalPoint: globalPoint, proxy: proxy)
            }
        }
        .ignoresSafeArea()
    }

    private var topChrome: some View {
        VStack(spacing: PinLockDesign.Spacing.xSmall) {
            topBar

            if let toast = store.activeToast {
                ToastBannerView(toast: toast) {
                    registerUIInteraction()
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
                suggestions: $searchCompleter.suggestions,
                results: $searchResults,
                isSearching: $isSearching,
                hasSearchedWithNoResults: $hasSearchedWithNoResults,
                onSubmitSearch: {
                    registerUIInteraction()
                    runSearch()
                },
                onSelectSuggestion: { completion in
                    registerUIInteraction()
                    selectSuggestion(completion)
                },
                onSelectResult: { item in
                    registerUIInteraction()
                    selectSearchResult(item)
                },
                onClearSearch: {
                    registerUIInteraction()
                    clearSearch()
                },
                onOpenOfflineHelpers: { sheet in
                    registerUIInteraction()
                    store.selectionHaptic += 1
                    activeSheet = sheet
                }
            )
        }
    }

    @ViewBuilder
    private var floatingMapControls: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: PinLockDesign.Layout.glassContainerSpacing) {
                    mapControlButtonsColumn
                }
            } else {
                mapControlButtonsColumn
            }
        }
        .background {
            Color.clear
                .contentShape(Capsule())
                .padding(-4)
                .onTapGesture {
                    registerUIInteraction()
                }
        }
    }

    private var mapControlButtonsColumn: some View {
        VStack(spacing: PinLockDesign.Layout.glassContainerSpacing) {
            PinLockCircleIconButton(
                title: mapStyleChoice.title,
                systemImage: mapStyleChoice.iconName
            ) {
                registerUIInteraction()
                mapStyleChoice = mapStyleChoice.next
                store.selectionHaptic += 1
                store.showToast(mapStyleChoice.title, icon: mapStyleChoice.iconName, style: .info)
            }
            .accessibilityHint("Switch between Standard, Hybrid, and Satellite map")

            if let locked = lockedCoordinate {
                PinLockCircleIconButton(
                    title: "Jump to locked pin",
                    systemImage: "lock.fill",
                    tint: .green
                ) {
                    registerUIInteraction()
                    store.selectionHaptic += 1
                    movePinAndCamera(to: locked)
                    store.showToast("Centered on Locked Pin", icon: "lock.fill", style: .success)
                }
                .accessibilityHint("Center map on your active locked location")
            }

            PinLockCircleIconButton(
                title: "Recenter on my location",
                systemImage: "location.fill",
                tint: .blue
            ) {
                registerUIInteraction()
                recenterOnUser()
            }
            .accessibilityHint("Center map on your current GPS location")
        }
    }

    private var topBar: some View {
        HStack(spacing: PinLockDesign.Spacing.xSmall) {
            StatusPillView {
                registerUIInteraction()
                store.selectionHaptic += 1
                activeSheet = store.isReadyToLock ? .settings : .onboarding
            }

            Spacer(minLength: PinLockDesign.Spacing.xSmall)

            topActionButtons
        }
    }

    @ViewBuilder
    private var topActionButtons: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: PinLockDesign.Layout.glassContainerSpacing) {
                    actionButtonRow
                }
            } else {
                actionButtonRow
            }
        }
        .background {
            Color.clear
                .contentShape(Capsule())
                .padding(-4)
                .onTapGesture {
                    registerUIInteraction()
                }
        }
    }

    private var actionButtonRow: some View {
        HStack(spacing: PinLockDesign.Layout.glassContainerSpacing) {
            PinLockCircleIconButton(
                title: "Enter coordinates",
                systemImage: "number"
            ) {
                registerUIInteraction()
                store.selectionHaptic += 1
                activeSheet = .coordinates
            }
            .accessibilityHint("Type or paste latitude and longitude")

            PinLockCircleIconButton(
                title: "Saved places",
                systemImage: "star.fill",
                tint: .yellow
            ) {
                registerUIInteraction()
                store.selectionHaptic += 1
                activeSheet = .favorites
            }
            .overlay(alignment: .topTrailing) {
                if !store.favorites.isEmpty {
                    Text("\(min(store.favorites.count, 99))")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.blue, in: Capsule())
                        .offset(x: 4, y: -4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint("\(store.favorites.count) saved places")

            PinLockCircleIconButton(
                title: "Settings",
                systemImage: "gearshape.fill"
            ) {
                registerUIInteraction()
                store.selectionHaptic += 1
                activeSheet = .settings
            }
            .overlay(alignment: .topTrailing) {
                if store.needsSetupAttention {
                    Circle()
                        .fill(.orange)
                        .frame(width: 11, height: 11)
                        .overlay {
                            Circle().strokeBorder(.white, lineWidth: 1.5)
                        }
                        .offset(x: 2, y: -2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityHint(store.needsSetupAttention ? "Setup attention needed" : "Open settings and help")
        }
    }

    private func centerInitiallyIfNeeded() {
        guard !hasCenteredInitially else { return }
        if let locked = lockedCoordinate {
            hasCenteredInitially = true
            selectedCoord = locked
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: locked,
                    span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
                )
            )
            store.resolvePlaceName(for: locked)
        } else if let live = store.liveCoordinate {
            hasCenteredInitially = true
            cameraPosition = .region(
                MKCoordinateRegion(
                    center: live,
                    span: MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.025)
                )
            )
        }
    }

    private func recenterOnUser() {
        store.selectionHaptic += 1
        hasCenteredInitially = true
        if store.locationAuthStatus == .denied || store.locationAuthStatus == .restricted {
            store.warningHaptic += 1
            store.showToast("Location Permission Needed", subtitle: "Allow Location access in Settings to recenter", icon: "location.slash", style: .warning)
            return
        }
        store.keepAlive.requestLocationPermission()
        if let live = store.liveCoordinate {
            let region = MKCoordinateRegion(
                center: live,
                span: MKCoordinateSpan(latitudeDelta: 0.025, longitudeDelta: 0.025)
            )
            animateCamera(to: .region(region))
            store.showToast("Centered on Location", icon: "location.fill", style: .info)
        } else {
            animateCamera(to: .userLocation(fallback: .automatic))
            store.showToast("Centering…", icon: "location.fill", style: .info)
        }
    }

    private func recenterAndSelectCurrent() {
        guard let live = store.liveCoordinate else {
            recenterOnUser()
            return
        }
        store.selectionHaptic += 1
        movePinAndCamera(to: live)
    }

    private func registerUIInteraction() {
        lastUIInteractionTime = Date()
        pendingTapTask?.cancel()
        pendingTapTask = nil
    }

    private func isPointInsideChrome(_ globalPoint: CGPoint) -> Bool {
        let frames = [topChromeFrame, floatingControlsFrame, bottomCardFrame]
        return frames.contains { rect in
            !rect.isEmpty && rect.insetBy(dx: -8, dy: -8).contains(globalPoint)
        }
    }

    private func handleRawMapTap(globalPoint: CGPoint, proxy: MapProxy) {
        if isPointInsideChrome(globalPoint) {
            return
        }

        if Date().timeIntervalSince(lastUIInteractionTime) < 0.35 {
            return
        }

        if isSearchDropdownOpen {
            searchResults = []
            searchCompleter.suggestions = []
            hasSearchedWithNoResults = false
            dismissKeyboard()
            return
        }

        if isCameraMoving {
            return
        }

        let now = Date()
        if now.timeIntervalSince(lastTapTimestamp) < 0.30 {
            // Double-tap zoom in progress — cancel/revert any pin from tap 1.
            pendingTapTask?.cancel()
            pendingTapTask = nil
            lastTapTimestamp = now
            if now.timeIntervalSince(lastCommittedTapTime) < 0.38 {
                selectedCoord = previousSelectedCoord
                store.selectedPlaceName = previousPlaceName
                store.cancelPendingGeocode()
                lastCommittedTapTime = .distantPast
            }
            return
        }

        guard let coord = proxy.convert(globalPoint, from: .global) else { return }
        lastTapTimestamp = now
        pendingTapTask?.cancel()
        pendingTapTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, !isCameraMoving else { return }
            previousSelectedCoord = selectedCoord
            previousPlaceName = store.selectedPlaceName
            lastCommittedTapTime = Date()
            commitMapTap(coord)
        }
    }

    private func commitMapTap(_ coord: CLLocationCoordinate2D) {
        hasCenteredInitially = true
        selectedCoord = coord
        searchResults = []
        searchCompleter.suggestions = []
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
            searchCompleter.suggestions = []
            hasSearchedWithNoResults = true
            store.warningHaptic += 1
            return
        }

        isSearching = true
        hasSearchedWithNoResults = false
        searchCompleter.suggestions = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let visibleRegion {
            request.region = visibleRegion
        }
        MKLocalSearch(request: request).start { response, _ in
            Task { @MainActor in
                isSearching = false
                let items = response?.mapItems ?? []
                searchResults = items
                hasSearchedWithNoResults = items.isEmpty
            }
        }
    }

    private func selectSuggestion(_ completion: MKLocalSearchCompletion) {
        isSearching = true
        hasSearchedWithNoResults = false
        searchCompleter.suggestions = []
        dismissKeyboard()
        Task { @MainActor in
            let resolved = await searchCompleter.resolve(completion)
            isSearching = false
            if let item = resolved {
                selectSearchResult(item)
            } else {
                store.errorHaptic += 1
                store.showToast("Could Not Load Place", subtitle: "Check connection and try again", icon: "exclamationmark.triangle.fill", style: .error)
            }
        }
    }

    private func selectSearchResult(_ item: MKMapItem) {
        let coord = item.placemark.coordinate
        let name = item.name ?? "Selected Place"
        movePinAndCamera(to: coord, placeName: name)
        searchResults = []
        searchCompleter.suggestions = []
        hasSearchedWithNoResults = false
        store.selectionHaptic += 1
        store.showToast("Selected \(name)", subtitle: "Tap Lock Location Here to pin GPS", icon: "mappin.and.ellipse", style: .info)
        dismissKeyboard()
    }

    private func clearSearch() {
        searchQuery = ""
        searchResults = []
        searchCompleter.clear()
        hasSearchedWithNoResults = false
        store.selectionHaptic += 1
        dismissKeyboard()
    }

    private func movePinAndCamera(to coord: CLLocationCoordinate2D, placeName: String? = nil) {
        hasCenteredInitially = true
        selectedCoord = coord
        store.resolvePlaceName(for: coord, knownName: placeName)
        let region = MKCoordinateRegion(
            center: coord,
            span: MKCoordinateSpan(latitudeDelta: 0.03, longitudeDelta: 0.03)
        )
        animateCamera(to: .region(region))
    }

    private func animateCamera(to position: MapCameraPosition) {
        if reduceMotion {
            cameraPosition = position
        } else {
            withAnimation(PinLockDesign.smoothAnimation) {
                cameraPosition = position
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
