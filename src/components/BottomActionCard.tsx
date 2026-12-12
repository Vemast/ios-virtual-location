import { useEffect, useRef, useState } from 'react';
import {
  AlertTriangle,
  Check,
  Copy,
  CornerUpRight,
  Hand,
  Hash,
  Loader2,
  Lock,
  Navigation,
  NavigationOff,
  RotateCw,
  ShieldCheck,
  Sparkles,
  Star,
} from 'lucide-react';
import { usePinLockStore } from '../store';
import type { Coordinate } from '../types';

interface BottomActionCardProps {
  selectedCoord: Coordinate | null;
  onRequestSaveFavorite: () => void;
  onSelectCurrentLocation: () => void;
  onOpenFavorites: () => void;
  onOpenCoordinates: () => void;
  onOpenSetup: () => void;
  onOpenSettings: () => void;
}

export function BottomActionCard({
  selectedCoord,
  onRequestSaveFavorite,
  onSelectCurrentLocation,
  onOpenFavorites,
  onOpenCoordinates,
  onOpenSetup,
  onOpenSettings,
}: BottomActionCardProps) {
  const store = usePinLockStore();
  const [copiedRecently, setCopiedRecently] = useState(false);
  const copyTimerRef = useRef<number | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
    };
  }, []);

  const alreadySaved = selectedCoord ? store.isCoordinateSaved(selectedCoord) : false;
  const matchesLocked = selectedCoord ? store.isCoordinateAlreadyLocked(selectedCoord) : false;

  const primaryButtonTitle = (() => {
    switch (store.status.state) {
      case 'starting_vpn':
        return 'Starting Tunnel…';
      case 'connecting':
        return 'Connecting…';
      case 'mounting_ddi':
        return 'Preparing Offline Mode…';
      case 'reconnecting':
        return 'Reconnecting…';
      case 'resetting':
        return 'Resetting…';
      case 'error':
        return 'Retry Lock Here';
      case 'locked':
        return matchesLocked ? 'Locked Here' : 'Move Lock Here';
      default:
        return 'Lock Location Here';
    }
  })();

  const renderPrimaryIcon = () => {
    if (store.isBusy) {
      return <Loader2 className="h-4 w-4 animate-spin" />;
    }
    if (store.status.state === 'locked') {
      return matchesLocked ? (
        <ShieldCheck className="h-4 w-4" />
      ) : (
        <CornerUpRight className="h-4 w-4" />
      );
    }
    if (store.status.state === 'error') {
      return <RotateCw className="h-4 w-4" />;
    }
    return <Lock className="h-4 w-4" />;
  };

  const resetButton = (
    <button
      type="button"
      onClick={() => store.resetLocation()}
      disabled={store.status.state === 'resetting'}
      className="inline-flex min-h-[44px] shrink-0 items-center justify-center gap-1.5 rounded-[14px] bg-red-500 px-4 text-[15px] font-semibold text-white shadow-sm transition-all hover:bg-red-600 active:scale-[0.98] disabled:opacity-60 cursor-pointer"
      aria-label="Reset to real GPS"
    >
      <NavigationOff className="h-4 w-4" />
      <span>Reset</span>
    </button>
  );

  return (
    <div className="pinlock-glass-card flex w-full flex-col gap-3 rounded-[22px] p-4">
      {selectedCoord ? (
        <div className="flex items-center gap-2">
          <div className="min-w-0 flex-1">
            <div className="flex items-center gap-1.5">
              <h2 className="truncate text-[16px] font-bold leading-snug text-slate-900">
                {store.selectedPlaceName ?? 'Selected Pin'}
              </h2>
              {matchesLocked && (
                <Lock className="h-3.5 w-3.5 shrink-0 text-emerald-600" aria-label="Currently locked" />
              )}
            </div>
            <p className="font-mono text-[13px] tabular-nums text-slate-600 select-text">
              {selectedCoord.latitude.toFixed(6)}, {selectedCoord.longitude.toFixed(6)}
            </p>
          </div>

          <button
            type="button"
            onClick={onRequestSaveFavorite}
            className={`inline-flex h-8 shrink-0 items-center gap-1.5 rounded-lg px-2.5 text-[13px] font-semibold transition-colors cursor-pointer ${
              alreadySaved
                ? 'bg-amber-400/20 text-amber-700 hover:bg-amber-400/30'
                : 'bg-blue-500/12 text-blue-600 hover:bg-blue-500/20'
            }`}
          >
            <Star className={`h-3.5 w-3.5 ${alreadySaved ? 'fill-amber-500 text-amber-500' : ''}`} />
            <span>{alreadySaved ? 'Saved' : 'Save Place'}</span>
          </button>

          <button
            type="button"
            onClick={() => {
              if (copyTimerRef.current !== null) window.clearTimeout(copyTimerRef.current);
              void store.copyCoordinates(selectedCoord);
              setCopiedRecently(true);
              copyTimerRef.current = window.setTimeout(() => setCopiedRecently(false), 1800);
            }}
            className={`inline-flex h-8 w-8 shrink-0 items-center justify-center rounded-lg transition-colors cursor-pointer ${
              copiedRecently
                ? 'bg-emerald-500/15 text-emerald-600'
                : 'bg-slate-900/8 text-slate-600 hover:bg-slate-900/12'
            }`}
            aria-label={copiedRecently ? 'Coordinates copied' : 'Copy coordinates'}
          >
            {copiedRecently ? <Check className="h-4 w-4" /> : <Copy className="h-4 w-4" />}
          </button>
        </div>
      ) : (
        <div className="flex items-center gap-3">
          <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-blue-500/12 text-blue-600">
            <Hand className="h-4.5 w-4.5" />
          </div>
          <div className="min-w-0 flex-1">
            <h2 className="text-[15.5px] font-bold leading-snug text-slate-900">
              Tap the Map to Drop a Pin
            </h2>
            <p className="text-[12px] text-slate-600">
              Or search above, paste coordinates, or pick a saved place.
            </p>
          </div>
        </div>
      )}

      {!store.isReadyToLock ? (
        <button
          type="button"
          onClick={onOpenSetup}
          className="flex w-full items-center gap-2.5 rounded-[14px] bg-amber-500/15 p-3 text-left transition-colors hover:bg-amber-500/20 cursor-pointer"
        >
          <Sparkles className="h-4 w-4 shrink-0 text-amber-600" />
          <div className="min-w-0 flex-1">
            <div className="text-[13.5px] font-bold text-slate-900">2-Step Setup Needed</div>
            <div className="text-[12px] leading-snug text-slate-600">
              Import your pairing file &amp; turn WireGuard ON to enable locking.
            </div>
          </div>
          <span className="shrink-0 text-[13px] font-bold text-blue-600">Start Setup</span>
        </button>
      ) : store.status.state === 'error' ? (
        <div className="flex items-center gap-2.5 rounded-[14px] bg-red-500/12 p-3">
          <AlertTriangle className="h-4 w-4 shrink-0 text-red-600" />
          <p className="min-w-0 flex-1 text-[12.5px] leading-snug text-slate-900">
            {store.friendlyErrorAdvice}
          </p>
          <button
            type="button"
            onClick={onOpenSettings}
            className="shrink-0 rounded-lg bg-white/80 px-2.5 py-1.5 text-[12.5px] font-semibold text-slate-900 shadow-xs hover:bg-white cursor-pointer"
          >
            Settings
          </button>
        </div>
      ) : store.status.state === 'reconnecting' ? (
        <div className="flex items-center gap-2.5 rounded-[14px] bg-amber-500/15 p-3">
          <Loader2 className="h-4 w-4 shrink-0 animate-spin text-amber-600" />
          <p className="text-[12.5px] text-slate-900">
            Signal flickered — reconnecting automatically…
          </p>
        </div>
      ) : null}

      {selectedCoord ? (
        <div className="flex items-center gap-2.5">
          {!store.isReadyToLock ? (
            <button
              type="button"
              onClick={onOpenSetup}
              className="inline-flex min-h-[44px] flex-1 items-center justify-center gap-2 rounded-[14px] bg-blue-600 px-4 text-[15px] font-semibold text-white shadow-sm transition-all hover:bg-blue-700 active:scale-[0.98] cursor-pointer"
            >
              <ShieldCheck className="h-4 w-4" />
              <span>Open 2-Step Setup</span>
            </button>
          ) : (
            <button
              type="button"
              disabled={store.isBusy}
              onClick={() => store.lockLocation(selectedCoord)}
              className={`inline-flex min-h-[44px] flex-1 items-center justify-center gap-2 rounded-[14px] px-4 text-[15px] font-semibold text-white shadow-sm transition-all active:scale-[0.98] disabled:opacity-65 cursor-pointer ${
                matchesLocked
                  ? 'bg-emerald-600 hover:bg-emerald-700'
                  : 'bg-blue-600 hover:bg-blue-700'
              }`}
            >
              {renderPrimaryIcon()}
              <span>{primaryButtonTitle}</span>
            </button>
          )}

          {store.isLockActive && resetButton}
        </div>
      ) : (
        <div className="flex flex-wrap items-center gap-2">
          {store.liveCoordinate && (
            <button
              type="button"
              onClick={onSelectCurrentLocation}
              className="inline-flex min-h-[38px] items-center gap-1.5 rounded-xl bg-slate-900/8 px-3.5 text-[13.5px] font-semibold text-blue-600 transition-colors hover:bg-slate-900/12 cursor-pointer"
            >
              <Navigation className="h-3.5 w-3.5" />
              <span>Here</span>
            </button>
          )}
          <button
            type="button"
            onClick={onOpenFavorites}
            className="inline-flex min-h-[38px] items-center gap-1.5 rounded-xl bg-slate-900/8 px-3.5 text-[13.5px] font-semibold text-blue-600 transition-colors hover:bg-slate-900/12 cursor-pointer"
          >
            <Star className="h-3.5 w-3.5" />
            <span>Saved</span>
          </button>
          <button
            type="button"
            onClick={onOpenCoordinates}
            className="inline-flex min-h-[38px] items-center gap-1.5 rounded-xl bg-slate-900/8 px-3.5 text-[13.5px] font-semibold text-blue-600 transition-colors hover:bg-slate-900/12 cursor-pointer"
          >
            <Hash className="h-3.5 w-3.5" />
            <span>Coords</span>
          </button>
          {store.isLockActive && <div className="ml-auto">{resetButton}</div>}
        </div>
      )}
    </div>
  );
}
