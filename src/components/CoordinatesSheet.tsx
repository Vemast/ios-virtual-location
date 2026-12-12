import { useMemo, useState } from 'react';
import { AlertTriangle, CheckCircle2, Clipboard, Info, Lock, MapPin } from 'lucide-react';
import { usePinLockStore } from '../store';
import type { Coordinate } from '../types';
import { SheetModal } from './SheetModal';

interface CoordinatesSheetProps {
  initialCoordinate: Coordinate | null;
  onClose: () => void;
  onMovePin: (coord: Coordinate) => void;
  onMoveAndLock: (coord: Coordinate) => void;
}

export function CoordinatesSheet({
  initialCoordinate,
  onClose,
  onMovePin,
  onMoveAndLock,
}: CoordinatesSheetProps) {
  const store = usePinLockStore();
  const [latText, setLatText] = useState(
    initialCoordinate ? initialCoordinate.latitude.toFixed(6) : '',
  );
  const [lngText, setLngText] = useState(
    initialCoordinate ? initialCoordinate.longitude.toFixed(6) : '',
  );
  const [pasteFeedback, setPasteFeedback] = useState<string | null>(null);

  const parsedCoordinate = useMemo<Coordinate | null>(() => {
    const lat = Number(latText.trim());
    const lng = Number(lngText.trim());
    if (
      latText.trim() === '' ||
      lngText.trim() === '' ||
      !Number.isFinite(lat) ||
      !Number.isFinite(lng) ||
      lat < -90 ||
      lat > 90 ||
      lng < -180 ||
      lng > 180
    ) {
      return null;
    }
    return { latitude: lat, longitude: lng };
  }, [latText, lngText]);

  const validationError = useMemo(() => {
    if (latText.trim() === '' || lngText.trim() === '') {
      return 'Enter both latitude and longitude.';
    }
    if (!parsedCoordinate) {
      return 'Latitude must be between -90 and 90; Longitude between -180 and 180.';
    }
    return null;
  }, [latText, lngText, parsedCoordinate]);

  const handlePasteFromClipboard = async () => {
    try {
      const raw = await navigator.clipboard.readText();
      if (!raw || !raw.trim()) {
        setPasteFeedback('Clipboard is empty.');
        return;
      }
      const matches = raw.match(/[-+]?\d+(?:\.\d+)?/g);
      const numbers = (matches ?? []).map((n) => Number(n)).filter((n) => Number.isFinite(n));
      if (
        numbers.length >= 2 &&
        numbers[0] >= -90 &&
        numbers[0] <= 90 &&
        numbers[1] >= -180 &&
        numbers[1] <= 180
      ) {
        setLatText(numbers[0].toFixed(6));
        setLngText(numbers[1].toFixed(6));
        setPasteFeedback(`Found: ${numbers[0].toFixed(5)}, ${numbers[1].toFixed(5)}`);
      } else {
        setPasteFeedback('No valid coordinates found in clipboard.');
      }
    } catch {
      setPasteFeedback('Clipboard access blocked — paste directly into the fields below.');
    }
  };

  return (
    <SheetModal
      title="Enter Coordinates"
      onClose={onClose}
      leftAction={
        <button
          type="button"
          onClick={onClose}
          className="text-[15px] font-medium text-blue-600 hover:text-blue-700 cursor-pointer"
        >
          Cancel
        </button>
      }
    >
      <div className="flex flex-col gap-5 p-4">
        <section className="flex flex-col gap-1.5">
          <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
            Quick Paste
          </h3>
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
            <button
              type="button"
              onClick={() => void handlePasteFromClipboard()}
              className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 cursor-pointer"
            >
              <Clipboard className="h-4 w-4 shrink-0" />
              <span>Paste Coordinates from Clipboard</span>
            </button>
            {pasteFeedback && (
              <div
                className={`flex items-center gap-2 px-4 py-2.5 text-[13px] ${
                  pasteFeedback.includes('Found') ? 'text-emerald-600' : 'text-amber-600'
                }`}
              >
                {pasteFeedback.includes('Found') ? (
                  <CheckCircle2 className="h-4 w-4 shrink-0" />
                ) : (
                  <Info className="h-4 w-4 shrink-0" />
                )}
                <span>{pasteFeedback}</span>
              </div>
            )}
          </div>
          <p className="px-3 text-[12px] text-slate-500">
            Accepts pairs like 37.774900, -122.419400 copied from Apple Maps or Google Maps.
          </p>
        </section>

        <section className="flex flex-col gap-1.5">
          <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
            Coordinates (WGS-84)
          </h3>
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
            <label className="flex items-center justify-between gap-3 px-4 py-3">
              <span className="text-[15px] text-slate-900">Latitude</span>
              <input
                type="text"
                inputMode="decimal"
                placeholder="37.774900"
                value={latText}
                onChange={(e) => setLatText(e.target.value)}
                className="w-44 bg-transparent text-right font-mono text-[15px] tabular-nums text-slate-900 placeholder:text-slate-400 focus:outline-none select-text"
              />
            </label>
            <label className="flex items-center justify-between gap-3 px-4 py-3">
              <span className="text-[15px] text-slate-900">Longitude</span>
              <input
                type="text"
                inputMode="decimal"
                placeholder="-122.419400"
                value={lngText}
                onChange={(e) => setLngText(e.target.value)}
                className="w-44 bg-transparent text-right font-mono text-[15px] tabular-nums text-slate-900 placeholder:text-slate-400 focus:outline-none select-text"
              />
            </label>
            {validationError && (
              <div className="flex items-center gap-2 px-4 py-2.5 text-[12.5px] text-red-600">
                <AlertTriangle className="h-4 w-4 shrink-0" />
                <span>{validationError}</span>
              </div>
            )}
          </div>
        </section>

        <section className="flex flex-col gap-2.5">
          <button
            type="button"
            disabled={!parsedCoordinate}
            onClick={() => {
              if (!parsedCoordinate) return;
              store.showToast('Moved Pin', {
                subtitle: `${parsedCoordinate.latitude.toFixed(5)}, ${parsedCoordinate.longitude.toFixed(5)}`,
                icon: 'pin',
                style: 'info',
              });
              onMovePin(parsedCoordinate);
              onClose();
            }}
            className="inline-flex min-h-[44px] w-full items-center justify-center gap-2 rounded-[14px] bg-white px-4 text-[15px] font-semibold text-blue-600 shadow-xs transition-colors hover:bg-slate-50 disabled:opacity-45 cursor-pointer"
          >
            <MapPin className="h-4 w-4" />
            <span>Move Pin Here</span>
          </button>

          <button
            type="button"
            disabled={!parsedCoordinate}
            onClick={() => {
              if (!parsedCoordinate) return;
              onMoveAndLock(parsedCoordinate);
              onClose();
            }}
            className="inline-flex min-h-[44px] w-full items-center justify-center gap-2 rounded-[14px] bg-blue-600 px-4 text-[15px] font-semibold text-white shadow-sm transition-colors hover:bg-blue-700 disabled:opacity-45 cursor-pointer"
          >
            <Lock className="h-4 w-4" />
            <span>Move Pin &amp; Lock Now</span>
          </button>
        </section>
      </div>
    </SheetModal>
  );
}
