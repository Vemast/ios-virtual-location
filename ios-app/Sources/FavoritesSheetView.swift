import CoreLocation
import SwiftUI

struct FavoritesSheetView: View {
    @Environment(PinLockStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let onSelect: (CLLocationCoordinate2D, String) -> Void
    let onSelectAndLock: (CLLocationCoordinate2D, String) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if store.favorites.isEmpty {
                    ContentUnavailableView {
                        Label("No Saved Places", systemImage: "star.slash")
                    } description: {
                        Text("Drop a pin on the map and tap Save so you can jump back or lock offline anytime—even underground in the subway.")
                    }
                } else {
                    List {
                        ForEach(store.favorites) { fav in
                            FavoriteRowView(
                                favorite: fav,
                                isCurrentlyLocked: store.isCoordinateAlreadyLocked(
                                    CLLocationCoordinate2D(latitude: fav.latitude, longitude: fav.longitude)
                                ),
                                onJump: {
                                    let coord = CLLocationCoordinate2D(latitude: fav.latitude, longitude: fav.longitude)
                                    store.selectionHaptic += 1
                                    store.showToast("Moved to \(fav.name)", icon: "mappin.and.ellipse", style: .info)
                                    onSelect(coord, fav.name)
                                    dismiss()
                                },
                                onLock: {
                                    let coord = CLLocationCoordinate2D(latitude: fav.latitude, longitude: fav.longitude)
                                    onSelectAndLock(coord, fav.name)
                                    dismiss()
                                }
                            )
                        }
                        .onDelete(perform: store.removeFavorites)
                    }
                }
            }
            .navigationTitle("Saved Places")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !store.favorites.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        EditButton()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

private struct FavoriteRowView: View {
    let favorite: SavedLocation
    let isCurrentlyLocked: Bool
    let onJump: () -> Void
    let onLock: () -> Void

    var body: some View {
        HStack(spacing: PinLockDesign.Spacing.small) {
            Button(action: onJump) {
                HStack(spacing: PinLockDesign.Spacing.small) {
                    Image(systemName: isCurrentlyLocked ? "lock.fill" : "star.fill")
                        .font(.title3)
                        .foregroundStyle(isCurrentlyLocked ? .green : .yellow)
                        .frame(width: 32, height: 32)
                        .background(
                            (isCurrentlyLocked ? Color.green : Color.yellow).opacity(0.15),
                            in: Circle()
                        )
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(favorite.name)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(
                            favorite.subtitle
                                ?? String(format: "%.5f, %.5f", favorite.latitude, favorite.longitude)
                        )
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button(isCurrentlyLocked ? "Locked" : "Lock") {
                onLock()
            }
            .buttonStyle(.borderedProminent)
            .tint(isCurrentlyLocked ? .green : .blue)
            .controlSize(.small)
            .frame(minHeight: 36)
            .accessibilityLabel(isCurrentlyLocked ? "\(favorite.name) is currently locked" : "Lock location to \(favorite.name)")
        }
        .padding(.vertical, PinLockDesign.Spacing.xxSmall)
    }
}
