import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { Globe, Hash, Layers, Lock, Map as MapIcon, Navigation, Settings, Star } from 'lucide-react';
import { BottomActionCard } from './components/BottomActionCard';
import { CoordinatesSheet } from './components/CoordinatesSheet';
import { FavoritesSheet } from './components/FavoritesSheet';
import { MapCanvas } from './components/MapCanvas';
import { OnboardingSheet } from './components/OnboardingSheet';
import { SaveFavoriteModal } from './components/SaveFavoriteModal';
import { SearchBar } from './components/SearchBar';
import { SettingsSheet } from './components/SettingsSheet';
import { StatusPill } from './components/StatusPill';
import { ToastBanner } from './components/ToastBanner';
import { searchPlaces } from './geocoding';
import { PinLockProvider, usePinLockStore } from './store';
import {
  mapStyleTitle,
  nextMapStyle,
  type ActiveSheet,
  type Coordinate,
  type MapStyleChoice,
  type SearchPlaceResult,
} from './types';

function PinLockWorkspace() {
  const store = usePinLockStore();

  const [selectedCoord, setSelectedCoord] = useState<Coordinate | null>(null);
  const [mapStyleChoice, setMapStyleChoice] = useState<MapStyleChoice>('standard');
  const [cameraTarget, setCameraTarget] = useState<{
    coord: Coordinate;
    zoom?: number;
    seq: number;
  } | null>(null);
  const cameraSeqRef = useRef(0);

  const [searchQuery, setSearchQuery] = useState('');
  const [searchResults, setSearchResults] = useState<SearchPlaceResult[]>([]);
  const [isSearching, setIsSearching] = useState(false);
  const [hasSearchedWithNoResults, setHasSearchedWithNoResults] = useState(false);
  const searchAbortRef = useRef<AbortController | null>(null);

  const [activeSheet, setActiveSheet] = useState<ActiveSheet>(null);
  const [showSaveFavoriteModal, setShowSaveFavoriteModal] = useState(false);

  const prevEngineStateRef = useRef(store.status.state);

  const lockedCoordinate = useMemo<Coordinate | null>(() => {
    if (
      !store.isLocked ||
      store.status.locked_lat === null ||
      store.status.locked_lng === null
    ) {
      return null;
    }
    return { latitude: store.status.locked_lat, longitude: store.status.locked_lng };
  }, [store.isLocked, store.status.locked_lat, store.status.locked_lng]);

  const flyTo = useCallback((coord: Coordinate, zoom?: number) => {
    cameraSeqRef.current += 1;
    setCameraTarget({ coord, zoom, seq: cameraSeqRef.current });
  }, []);

  const movePinAndCamera = useCallback(
    (coord: Coordinate, placeName?: string | null) => {
      setSelectedCoord(coord);
      store.resolvePlaceName(coord, placeName);
      flyTo(coord, 14);
    },
    [flyTo, store],
  );

  // Clear selection when resetting completes -> idle (matches ContentView.swift)
  useEffect(() => {
    const prev = prevEngineStateRef.current;
    const curr = store.status.state;
    prevEngineStateRef.current = curr;

    if (prev === 'resetting' && curr === 'idle') {
      setSelectedCoord(null);
      store.setSelectedPlaceName(null);
      store.cancelPendingGeocode();
      if (store.liveCoordinate) {
        flyTo(store.liveCoordinate, 13);
      }
    }
  }, [flyTo, store]);

  // Debounced live search autocomplete
  useEffect(() => {
    const trimmed = searchQuery.trim();
    if (!trimmed) {
      searchAbortRef.current?.abort();
      setSearchResults([]);
      setHasSearchedWithNoResults(false);
      setIsSearching(false);
      return;
    }

    if (!store.isOnline) {
      setSearchResults([]);
      setHasSearchedWithNoResults(true);
      setIsSearching(false);
      return;
    }

    const timer = window.setTimeout(async () => {
      searchAbortRef.current?.abort();
      const controller = new AbortController();
      searchAbortRef.current = controller;
      setIsSearching(true);
      setHasSearchedWithNoResults(false);
      try {
        const items = await searchPlaces(trimmed, controller.signal);
        if (!controller.signal.aborted) {
          setSearchResults(items);
          setHasSearchedWithNoResults(items.length === 0);
        }
      } catch {
        if (!controller.signal.aborted) {
          setSearchResults([]);
          setHasSearchedWithNoResults(true);
        }
      } finally {
        if (!controller.signal.aborted) {
          setIsSearching(false);
        }
      }
    }, 320);

    return () => {
      window.clearTimeout(timer);
    };
  }, [searchQuery, store.isOnline]);

  const handleSubmitSearch = useCallback(async () => {
    const trimmed = searchQuery.trim();
    if (!trimmed) return;
    if (!store.isOnline) {
      setSearchResults([]);
      setHasSearchedWithNoResults(true);
      return;
    }
    searchAbortRef.current?.abort();
    const controller = new AbortController();
    searchAbortRef.current = controller;
    setIsSearching(true);
    setHasSearchedWithNoResults(false);
    try {
      const items = await searchPlaces(trimmed, controller.signal);
      if (!controller.signal.aborted) {
        setSearchResults(items);
        setHasSearchedWithNoResults(items.length === 0);
      }
    } catch {
      if (!controller.signal.aborted) {
        setSearchResults([]);
        setHasSearchedWithNoResults(true);
      }
    } finally {
      if (!controller.signal.aborted) {
        setIsSearching(false);
      }
    }
  }, [searchQuery, store.isOnline]);

  const handleSelectSearchResult = useCallback(
    (item: SearchPlaceResult) => {
      const coord: Coordinate = { latitude: item.latitude, longitude: item.longitude };
      movePinAndCamera(coord, item.name);
      setSearchResults([]);
      setHasSearchedWithNoResults(false);
      store.showToast(`Selected ${item.name}`, {
        subtitle: 'Tap Lock Location Here to pin GPS',
        icon: 'pin',
        style: 'info',
      });
    },
    [movePinAndCamera, store],
  );

  const handleClearSearch = useCallback(() => {
    searchAbortRef.current?.abort();
    setSearchQuery('');
    setSearchResults([]);
    setHasSearchedWithNoResults(false);
    setIsSearching(false);
  }, []);

  const handleMapTap = useCallback(
    (coord: Coordinate) => {
      if (searchResults.length > 0 || hasSearchedWithNoResults) {
        setSearchResults([]);
        setHasSearchedWithNoResults(false);
        return;
      }
      setSelectedCoord(coord);
      store.resolvePlaceName(coord);
    },
    [hasSearchedWithNoResults, searchResults.length, store],
  );

  const handleRecenterOnUser = useCallback(() => {
    store.requestLocationPermission();
    if (store.liveCoordinate) {
      flyTo(store.liveCoordinate, 14);
      store.showToast('Centered on Location', { icon: 'location', style: 'info' });
    } else {
      store.showToast('Centering…', { icon: 'location', style: 'info' });
    }
  }, [flyTo, store]);

  const handleRecenterAndSelectCurrent = useCallback(() => {
    if (!store.liveCoordinate) {
      handleRecenterOnUser();
      return;
    }
    movePinAndCamera(store.liveCoordinate);
  }, [handleRecenterOnUser, movePinAndCamera, store.liveCoordinate]);

  const renderMapStyleIcon = () => {
    switch (mapStyleChoice) {
      case 'standard':
        return <MapIcon className="h-5 w-5" />;
      case 'hybrid':
        return <Layers className="h-5 w-5" />;
      case 'imagery':
        return <Globe className="h-5 w-5" />;
    }
  };

  return (
    <div className="relative h-full w-full overflow-hidden bg-slate-200">
      <MapCanvas
        mapStyle={mapStyleChoice}
        liveCoord={store.liveCoordinate}
        selectedCoord={selectedCoord}
        lockedCoord={lockedCoordinate}
        selectedLabel={store.selectedPlaceName ?? 'Pin'}
        isBusy={store.isBusy}
        cameraTarget={cameraTarget}
        onMapTap={handleMapTap}
      />

      {/* Pointer-events-none HUD container matching ContentView.swift ZStack layout */}
      <div className="pointer-events-none absolute inset-0 z-10 flex flex-col justify-between p-3 sm:p-4">
        {/* Top Chrome */}
        <div className="mx-auto flex w-full max-w-[540px] flex-col gap-2">
          <div className="pointer-events-auto flex items-center justify-between gap-2">
            <StatusPill
              onClick={() => setActiveSheet(store.isReadyToLock ? 'settings' : 'onboarding')}
            />

            <div className="flex items-center gap-2.5">
              <button
                type="button"
                onClick={() => setActiveSheet('coordinates')}
                title="Enter coordinates"
                aria-label="Enter coordinates"
                className="pinlock-glass-circle flex h-11 w-11 items-center justify-center rounded-full text-slate-900 transition-transform active:scale-92 cursor-pointer"
              >
                <Hash className="h-5 w-5" />
              </button>

              <button
                type="button"
                onClick={() => setActiveSheet('favorites')}
                title="Saved places"
                aria-label="Saved places"
                className="pinlock-glass-circle relative flex h-11 w-11 items-center justify-center rounded-full text-amber-500 transition-transform active:scale-92 cursor-pointer"
              >
                <Star className="h-5 w-5 fill-current" />
                {store.favorites.length > 0 && (
                  <span className="pointer-events-none absolute -top-1 -right-1 flex min-w-[20px] items-center justify-center rounded-full bg-blue-600 px-1.5 py-0.5 text-[11px] font-bold leading-none text-white shadow-xs">
                    {Math.min(store.favorites.length, 99)}
                  </span>
                )}
              </button>

              <button
                type="button"
                onClick={() => setActiveSheet('settings')}
                title="Settings"
                aria-label="Settings"
                className="pinlock-glass-circle relative flex h-11 w-11 items-center justify-center rounded-full text-slate-900 transition-transform active:scale-92 cursor-pointer"
              >
                <Settings className="h-5 w-5" />
                {store.needsSetupAttention && (
                  <span className="pointer-events-none absolute top-0 right-0 h-3 w-3 rounded-full border-2 border-white bg-amber-500" />
                )}
              </button>
            </div>
          </div>

          {store.activeToast && (
            <div className="pointer-events-auto">
              <ToastBanner toast={store.activeToast} onDismiss={store.dismissToast} />
            </div>
          )}

          <div className="pointer-events-auto">
            <SearchBar
              query={searchQuery}
              onQueryChange={setSearchQuery}
              results={searchResults}
              isSearching={isSearching}
              hasSearchedWithNoResults={hasSearchedWithNoResults}
              onSubmitSearch={() => void handleSubmitSearch()}
              onSelectResult={handleSelectSearchResult}
              onClearSearch={handleClearSearch}
              onOpenOfflineHelpers={(sheet) => setActiveSheet(sheet)}
            />
          </div>
        </div>

        {/* Bottom Area: Floating right map controls + BottomActionCard */}
        <div className="mx-auto flex w-full max-w-[540px] flex-col gap-2.5">
          <div className="flex justify-end">
            <div className="pointer-events-auto flex flex-col gap-2.5">
              <button
                type="button"
                onClick={() => {
                  const next = nextMapStyle(mapStyleChoice);
                  setMapStyleChoice(next);
                  store.showToast(mapStyleTitle(next), { icon: 'info', style: 'info' });
                }}
                title={mapStyleTitle(mapStyleChoice)}
                aria-label={mapStyleTitle(mapStyleChoice)}
                className="pinlock-glass-circle flex h-11 w-11 items-center justify-center rounded-full text-slate-900 transition-transform active:scale-92 cursor-pointer"
              >
                {renderMapStyleIcon()}
              </button>

              {lockedCoordinate && (
                <button
                  type="button"
                  onClick={() => {
                    movePinAndCamera(lockedCoordinate);
                    store.showToast('Centered on Locked Pin', {
                      icon: 'lock',
                      style: 'success',
                    });
                  }}
                  title="Jump to locked pin"
                  aria-label="Jump to locked pin"
                  className="pinlock-glass-circle flex h-11 w-11 items-center justify-center rounded-full text-emerald-600 transition-transform active:scale-92 cursor-pointer"
                >
                  <Lock className="h-5 w-5" />
                </button>
              )}

              <button
                type="button"
                onClick={handleRecenterOnUser}
                title="Recenter on my location"
                aria-label="Recenter on my location"
                className="pinlock-glass-circle flex h-11 w-11 items-center justify-center rounded-full text-blue-600 transition-transform active:scale-92 cursor-pointer"
              >
                <Navigation className="h-5 w-5" />
              </button>
            </div>
          </div>

          <div className="pointer-events-auto">
            <BottomActionCard
              selectedCoord={selectedCoord}
              onRequestSaveFavorite={() => setShowSaveFavoriteModal(true)}
              onSelectCurrentLocation={handleRecenterAndSelectCurrent}
              onOpenFavorites={() => setActiveSheet('favorites')}
              onOpenCoordinates={() => setActiveSheet('coordinates')}
              onOpenSetup={() => setActiveSheet('onboarding')}
              onOpenSettings={() => setActiveSheet('settings')}
            />
          </div>
        </div>
      </div>

      {/* Modal Sheets */}
      {activeSheet === 'settings' && (
        <SettingsSheet
          onClose={() => setActiveSheet(null)}
          onOpenOnboarding={() => setActiveSheet('onboarding')}
        />
      )}

      {activeSheet === 'onboarding' && (
        <OnboardingSheet onClose={() => setActiveSheet(null)} />
      )}

      {activeSheet === 'favorites' && (
        <FavoritesSheet
          onClose={() => setActiveSheet(null)}
          onSelect={(coord, name) => movePinAndCamera(coord, name)}
          onSelectAndLock={(coord, name) => {
            movePinAndCamera(coord, name);
            store.lockLocation(coord);
          }}
        />
      )}

      {activeSheet === 'coordinates' && (
        <CoordinatesSheet
          initialCoordinate={selectedCoord}
          onClose={() => setActiveSheet(null)}
          onMovePin={(coord) => movePinAndCamera(coord)}
          onMoveAndLock={(coord) => {
            movePinAndCamera(coord);
            store.lockLocation(coord);
          }}
        />
      )}

      {showSaveFavoriteModal && selectedCoord && (
        <SaveFavoriteModal
          initialName={store.selectedPlaceName ?? ''}
          onSave={(name) => {
            store.addFavorite(name, selectedCoord);
            setShowSaveFavoriteModal(false);
          }}
          onCancel={() => setShowSaveFavoriteModal(false)}
        />
      )}
    </div>
  );
}

export default function App() {
  return (
    <PinLockProvider>
      <PinLockWorkspace />
    </PinLockProvider>
  );
}
