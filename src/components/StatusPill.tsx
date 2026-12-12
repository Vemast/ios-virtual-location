import { Loader2 } from 'lucide-react';
import { usePinLockStore } from '../store';

interface StatusPillProps {
  onClick: () => void;
}

export function StatusPill({ onClick }: StatusPillProps) {
  const store = usePinLockStore();

  const indicatorColor = (() => {
    switch (store.status.state) {
      case 'locked':
        return { dot: 'bg-emerald-500', halo: 'bg-emerald-500/30', text: 'text-emerald-500' };
      case 'reconnecting':
      case 'starting_vpn':
      case 'connecting':
      case 'mounting_ddi':
      case 'pairing':
      case 'resetting':
        return { dot: 'bg-amber-500', halo: 'bg-amber-500/25', text: 'text-amber-500' };
      case 'error':
        return { dot: 'bg-red-500', halo: 'bg-red-500/25', text: 'text-red-500' };
      default:
        return { dot: 'bg-slate-400', halo: 'bg-slate-400/20', text: 'text-slate-400' };
    }
  })();

  return (
    <button
      type="button"
      onClick={onClick}
      className="pinlock-glass-capsule flex min-h-[44px] max-w-[min(70vw,310px)] items-center gap-2.5 rounded-full px-4 py-2 text-left transition-transform duration-200 active:scale-95 cursor-pointer"
      aria-label={`${store.friendlyStatusTitle}, ${store.friendlyStatusSubtitle}`}
    >
      <span className="relative flex h-[18px] w-[18px] shrink-0 items-center justify-center">
        {store.isBusy ? (
          <Loader2 className={`h-4 w-4 animate-spin ${indicatorColor.text}`} />
        ) : store.isLocked ? (
          <>
            <span
              className={`pinlock-status-breathe absolute h-[18px] w-[18px] rounded-full ${indicatorColor.halo}`}
            />
            <span className={`relative h-2.5 w-2.5 rounded-full ${indicatorColor.dot}`} />
          </>
        ) : (
          <span className={`h-2.5 w-2.5 rounded-full ${indicatorColor.dot}`} />
        )}
      </span>

      <span className="min-w-0 flex-1">
        <span className="flex items-center gap-1.5">
          <span className="truncate text-[14px] font-bold leading-tight text-slate-900">
            {store.friendlyStatusTitle}
          </span>
          {store.isLocked && !store.isOnline && (
            <span className="shrink-0 rounded-full bg-emerald-500/15 px-1.5 py-0.5 text-[10px] font-bold tracking-wide text-emerald-600">
              OFFLINE
            </span>
          )}
        </span>
        <span className="block truncate text-[11.5px] leading-tight text-slate-500">
          {store.friendlyStatusSubtitle}
        </span>
      </span>
    </button>
  );
}
