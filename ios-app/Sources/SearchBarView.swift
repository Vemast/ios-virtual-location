import MapKit
import SwiftUI

struct SearchBarView: View {
    @Environment(PinLockStore.self) private var store

    @Binding var query: String
    @Binding var suggestions: [MKLocalSearchCompletion]
    @Binding var results: [MKMapItem]
    @Binding var isSearching: Bool
    @Binding var hasSearchedWithNoResults: Bool

    let onSubmitSearch: () -> Void
    let onSelectSuggestion: (MKLocalSearchCompletion) -> Void
    let onSelectResult: (MKMapItem) -> Void
    let onClearSearch: () -> Void
    let onOpenOfflineHelpers: (ActiveSheet) -> Void

    var body: some View {
        VStack(spacing: PinLockDesign.Spacing.xSmall) {
            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)

                TextField("Search city, address, or landmark…", text: $query)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(onSubmitSearch)

                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                } else if !query.isEmpty {
                    Button(action: onClearSearch) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(PinLockPressButtonStyle())
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, PinLockDesign.Spacing.small)
            .padding(.vertical, 10)
            .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)

            if !results.isEmpty {
                searchResultsDropdown
            } else if !suggestions.isEmpty {
                autocompleteDropdown
            } else if hasSearchedWithNoResults {
                emptyOrOfflineNotice
            }
        }
    }

    private var autocompleteDropdown: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(suggestions.enumerated()), id: \.offset) { idx, item in
                    Button {
                        onSelectSuggestion(item)
                    } label: {
                        HStack(spacing: PinLockDesign.Spacing.small) {
                            Image(systemName: "magnifyingglass")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 24)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !item.subtitle.isEmpty {
                                    Text(item.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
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
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxHeight: 240)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)
    }

    private var searchResultsDropdown: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.offset) { idx, item in
                    Button {
                        onSelectResult(item)
                    } label: {
                        HStack(spacing: PinLockDesign.Spacing.small) {
                            Image(systemName: "mappin.circle.fill")
                                .font(.title3)
                                .foregroundStyle(.blue)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "Selected Place")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let subtitle = item.placemark.title, !subtitle.isEmpty {
                                    Text(subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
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
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxHeight: 240)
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

            Text(
                store.isOnline
                    ? "Try a street address, neighborhood, or tap the map directly."
                    : "Your locked pin still works offline! Pick a Saved Place, enter coordinates, or tap the map."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)

            HStack(spacing: PinLockDesign.Spacing.xSmall) {
                Button("Saved Places", systemImage: "star.fill") {
                    onOpenOfflineHelpers(.favorites)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Coordinates", systemImage: "number") {
                    onOpenOfflineHelpers(.coordinates)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PinLockDesign.Spacing.small)
        .pinLockGlassSurface(cornerRadius: PinLockDesign.Radius.control)
    }
}
