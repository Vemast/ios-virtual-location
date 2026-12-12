import {
  AlertTriangle,
  BadgeCheck,
  CheckCircle2,
  CloudDownload,
  Copy,
  Info,
  Link2,
  Lock,
  MapPin,
  Navigation,
  NavigationOff,
  PlayCircle,
  Radio,
  Star,
  StopCircle,
  Trash2,
  WifiOff,
  X,
  XCircle,
} from 'lucide-react';
import type { ToastMessage } from '../types';

interface ToastBannerProps {
  toast: ToastMessage;
  onDismiss: () => void;
}

function ToastIcon({ name, className }: { name: string; className: string }) {
  switch (name) {
    case 'lock':
      return <Lock className={className} />;
    case 'pin':
      return <MapPin className={className} />;
    case 'location':
      return <Navigation className={className} />;
    case 'reset':
      return <NavigationOff className={className} />;
    case 'star':
      return <Star className={className} />;
    case 'copy':
      return <Copy className={className} />;
    case 'check':
      return <CheckCircle2 className={className} />;
    case 'seal':
      return <BadgeCheck className={className} />;
    case 'warning':
      return <AlertTriangle className={className} />;
    case 'error':
      return <XCircle className={className} />;
    case 'download':
      return <CloudDownload className={className} />;
    case 'offline':
      return <WifiOff className={className} />;
    case 'link':
      return <Link2 className={className} />;
    case 'play':
      return <PlayCircle className={className} />;
    case 'stop':
      return <StopCircle className={className} />;
    case 'radar':
      return <Radio className={className} />;
    case 'trash':
      return <Trash2 className={className} />;
    default:
      return <Info className={className} />;
  }
}

export function ToastBanner({ toast, onDismiss }: ToastBannerProps) {
  const palette = (() => {
    switch (toast.style) {
      case 'success':
        return { text: 'text-emerald-600', bg: 'bg-emerald-500/15' };
      case 'warning':
        return { text: 'text-amber-600', bg: 'bg-amber-500/15' };
      case 'error':
        return { text: 'text-red-600', bg: 'bg-red-500/15' };
      default:
        return { text: 'text-blue-600', bg: 'bg-blue-500/15' };
    }
  })();

  return (
    <button
      type="button"
      onClick={onDismiss}
      className="pinlock-glass-capsule flex w-full items-center gap-3 rounded-full px-4 py-2.5 text-left transition-all duration-200 active:scale-[0.98] cursor-pointer"
      aria-label={`${toast.title}${toast.subtitle ? `. ${toast.subtitle}` : ''}. Tap to dismiss`}
    >
      <span
        className={`flex h-7 w-7 shrink-0 items-center justify-center rounded-full ${palette.bg}`}
      >
        <ToastIcon name={toast.icon} className={`h-4 w-4 ${palette.text}`} />
      </span>

      <span className="min-w-0 flex-1">
        <span className="block truncate text-[14px] font-bold leading-tight text-slate-900">
          {toast.title}
        </span>
        {toast.subtitle && (
          <span className="block line-clamp-2 text-[12px] leading-snug text-slate-500">
            {toast.subtitle}
          </span>
        )}
      </span>

      <X className="h-3.5 w-3.5 shrink-0 text-slate-400" />
    </button>
  );
}
