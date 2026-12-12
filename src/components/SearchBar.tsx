import { Hash, Loader2, MapPin, Search, Star, WifiOff, X } from 'lucide-react';
import { usePinLockStore } from '../store';
import type { ActiveSheet, SearchPlaceResult } from '../types';

interface SearchBarProps {
  query: string;
  onQueryChange: (value: string) => void;
  results: SearchPlaceResult[];
  isSearching: boolean;
  hasSearchedWithNoResults: boolean;
  onSubmitSearch: () => void;
  onSelectResult: (item: SearchPlaceResult) => void;
  onClearSearch: () => void;
  onOpenOfflineHelpers: (sheet: ActiveSheet) => void;
}

export function SearchBar({
  query,
  onQueryChange,
  results,
  isSearching,
  hasSearchedWithNoResults,
  onSubmitSearch,
  onSelectResult,
  onClearSearch,
  onOpenOfflineHelpers,
}: SearchBarProps) {
  const store = usePinLockStore();

  return (
    <div className="flex w-full flex-col gap-2">
      <form
        onSubmit={(e) => {
          e.preventDefault();
          onSubmitSearch();
        }}
        className="pinlock-glass-card flex items-center gap-2 rounded-[14px] px-3 py-2.5"
      >
        <Search className="h-4 w-4 shrink-0 text-slate-500" aria-hidden="true" />
        <input
          type="text"
          value={query}
          onChange={(e) => onQueryChange(e.target.value)}
          placeholder="Search city, address, or landmark…"
          autoComplete="off"
          className="min-w-0 flex-1 bg-transparent text-[15px] text-slate-900 placeholder:text-slate-500 focus:outline-none select-text"
        />
        {isSearching ? (
          <Loader2 className="h-4 w-4 shrink-0 animate-spin text-slate-500" />
        ) : query.length > 0 ? (
          <button
            type="button"
            onClick={onClearSearch}
            className="flex h-7 w-7 shrink-0 items-center justify-center rounded-full text-slate-500 hover:bg-slate-200/70 cursor-pointer"
            aria-label="Clear search"
          >
            <X className="h-4 w-4" />
          </button>
        ) : null}
      </form>

      {results.length > 0 && (
        <div className="pinlock-glass-card max-h-60 overflow-y-auto rounded-[14px] divide-y divide-slate-900/10">
          {results.map((item) => (
            <button
              key={item.id}
              type="button"
              onClick={() => onSelectResult(item)}
              className="flex min-h-[48px] w-full items-center gap-3 px-3 py-2.5 text-left transition-colors hover:bg-white/60 cursor-pointer"
            >
              <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-blue-500/15 text-blue-600">
                <MapPin className="h-4 w-4" />
              </span>
              <span className="min-w-0 flex-1">
                <span className="block truncate text-[14px] font-bold text-slate-900">
                  {item.name}
                </span>
                {item.subtitle && (
                  <span className="block truncate text-[12px] text-slate-500">
                    {item.subtitle}
                  </span>
                )}
              </span>
            </button>
          ))}
        </div>
      )}

      {results.length === 0 && hasSearchedWithNoResults && (
        <div className="pinlock-glass-card flex flex-col gap-2 rounded-[14px] p-3 text-left">
          <div className="flex items-center gap-2 text-[14px] font-bold text-slate-900">
            {store.isOnline ? (
              <Search className="h-4 w-4 text-slate-600" />
            ) : (
              <WifiOff className="h-4 w-4 text-amber-600" />
            )}
            <span>
              {store.isOnline
                ? `No places matched '${query}'`
                : 'Search is unavailable offline'}
            </span>
          </div>
          <p className="text-[12.5px] leading-snug text-slate-600">
            {store.isOnline
              ? 'Try a street address, neighborhood, or tap the map directly.'
              : 'Your locked pin still works offline! Pick a Saved Place, enter coordinates, or tap the map.'}
          </p>
          <div className="flex flex-wrap gap-2">
            <button
              type="button"
              onClick={() => onOpenOfflineHelpers('favorites')}
              className="inline-flex items-center gap-1.5 rounded-lg bg-slate-900/8 px-3 py-1.5 text-[12.5px] font-semibold text-blue-600 hover:bg-slate-900/12 cursor-pointer"
            >
              <Star className="h-3.5 w-3.5" />
              Saved Places
            </button>
            <button
              type="button"
              onClick={() => onOpenOfflineHelpers('coordinates')}
              className="inline-flex items-center gap-1.5 rounded-lg bg-slate-900/8 px-3 py-1.5 text-[12.5px] font-semibold text-blue-600 hover:bg-slate-900/12 cursor-pointer"
            >
              <Hash className="h-3.5 w-3.5" />
              Coordinates
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
