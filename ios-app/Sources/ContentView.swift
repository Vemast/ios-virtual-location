import CoreLocation
import MapKit
import SwiftUI
import UIKit

struct ContentView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var cameraPosition: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var selectedCoord: CLLocationCoordinate2D?
    @State private var mapStyleChoice: MapStyleChoice = .standard

    @State private var searchQuery = ""
    @State private var searchCompleter = MapSearchCompleter()
    @State private var searchResults: [MKMapItem] = []
    @State private var isSearching = false
    @State private var hasSearchedWithNoResults = false
    /// Coordinates or a map link recognized in `searchQuery`.
    @State private var directMatch: LocationInput?


    @State private var activeSheet: ActiveSheet?
    @State private var showSaveFavoriteAlert = false
    @State private var newFavoriteName = ""

    @FocusState private var isSearchFocused: Bool
    /// Gesture/camera bookkeeping that never affects rendering (see `MapInteractionState`).
    @State private var interaction = MapInteractionState()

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
        !searchResults.isEmpty || !searchCompleter.suggestions.isEmpty || hasSearchedWithNoResults || directMatch != nil
    }

    private var isSearchOverlayActive: Bool {
        isSearchFocused || isSearchDropdownOpen
    }

    var body: some View {
        ZStack {
            mapLayer

            VStack(spacing: PinLockDesign.Spacing.xSmall) {
                Spacer(minLength: 0)

                HStack {
                    Spacer()
                    floatingMapControls
                        .onGeometryChange(for: CGRect.self) { proxy in
                            proxy.frame(in: .global)
                        } action: { newFrame in
                            interaction.floatingControlsFrame = newFrame
                        }
                }

                BottomActionCard(
                    selectedCoord: selectedCoord,
                    onUIInteraction: {
                        registerUIInteraction()
                    },
                    onClearSelection: {
                        registerUIInteraction()
                        clearSelectedPin()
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
                    onOpenSetup: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .onboarding
                    },
                    onOpenSettings: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .settings
                    },
                    onOpenDisclaimers: {
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        activeSheet = .disclaimers
                    },
                    onSelectLastPin: { pin in
                        registerUIInteraction()
                        store.selectionHaptic += 1
                        movePinAndCamera(to: pin.coordinate, placeName: pin.name)
                    }
                )
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { newFrame in
                    interaction.bottomCardFrame = newFrame
                }
            }
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.bottom, PinLockDesign.Spacing.xSmall)
            .ignoresSafeArea(.keyboard)
            .opacity(isSearchOverlayActive ? 0 : 1)
            .allowsHitTesting(!isSearchOverlayActive)
            .accessibilityHidden(isSearchOverlayActive)

            VStack(spacing: PinLockDesign.Spacing.xSmall) {
                topChrome
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { newFrame in
                        interaction.topChromeFrame = newFrame
                    }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.top, PinLockDesign.Spacing.xSmall)
        }
        .animation(PinLockDesign.smoothAnimation, value: store.activeToast)
        .animation(PinLockDesign.smoothAnimation, value: isSearchOverlayActive)
        .animation(PinLockDesign.smoothAnimation, value: selectedCoord != nil)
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
            case .disclaimers:
                DisclaimersSheetView()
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
            } else if store.shouldShowStartupDisclaimers {
                activeSheet = .disclaimers
            }
        }
        .onChange(of: activeSheet) { oldSheet, newSheet in
            if oldSheet == .onboarding && newSheet == nil && store.shouldShowStartupDisclaimers {
                activeSheet = .disclaimers
            }
        }
        .onDisappear {
            interaction.pendingTapTask?.cancel()
            interaction.cameraIdleTask?.cancel()
            interaction.searchTask?.cancel()
        }
        .onChange(of: store.liveCoordinateVersion) { _, _ in
            centerInitiallyIfNeeded()
        }
        .onChange(of: store.status.state) { oldState, newState in
            if oldState == "resetting" && newState == "idle" {
                selectedCoord = nil
                store.selectedPlaceName = nil
                store.cancelPendingGeocode()
                interaction.hasCenteredInitially = false
                centerInitiallyIfNeeded()
            }
        }
        .task(id: searchQuery) {
            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            directMatch = LocationInputParser.parse(trimmed)
            guard directMatch == nil else {
                // Coordinates and map links don't need place suggestions.
                searchCompleter.clear()
                return
            }
            guard !trimmed.isEmpty, store.isOnline else {
                searchCompleter.clear()
                return
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            hasSearchedWithNoResults = false
            searchResults = []
            searchCompleter.update(query: trimmed, region: interaction.visibleRegion)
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
                interaction.visibleRegion = context.region
                interaction.isCameraMoving = true
                interaction.pendingTapTask?.cancel()
                interaction.pendingTapTask = nil

                // If user started a slow double-tap or one-finger drag zoom right after a tap committed, revert that accidental pin.
                if Date().timeIntervalSince(interaction.lastCommittedTapTime) < 0.38 {
                    selectedCoord = interaction.previousSelectedCoord
                    store.selectedPlaceName = interaction.previousPlaceName
                    store.cancelPendingGeocode()
                    interaction.lastCommittedTapTime = .distantPast
                }

                interaction.cameraIdleTask?.cancel()
                interaction.cameraIdleTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    interaction.isCameraMoving = false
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
                directMatch: directMatch,
                onSubmitSearch: {
                    registerUIInteraction()
                    runSearch()
                },
                onSelectDirectMatch: {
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
                onClearQueryText: {
                    registerUIInteraction()
                    clearSearchQueryText()
                },
                onClearSearch: {
                    registerUIInteraction()
                    clearSearch()
                },
                onOpenSavedPlaces: {
                    registerUIInteraction()
                    isSearchFocused = false
                    dismissKeyboard()
                    store.selectionHaptic += 1
                    activeSheet = .favorites
                },
                isSearchFocused: $isSearchFocused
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
            Menu {
                Picker(
                    "Map Type",
                    selection: Binding(
                        get: { mapStyleChoice },
                        set: { newStyle in
                            registerUIInteraction()
                            mapStyleChoice = newStyle
                            store.selectionHaptic += 1
                            store.showToast(newStyle.title, icon: newStyle.iconName, style: .info)
                        }
                    )
                ) {
                    ForEach(MapStyleChoice.allCases) { choice in
                        Label(choice.menuTitle, systemImage: choice.iconName)
                            .tag(choice)
                    }
                }
            } label: {
                Image(systemName: mapStyleChoice.iconName)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .frame(
                        width: PinLockDesign.Layout.minTouchTarget,
                        height: PinLockDesign.Layout.minTouchTarget
                    )
                    .contentShape(Circle())
                    .pinLockGlassCircleSurface()
            }
            .simultaneousGesture(
                TapGesture().onEnded {
                    registerUIInteraction()
                }
            )
            .accessibilityLabel("Map type: \(mapStyleChoice.menuTitle)")
            .accessibilityHint("Opens menu to choose Standard, Hybrid, or Satellite map")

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
        HStack(alignment: .top, spacing: PinLockDesign.Spacing.xSmall) {
            StatusPillView {
                registerUIInteraction()
                store.selectionHaptic += 1
                activeSheet = store.isReadyToLock ? .settings : .onboarding
            }
            .layoutPriority(1)

            Spacer(minLength: PinLockDesign.Spacing.xxSmall)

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

    private func regionForCoordinate(
        _ coord: CLLocationCoordinate2D,
        meters: CLLocationDistance = 3000
    ) -> MKCoordinateRegion {
        let clampedLat = min(max(coord.latitude, -89.95), 89.95)
        let center = CLLocationCoordinate2D(latitude: clampedLat, longitude: coord.longitude)
        return MKCoordinateRegion(
            center: center,
            latitudinalMeters: meters,
            longitudinalMeters: meters
        )
    }

    private func centerInitiallyIfNeeded() {
        guard !interaction.hasCenteredInitially else { return }
        if let locked = lockedCoordinate {
            interaction.hasCenteredInitially = true
            selectedCoord = locked
            cameraPosition = .region(regionForCoordinate(locked))
            store.resolvePlaceName(for: locked)
        } else if let live = store.liveCoordinate {
            interaction.hasCenteredInitially = true
            cameraPosition = .region(regionForCoordinate(live, meters: 2500))
        }
    }

    private func recenterOnUser() {
        store.selectionHaptic += 1
        interaction.hasCenteredInitially = true
        if store.locationAuthStatus == .denied || store.locationAuthStatus == .restricted {
            store.warningHaptic += 1
            store.showToast("Location Permission Needed", subtitle: "Allow Location access in Settings to recenter", icon: "location.slash", style: .warning)
            return
        }
        store.keepAlive.requestLocationPermission()
        if let live = store.liveCoordinate {
            animateCamera(to: .region(regionForCoordinate(live, meters: 2500)))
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
        interaction.lastUIInteractionTime = Date()
        interaction.pendingTapTask?.cancel()
        interaction.pendingTapTask = nil
    }

    private func clearSelectedPin() {
        interaction.pendingTapTask?.cancel()
        interaction.pendingTapTask = nil
        store.lockBlockedByTunnelOff = false
        selectedCoord = nil
        store.selectedPlaceName = nil
        store.cancelPendingGeocode()
        store.selectionHaptic += 1
    }

    private func isPointInsideChrome(_ globalPoint: CGPoint) -> Bool {
        var frames = [interaction.topChromeFrame]
        if !isSearchOverlayActive {
            frames.append(interaction.floatingControlsFrame)
            frames.append(interaction.bottomCardFrame)
        }
        return frames.contains { rect in
            !rect.isEmpty && rect.insetBy(dx: -8, dy: -8).contains(globalPoint)
        }
    }

    private func handleRawMapTap(globalPoint: CGPoint, proxy: MapProxy) {
        if isPointInsideChrome(globalPoint) {
            return
        }

        if Date().timeIntervalSince(interaction.lastUIInteractionTime) < 0.35 {
            return
        }

        if isSearchOverlayActive {
            searchResults = []
            searchCompleter.suggestions = []
            hasSearchedWithNoResults = false
            directMatch = nil
            isSearchFocused = false
            dismissKeyboard()
            return
        }

        if interaction.isCameraMoving {
            return
        }

        let now = Date()
        if now.timeIntervalSince(interaction.lastTapTimestamp) < 0.30 {
            // Double-tap zoom in progress — cancel/revert any pin from tap 1.
            interaction.pendingTapTask?.cancel()
            interaction.pendingTapTask = nil
            interaction.lastTapTimestamp = now
            if now.timeIntervalSince(interaction.lastCommittedTapTime) < 0.38 {
                selectedCoord = interaction.previousSelectedCoord
                store.selectedPlaceName = interaction.previousPlaceName
                store.cancelPendingGeocode()
                interaction.lastCommittedTapTime = .distantPast
            }
            return
        }

        guard let coord = proxy.convert(globalPoint, from: .global) else { return }
        interaction.lastTapTimestamp = now
        interaction.pendingTapTask?.cancel()
        interaction.pendingTapTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled, !interaction.isCameraMoving else { return }
            interaction.previousSelectedCoord = selectedCoord
            interaction.previousPlaceName = store.selectedPlaceName
            interaction.lastCommittedTapTime = Date()
            commitMapTap(coord)
        }
    }

    private func commitMapTap(_ coord: CLLocationCoordinate2D) {
        interaction.searchTask?.cancel()
        isSearching = false
        interaction.hasCenteredInitially = true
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

        // Coordinates work offline; map links are read locally when they contain coordinates.
        if let input = LocationInputParser.parse(query) {
            openLocationInput(input)
            return
        }
        runPlaceSearch(query)
    }

    private func runPlaceSearch(_ query: String) {
        if !store.isOnline {
            searchResults = []
            searchCompleter.suggestions = []
            hasSearchedWithNoResults = true
            store.warningHaptic += 1
            return
        }

        interaction.searchTask?.cancel()
        isSearching = true
        hasSearchedWithNoResults = false
        searchCompleter.suggestions = []
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        if let visibleRegion = interaction.visibleRegion {
            request.region = visibleRegion
        }
        interaction.searchTask = Task { @MainActor in
            let response = try? await MKLocalSearch(request: request).start()
            guard !Task.isCancelled else { return }
            isSearching = false
            let items = response?.mapItems ?? []
            searchResults = items
            hasSearchedWithNoResults = items.isEmpty
        }
    }

    private func openLocationInput(_ input: LocationInput) {
        switch input {
        case let .coordinate(latitude, longitude, label, _):
            let coord = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
            dismissSearchUI()
            store.selectionHaptic += 1
            movePinAndCamera(to: coord, placeName: label)
            store.showToast(
                "Selected \(label ?? coord.pinLockDisplayString)",
                subtitle: "Tap Lock Location Here to pin GPS",
                icon: "mappin.and.ellipse",
                style: .info
            )

        case let .placeSearch(query, _):
            directMatch = nil
            runPlaceSearch(query)

        case let .shortLink(url, _):
            guard store.isOnline else {
                store.warningHaptic += 1
                store.showToast("Internet Required", subtitle: "Opening a map link needs a connection", icon: "wifi.slash", style: .warning)
                return
            }
            interaction.searchTask?.cancel()
            isSearching = true
            interaction.searchTask = Task { @MainActor in
                let resolved = await LocationInputParser.resolveShortLink(url)
                guard !Task.isCancelled else { return }
                isSearching = false
                let expanded = resolved.map { LocationInputParser.parseLink($0) }
                switch expanded {
                case .coordinate?, .placeSearch?:
                    if let expanded { openLocationInput(expanded) }
                default:
                    store.errorHaptic += 1
                    store.showToast(
                        "Couldn't Read That Link",
                        subtitle: "Copy the coordinates from the map app instead",
                        icon: "exclamationmark.triangle.fill",
                        style: .error
                    )
                }
            }

        case .unsupportedLink:
            store.warningHaptic += 1
            store.showToast(
                "Link Not Supported",
                subtitle: "Paste a Google Maps or Apple Maps link, or coordinates",
                icon: "link",
                style: .warning
            )
        }
    }

    private func dismissSearchUI() {
        interaction.searchTask?.cancel()
        isSearching = false
        searchResults = []
        searchCompleter.suggestions = []
        hasSearchedWithNoResults = false
        directMatch = nil
        isSearchFocused = false
        dismissKeyboard()
    }

    private func selectSuggestion(_ completion: MKLocalSearchCompletion) {
        interaction.searchTask?.cancel()
        isSearching = true
        hasSearchedWithNoResults = false
        searchCompleter.suggestions = []
        isSearchFocused = false
        dismissKeyboard()
        interaction.searchTask = Task { @MainActor in
            let resolved = await searchCompleter.resolve(completion)
            guard !Task.isCancelled else { return }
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
        interaction.searchTask?.cancel()
        isSearching = false
        let coord = item.placemark.coordinate
        let name = item.name ?? "Selected Place"
        movePinAndCamera(to: coord, placeName: name)
        searchResults = []
        searchCompleter.suggestions = []
        hasSearchedWithNoResults = false
        isSearchFocused = false
        store.selectionHaptic += 1
        store.showToast("Selected \(name)", subtitle: "Tap Lock Location Here to pin GPS", icon: "mappin.and.ellipse", style: .info)
        dismissKeyboard()
    }

    private func clearSearchQueryText() {
        interaction.searchTask?.cancel()
        isSearching = false
        searchQuery = ""
        searchResults = []
        searchCompleter.clear()
        hasSearchedWithNoResults = false
        directMatch = nil
        store.selectionHaptic += 1
    }

    private func clearSearch() {
        interaction.searchTask?.cancel()
        isSearching = false
        searchQuery = ""
        searchResults = []
        searchCompleter.clear()
        hasSearchedWithNoResults = false
        directMatch = nil
        isSearchFocused = false
        store.selectionHaptic += 1
        dismissKeyboard()
    }

    private func movePinAndCamera(to coord: CLLocationCoordinate2D, placeName: String? = nil) {
        interaction.hasCenteredInitially = true
        selectedCoord = coord
        store.resolvePlaceName(for: coord, knownName: placeName)
        animateCamera(to: .region(regionForCoordinate(coord)))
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

/// Map gesture and camera bookkeeping that never affects what is drawn.
///
/// These values change on every frame while the map is panned or zoomed
/// (`onMapCameraChange(frequency: .continuous)`). Keeping them in a plain, non-observed
/// reference type instead of `@State` stops those per-frame writes from invalidating
/// `ContentView.body`, which would otherwise re-diff the map annotations, search bar,
/// status pill, and bottom card many times per second during every pan.
@MainActor
private final class MapInteractionState {
    var visibleRegion: MKCoordinateRegion?
    var hasCenteredInitially = false
    var pendingTapTask: Task<Void, Never>?
    var cameraIdleTask: Task<Void, Never>?
    var searchTask: Task<Void, Never>?
    var isCameraMoving = false
    var lastTapTimestamp: Date = .distantPast
    var lastCommittedTapTime: Date = .distantPast
    var previousSelectedCoord: CLLocationCoordinate2D?
    var previousPlaceName: String?
    var topChromeFrame: CGRect = .zero
    var floatingControlsFrame: CGRect = .zero
    var bottomCardFrame: CGRect = .zero
    var lastUIInteractionTime: Date = .distantPast
}
