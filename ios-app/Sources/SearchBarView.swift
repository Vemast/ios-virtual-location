import MapKit
import SwiftUI

struct SearchBarView: View {
    @Environment(PinLockStore.self) private var store

    @Binding var query: String
    @Binding var suggestions: [MKLocalSearchCompletion]
    @Binding var results: [MKMapItem]
    @Binding var isSearching: Bool
    @Binding var hasSearchedWithNoResults: Bool
    /// Coordinates or a map link recognized in the query, shown as a single result.
    let directMatch: LocationInput?

    let onSubmitSearch: () -> Void
    let onSelectDirectMatch: () -> Void
    let onSelectSuggestion: (MKLocalSearchCompletion) -> Void
    let onSelectResult: (MKMapItem) -> Void
    let onClearQueryText: () -> Void
    let onClearSearch: () -> Void
    let onOpenSavedPlaces: () -> Void
    var isSearchFocused: FocusState<Bool>.Binding

    private var showCancelButton: Bool {
        isSearchFocused.wrappedValue
            || !query.isEmpty
            || !results.isEmpty
            || !suggestions.isEmpty
            || hasSearchedWithNoResults
            || directMatch != nil
    }

    var body: some View {
        VStack(spacing: PinLockDesign.Spacing.xSmall) {
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                HStack(spacing: PinLockDesign.Spacing.xSmall) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    TextField("Search place, coordinates, or link", text: $query)
                        .focused(isSearchFocused)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit(onSubmitSearch)

                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                    } else if !query.isEmpty {
                        Button(action: onClearQueryText) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 32, height: 32)
                                .contentShape(Circle())
                        }
                        .buttonStyle(PinLockPressButtonStyle())
                        .accessibilityLabel("Clear search text")
                    }
                }
                .padding(.horizontal, PinLockDesign.Spacing.small)
                .padding(.vertical, 10)
                .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)

                if showCancelButton {
                    Button {
                        isSearchFocused.wrappedValue = false
                        onClearSearch()
                    } label: {
                        Text("Cancel")
                            .font(.subheadline.bold())
                            .foregroundStyle(.primary)
                            .padding(.horizontal, PinLockDesign.Spacing.small)
                            .frame(minHeight: PinLockDesign.Layout.minTouchTarget)
                            .contentShape(RoundedRectangle(cornerRadius: PinLockDesign.Radius.control, style: .continuous))
                            .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control, interactive: true, shieldTaps: false)
                    }
                    .buttonStyle(PinLockPressButtonStyle())
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(PinLockDesign.snappyAnimation, value: showCancelButton)

            if !results.isEmpty {
                searchResultsDropdown
            } else if let directMatch {
                directMatchRow(directMatch)
            } else if !suggestions.isEmpty {
                autocompleteDropdown
            } else if hasSearchedWithNoResults {
                emptyOrOfflineNotice
            }
        }
    }

    private func directMatchRow(_ match: LocationInput) -> some View {
        let content = DirectMatchContent(match, isOnline: store.isOnline)
        return Button(action: onSelectDirectMatch) {
            HStack(alignment: .center, spacing: PinLockDesign.Spacing.small) {
                Image(systemName: content.icon)
                    .font(.title3)
                    .foregroundStyle(content.isActionable ? .blue : .secondary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(content.title)
                        .font(.subheadline.bold())
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(content.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: PinLockDesign.Layout.minTouchTarget, alignment: .leading)
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.vertical, PinLockDesign.Spacing.xSmall)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!content.isActionable)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)
    }

    private var autocompleteDropdown: some View {
        let rows = LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.offset) { idx, item in
                Button {
                    onSelectSuggestion(item)
                } label: {
                    HStack(alignment: .center, spacing: PinLockDesign.Spacing.small) {
                        Image(systemName: "magnifyingglass")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(width: 24)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if !item.subtitle.isEmpty {
                                Text(item.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: PinLockDesign.Layout.minTouchTarget, alignment: .leading)
                    .padding(.horizontal, PinLockDesign.Spacing.small)
                    .padding(.vertical, PinLockDesign.Spacing.xSmall)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < suggestions.count - 1 {
                    Divider()
                }
            }
        }

        return ViewThatFits(in: .vertical) {
            rows
            ScrollView {
                rows
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.visible)
        }
        .frame(maxHeight: 340)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)
    }

    private var searchResultsDropdown: some View {
        let rows = LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(results.enumerated()), id: \.offset) { idx, item in
                Button {
                    onSelectResult(item)
                } label: {
                    HStack(alignment: .center, spacing: PinLockDesign.Spacing.small) {
                        Image(systemName: "mappin.circle.fill")
                            .font(.title3)
                            .foregroundStyle(.blue)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name ?? "Selected Place")
                                .font(.subheadline.bold())
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            if let subtitle = item.placemark.title, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: PinLockDesign.Layout.minTouchTarget, alignment: .leading)
                    .padding(.horizontal, PinLockDesign.Spacing.small)
                    .padding(.vertical, PinLockDesign.Spacing.xSmall)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < results.count - 1 {
                    Divider()
                }
            }
        }

        return ViewThatFits(in: .vertical) {
            rows
            ScrollView {
                rows
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.visible)
        }
        .frame(maxHeight: 340)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)
    }

    private var emptyOrOfflineNotice: some View {
        VStack(alignment: .leading, spacing: PinLockDesign.Spacing.xSmall) {
            Label(
                store.isOnline ? "No places matched '\(query)'" : "Search is unavailable offline",
                systemImage: store.isOnline ? "magnifyingglass" : "wifi.slash"
            )
            .font(.subheadline.bold())
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)

            Text(
                store.isOnline
                    ? "Try a street address, neighborhood, or tap the map directly."
                    : (store.vpnAppChoice == .clashMi
                        ? "Map search needs internet, but Clash Mi lets you lock Saved Places or map pins offline."
                        : "Connect to Wi-Fi to search or lock with WireGuard (or switch to Clash Mi in Settings for offline use).")
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Button("Saved Places", systemImage: "star.fill") {
                onOpenSavedPlaces()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PinLockDesign.Spacing.small)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)
    }
}
