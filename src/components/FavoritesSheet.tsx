import { useState } from 'react';
import { Lock, Star, StarOff, Trash2 } from 'lucide-react';
import { usePinLockStore } from '../store';
import type { Coordinate } from '../types';
import { SheetModal } from './SheetModal';

interface FavoritesSheetProps {
  onClose: () => void;
  onSelect: (coord: Coordinate, name: string) => void;
  onSelectAndLock: (coord: Coordinate, name: string) => void;
}

export function FavoritesSheet({ onClose, onSelect, onSelectAndLock }: FavoritesSheetProps) {
  const store = usePinLockStore();
  const [editing, setEditing] = useState(false);

  return (
    <SheetModal
      title="Saved Places"
      onClose={onClose}
      leftAction={
        store.favorites.length > 0 ? (
          <button
            type="button"
            onClick={() => setEditing((v) => !v)}
            className="text-[15px] font-medium text-blue-600 hover:text-blue-700 cursor-pointer"
          >
            {editing ? 'Done' : 'Edit'}
          </button>
        ) : null
      }
      rightAction={
        <button
          type="button"
          onClick={onClose}
          className="text-[15px] font-semibold text-blue-600 hover:text-blue-700 cursor-pointer"
        >
          Done
        </button>
      }
    >
      {store.favorites.length === 0 ? (
        <div className="flex flex-col items-center justify-center px-8 py-16 text-center">
          <div className="mb-3 flex h-12 w-12 items-center justify-center rounded-full bg-slate-200 text-slate-500">
            <StarOff className="h-6 w-6" />
          </div>
          <h3 className="text-[17px] font-bold text-slate-900">No Saved Places</h3>
          <p className="mt-1.5 max-w-xs text-[13.5px] leading-relaxed text-slate-500">
            Drop a pin on the map and tap Save so you can jump back or lock offline anytime—even
            without cell service.
          </p>
        </div>
      ) : (
        <div className="p-4">
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
            {store.favorites.map((fav) => {
              const coord: Coordinate = { latitude: fav.latitude, longitude: fav.longitude };
              const isCurrentlyLocked = store.isCoordinateAlreadyLocked(coord);
              return (
                <div key={fav.id} className="flex items-center gap-3 px-3.5 py-3">
                  {editing && (
                    <button
                      type="button"
                      onClick={() => store.removeFavorite(fav.id)}
                      className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full bg-red-500 text-white hover:bg-red-600 cursor-pointer"
                      aria-label={`Remove ${fav.name}`}
                    >
                      <Trash2 className="h-3.5 w-3.5" />
                    </button>
                  )}

                  <button
                    type="button"
                    onClick={() => {
                      store.showToast(`Moved to ${fav.name}`, { icon: 'pin', style: 'info' });
                      onSelect(coord, fav.name);
                      onClose();
                    }}
                    className="flex min-w-0 flex-1 items-center gap-3 text-left cursor-pointer"
                  >
                    <span
                      className={`flex h-9 w-9 shrink-0 items-center justify-center rounded-full ${
                        isCurrentlyLocked
                          ? 'bg-emerald-500/15 text-emerald-600'
                          : 'bg-amber-400/20 text-amber-500'
                      }`}
                    >
                      {isCurrentlyLocked ? (
                        <Lock className="h-4 w-4" />
                      ) : (
                        <Star className="h-4 w-4 fill-current" />
                      )}
                    </span>

                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-[15px] font-semibold text-slate-900">
                        {fav.name}
                      </span>
                      <span className="block font-mono text-[12px] tabular-nums text-slate-500">
                        {fav.subtitle ?? `${fav.latitude.toFixed(5)}, ${fav.longitude.toFixed(5)}`}
                      </span>
                    </span>
                  </button>

                  {!editing && (
                    <button
                      type="button"
                      onClick={() => {
                        onSelectAndLock(coord, fav.name);
                        onClose();
                      }}
                      className={`min-h-[34px] shrink-0 rounded-lg px-3 text-[13px] font-semibold text-white transition-colors cursor-pointer ${
                        isCurrentlyLocked
                          ? 'bg-emerald-600 hover:bg-emerald-700'
                          : 'bg-blue-600 hover:bg-blue-700'
                      }`}
                    >
                      {isCurrentlyLocked ? 'Locked' : 'Lock'}
                    </button>
                  )}
                </div>
              );
            })}
          </div>
        </div>
      )}
    </SheetModal>
  );
}
