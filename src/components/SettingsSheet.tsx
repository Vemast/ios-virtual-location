import { useEffect, useRef, useState } from 'react';
import {
  AlertCircle,
  AlertTriangle,
  ArrowDownCircle,
  BadgeCheck,
  BookOpen,
  CheckCircle2,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  CloudDownload,
  Copy,
  Download,
  FilePlus2,
  Link2,
  Loader2,
  Navigation,
  NavigationOff,
  PlayCircle,
  StopCircle,
  Trash2,
  Wrench,
} from 'lucide-react';
import { usePinLockStore } from '../store';
import { SheetModal } from './SheetModal';

interface SettingsSheetProps {
  onClose: () => void;
  onOpenOnboarding: () => void;
}

const FAQ_ITEMS = [
  {
    q: 'Will it work offline or underground?',
    a: 'Yes. Everything runs directly on your iPhone over a local WireGuard loopback (127.0.0.1), so no Wi-Fi or cell service is required while underground, on flights, or in poor reception. PinLock also monitors signal changes and reconnects within seconds if iOS pauses the tunnel.',
  },
  {
    q: 'When does my pinned location reset?',
    a: 'Only when you tap Reset, swipe PinLock closed in the App Switcher, turn WireGuard off, or restart your phone. You can unplug USB, switch apps, and lock your screen normally.',
  },
  {
    q: 'How do I refresh after 7 days?',
    a: 'Free Apple ID apps expire every 7 days. Plug your iPhone into your PC, open iloader, and import PinLock.ipa again. Your pairing file, WireGuard tunnel, and saved places remain intact.',
  },
  {
    q: 'How do I completely turn off PinLock?',
    a: '1. Open PinLock and tap Reset (wait for Real GPS to appear).\n2. Swipe PinLock closed in the iOS App Switcher.\n3. Open the WireGuard app and switch PinLock OFF.\n\nIf you jumped across countries and Apple Maps looks slow to update indoors, step near a window or toggle Airplane Mode ON for 5 seconds, then back OFF. If needed, turn WireGuard back ON and tap Force Reset GPS to Real Location above.',
  },
  {
    q: 'How do I uninstall PinLock from iPhone & PC?',
    a: 'On iPhone: First reset your location in PinLock while WireGuard is ON. Next, open WireGuard and swipe left to delete the PinLock tunnel (and delete WireGuard if you no longer use it). Then delete the PinLock app from your Home Screen (this also removes its pairing file and cached offline image), remove your burner Apple ID profile in Settings → General → VPN & Device Management, and optionally turn Developer Mode OFF in Settings → Privacy & Security.\n\nOn PC (Windows/Mac): Delete PinLock.ipa, PinLock-Setup, and any backup PinLock.rppairing file, then optionally sign out of and uninstall iLoader (and Apple Devices on Windows).',
  },
];

export function SettingsSheet({ onClose, onOpenOnboarding }: SettingsSheetProps) {
  const store = usePinLockStore();
  const [showAdvanced, setShowAdvanced] = useState(false);
  const [copiedConfig, setCopiedConfig] = useState(false);
  const [copiedLogs, setCopiedLogs] = useState(false);
  const [openFaqIdx, setOpenFaqIdx] = useState<number | null>(null);

  const [deviceIPInput, setDeviceIPInput] = useState(store.status.device_ip);
  const [rpPortInput, setRpPortInput] = useState(String(store.status.rp_port));

  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const copyConfigTimerRef = useRef<number | null>(null);
  const copyLogsTimerRef = useRef<number | null>(null);

  useEffect(() => {
    setDeviceIPInput(store.status.device_ip);
  }, [store.status.device_ip]);

  useEffect(() => {
    setRpPortInput(String(store.status.rp_port));
  }, [store.status.rp_port]);

  useEffect(() => {
    return () => {
      if (copyConfigTimerRef.current !== null) window.clearTimeout(copyConfigTimerRef.current);
      if (copyLogsTimerRef.current !== null) window.clearTimeout(copyLogsTimerRef.current);
    };
  }, []);

  const alwaysLocationGranted = store.locationAuthStatus === 'authorizedAlways';
  const backgroundPermissionLabel = (() => {
    switch (store.locationAuthStatus) {
      case 'authorizedAlways':
        return 'Always';
      case 'authorizedWhenInUse':
        return 'When In Use';
      case 'denied':
        return 'Blocked';
      default:
        return 'Not Set';
    }
  })();

  if (showAdvanced) {
    return (
      <SheetModal
        title="Advanced & Diagnostics"
        onClose={onClose}
        leftAction={
          <button
            type="button"
            onClick={() => setShowAdvanced(false)}
            className="inline-flex items-center gap-0.5 text-[15px] font-medium text-blue-600 hover:text-blue-700 cursor-pointer"
          >
            <ChevronLeft className="h-4.5 w-4.5 -ml-1" />
            <span>Settings</span>
          </button>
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
        <div className="flex flex-col gap-5 p-4">
          <section className="flex flex-col gap-1.5">
            <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
              Pairing &amp; Ports
            </h3>
            <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
              <button
                type="button"
                disabled={store.status.state === 'pairing'}
                onClick={() => store.pairOnDevice()}
                className="flex w-full items-center justify-between px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 disabled:opacity-50 cursor-pointer"
              >
                <span className="flex items-center gap-2.5">
                  <Link2 className="h-4 w-4" />
                  <span>
                    {store.status.state === 'pairing'
                      ? 'Pairing (check iOS prompt)…'
                      : 'Pair Directly On-Device'}
                  </span>
                </span>
                {store.status.state === 'pairing' && <Loader2 className="h-4 w-4 animate-spin" />}
              </button>

              {store.status.has_pairing_file && (
                <button
                  type="button"
                  onClick={() => store.clearPairingFile()}
                  className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-red-600 hover:bg-slate-50 cursor-pointer"
                >
                  <Trash2 className="h-4 w-4" />
                  <span>Clear Stored Pairing File</span>
                </button>
              )}

              <div className="flex items-center gap-2 px-4 py-2.5">
                <span className="flex-1 text-[15px] text-slate-900">Remote Pairing Port</span>
                <input
                  type="text"
                  inputMode="numeric"
                  value={rpPortInput}
                  onChange={(e) => setRpPortInput(e.target.value)}
                  className="w-20 rounded-lg border border-slate-200 px-2 py-1 text-right font-mono text-[14px] text-slate-900 focus:border-blue-500 focus:outline-none select-text"
                />
                <button
                  type="button"
                  onClick={() => {
                    const parsed = Number.parseInt(rpPortInput.trim(), 10);
                    if (Number.isInteger(parsed) && parsed > 0 && parsed <= 65535) {
                      store.setRpPort(parsed);
                    } else {
                      store.showToast('Invalid Port', {
                        subtitle: 'Enter a port between 1 and 65535',
                        icon: 'error',
                        style: 'error',
                      });
                    }
                  }}
                  className="rounded-lg bg-slate-100 px-3 py-1.5 text-[13px] font-semibold text-blue-600 hover:bg-slate-200 cursor-pointer"
                >
                  Save
                </button>
              </div>

              <div className="flex items-center gap-3 px-4 py-3">
                <div className="min-w-0 flex-1">
                  <div className="text-[14.5px] font-medium text-slate-900">
                    Local Service Discovery
                  </div>
                  <div className="truncate text-[12px] text-slate-500">
                    {store.bonjourStatusText}
                  </div>
                </div>
                {store.isScanningBonjour && (
                  <Loader2 className="h-4 w-4 shrink-0 animate-spin text-slate-500" />
                )}
                <button
                  type="button"
                  onClick={() => store.rescanBonjour()}
                  className="shrink-0 rounded-lg bg-slate-100 px-3 py-1.5 text-[13px] font-semibold text-blue-600 hover:bg-slate-200 cursor-pointer"
                >
                  Rescan
                </button>
              </div>
            </div>
            <p className="px-3 text-[12px] text-slate-500">
              Most users only need to import PinLock.rppairing in Settings. Port 49152 works
              automatically on iOS 26/27.
            </p>
          </section>

          <section className="flex flex-col gap-1.5">
            <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
              Tunnel Engine
            </h3>
            <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
              <label className="flex items-center justify-between gap-3 px-4 py-3">
                <span className="text-[15px] text-slate-900">Loopback VPN Mode</span>
                <select
                  value={store.status.use_internal_wg ? 'internal' : 'external'}
                  onChange={(e) => {
                    const internal = e.target.value === 'internal';
                    store.setTunnelConfig(deviceIPInput, internal);
                  }}
                  className="rounded-lg bg-slate-100 px-2.5 py-1.5 text-[13.5px] font-medium text-slate-800 focus:outline-none cursor-pointer"
                >
                  <option value="internal">Built-in WireGuard (App Store)</option>
                  <option value="external">External Loopback VPN</option>
                </select>
              </label>

              {store.status.use_internal_wg ? (
                <>
                  <div className="flex items-center justify-between px-4 py-3">
                    <span className="text-[15px] text-slate-900">Local Loopback Server</span>
                    <span
                      className={`text-[14px] font-bold ${
                        store.status.wg_running ? 'text-emerald-600' : 'text-slate-500'
                      }`}
                    >
                      {store.status.wg_running
                        ? `Listening (:${store.status.wg_port})`
                        : 'Stopped'}
                    </span>
                  </div>

                  <button
                    type="button"
                    onClick={() => store.toggleWgListener(!store.status.wg_running)}
                    className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 cursor-pointer"
                  >
                    {store.status.wg_running ? (
                      <StopCircle className="h-4 w-4 text-red-500" />
                    ) : (
                      <PlayCircle className="h-4 w-4 text-emerald-600" />
                    )}
                    <span>
                      {store.status.wg_running ? 'Stop Local Server' : 'Start Local Server'}
                    </span>
                  </button>
                </>
              ) : (
                <>
                  <div className="flex items-center justify-between gap-3 px-4 py-3">
                    <span className="text-[15px] text-slate-900">Device Tunnel IP</span>
                    <input
                      type="text"
                      value={deviceIPInput}
                      onChange={(e) => setDeviceIPInput(e.target.value)}
                      placeholder="10.7.0.1"
                      className="w-36 rounded-lg border border-slate-200 px-2.5 py-1 text-right font-mono text-[14px] text-slate-900 focus:border-blue-500 focus:outline-none select-text"
                    />
                  </div>
                  <button
                    type="button"
                    onClick={() => store.setTunnelConfig(deviceIPInput, false)}
                    className="flex w-full items-center justify-center px-4 py-3 text-[15px] font-semibold text-blue-600 hover:bg-slate-50 cursor-pointer"
                  >
                    Save Tunnel IP
                  </button>
                </>
              )}
            </div>
          </section>

          <section className="flex flex-col gap-1.5">
            <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
              Diagnostic Logs
            </h3>
            <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
              <div className="max-h-56 overflow-y-auto p-3.5">
                {store.logs.length === 0 ? (
                  <p className="text-[13px] text-slate-500">No diagnostic logs recorded yet.</p>
                ) : (
                  <div className="flex flex-col gap-1 font-mono text-[11.5px] leading-relaxed text-slate-700 select-text">
                    {store.logs.map((line, idx) => (
                      <div key={idx} className="break-words">
                        {line}
                      </div>
                    ))}
                  </div>
                )}
              </div>

              <button
                type="button"
                onClick={() => {
                  if (copyLogsTimerRef.current !== null) {
                    window.clearTimeout(copyLogsTimerRef.current);
                  }
                  void store.copyDiagnosticLogs();
                  setCopiedLogs(true);
                  copyLogsTimerRef.current = window.setTimeout(() => setCopiedLogs(false), 2000);
                }}
                className={`flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium hover:bg-slate-50 cursor-pointer ${
                  copiedLogs ? 'text-emerald-600' : 'text-blue-600'
                }`}
              >
                {copiedLogs ? (
                  <CheckCircle2 className="h-4 w-4" />
                ) : (
                  <Copy className="h-4 w-4" />
                )}
                <span>{copiedLogs ? 'Copied Logs' : 'Copy Diagnostic Logs'}</span>
              </button>
            </div>
          </section>
        </div>
      </SheetModal>
    );
  }

  return (
    <SheetModal
      title="Settings"
      onClose={onClose}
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
      <input
        ref={fileInputRef}
        type="file"
        accept=".rppairing,.plist,.mobiledevicepairing,*/*"
        className="hidden"
        onChange={(e) => {
          const file = e.target.files?.[0];
          if (file) {
            void store.importPairingFile(file);
          }
          e.target.value = '';
        }}
      />

      <div className="flex flex-col gap-5 p-4">
        <div className="flex items-center gap-3 rounded-[14px] bg-white p-4 shadow-xs">
          {store.isReadyToLock ? (
            <BadgeCheck className="h-7 w-7 shrink-0 text-emerald-600" />
          ) : (
            <AlertTriangle className="h-7 w-7 shrink-0 text-amber-500" />
          )}
          <div className="min-w-0 flex-1">
            <div className="text-[16px] font-bold text-slate-900">
              {store.isReadyToLock ? 'Ready to Lock Anywhere' : 'Setup Almost Done'}
            </div>
            <p className="mt-0.5 text-[12.5px] leading-snug text-slate-500">
              {store.isReadyToLock
                ? 'Pairing file installed. Keep PinLock ON in WireGuard when locking.'
                : 'Import PinLock.rppairing below, then turn PinLock ON in WireGuard.'}
            </p>
          </div>
        </div>

        <section className="flex flex-col gap-1.5">
          <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
            Connection Essentials
          </h3>
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
            <div className="flex items-center justify-between px-4 py-3">
              <span className="text-[15px] text-slate-900">Device Pairing</span>
              <span
                className={`inline-flex items-center gap-1.5 text-[14px] font-bold ${
                  store.isReadyToLock ? 'text-emerald-600' : 'text-amber-600'
                }`}
              >
                {store.isReadyToLock ? (
                  <CheckCircle2 className="h-4 w-4" />
                ) : (
                  <AlertCircle className="h-4 w-4" />
                )}
                <span>{store.isReadyToLock ? 'Ready' : 'Missing'}</span>
              </span>
            </div>

            <button
              type="button"
              onClick={() => fileInputRef.current?.click()}
              className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 cursor-pointer"
            >
              <FilePlus2 className="h-4 w-4 shrink-0" />
              <span>
                {store.isReadyToLock
                  ? 'Replace Pairing File (.rppairing)'
                  : 'Import Pairing File (.rppairing)'}
              </span>
            </button>

            <button
              type="button"
              onClick={() => store.downloadWgConfig()}
              className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 cursor-pointer"
            >
              <Download className="h-4 w-4 shrink-0" />
              <span>Download Config for WireGuard (.conf)</span>
            </button>

            <button
              type="button"
              onClick={() => {
                if (copyConfigTimerRef.current !== null) {
                  window.clearTimeout(copyConfigTimerRef.current);
                }
                void store.copyWgConfig();
                setCopiedConfig(true);
                copyConfigTimerRef.current = window.setTimeout(() => setCopiedConfig(false), 2000);
              }}
              className={`flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium hover:bg-slate-50 cursor-pointer ${
                copiedConfig ? 'text-emerald-600' : 'text-blue-600'
              }`}
            >
              {copiedConfig ? (
                <CheckCircle2 className="h-4 w-4 shrink-0" />
              ) : (
                <Copy className="h-4 w-4 shrink-0" />
              )}
              <span>{copiedConfig ? 'Copied WireGuard Config' : 'Copy WireGuard Config'}</span>
            </button>

            <div className="flex items-center justify-between px-4 py-3">
              <span className="text-[15px] text-slate-900">Background Location</span>
              <span
                className={`text-[14px] font-bold ${
                  alwaysLocationGranted ? 'text-emerald-600' : 'text-amber-600'
                }`}
              >
                {backgroundPermissionLabel}
              </span>
            </div>

            {!alwaysLocationGranted && (
              <button
                type="button"
                onClick={() => store.requestLocationPermission()}
                className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 cursor-pointer"
              >
                <Navigation className="h-4 w-4 shrink-0" />
                <span>Allow Background Location</span>
              </button>
            )}

            <button
              type="button"
              disabled={store.status.state === 'resetting'}
              onClick={() => store.forceResetGPS()}
              className="flex w-full items-center justify-between px-4 py-3 text-left text-[15px] font-medium text-red-600 hover:bg-slate-50 disabled:opacity-50 cursor-pointer"
            >
              <span className="flex items-center gap-2.5">
                <NavigationOff className="h-4 w-4 shrink-0" />
                <span>
                  {store.status.state === 'resetting'
                    ? 'Resetting to Real GPS…'
                    : 'Force Reset GPS to Real Location'}
                </span>
              </span>
              {store.status.state === 'resetting' && <Loader2 className="h-4 w-4 animate-spin" />}
            </button>
          </div>
          <p className="px-3 text-[12px] text-slate-500">
            Set Location to &apos;Always&apos; and keep the PinLock switch ON in the WireGuard app
            so your pin does not drop when you lock your screen.
          </p>
        </section>

        <section className="flex flex-col gap-1.5">
          <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
            Offline Mode
          </h3>
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
            <div className="flex items-center gap-3 px-4 py-3">
              {store.status.ddi_status === 'downloading' ? (
                <Loader2 className="h-5 w-5 shrink-0 animate-spin text-blue-600" />
              ) : store.status.has_cached_ddi ? (
                <CheckCircle2 className="h-5 w-5 shrink-0 text-emerald-600" />
              ) : (
                <CloudDownload className="h-5 w-5 shrink-0 text-amber-500" />
              )}
              <div className="min-w-0 flex-1">
                <div className="text-[14.5px] font-bold text-slate-900">
                  {store.status.has_cached_ddi
                    ? 'Ready for Offline Mode'
                    : 'Offline Support Needed Once'}
                </div>
                <div
                  className={`text-[12px] ${
                    store.status.ddi_status === 'error' ? 'text-red-600' : 'text-slate-500'
                  }`}
                >
                  {store.status.ddi_message}
                </div>
              </div>
            </div>

            {!store.status.has_cached_ddi && (
              <button
                type="button"
                disabled={store.status.ddi_status === 'downloading'}
                onClick={() => store.downloadDdi()}
                className="flex w-full items-center justify-between px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 disabled:opacity-50 cursor-pointer"
              >
                <span className="flex items-center gap-2.5">
                  <ArrowDownCircle className="h-4 w-4 shrink-0" />
                  <span>
                    {store.status.ddi_status === 'downloading'
                      ? 'Downloading Offline Support…'
                      : 'Download Offline Support (~70 MB)'}
                  </span>
                </span>
                {store.status.ddi_status === 'downloading' && (
                  <Loader2 className="h-4 w-4 animate-spin" />
                )}
              </button>
            )}
          </div>
          <p className="px-3 text-[12px] text-slate-500">
            Once cached and locked, your pin works completely offline—even underground in subways,
            tunnels, or Airplane Mode. If signal flickers, PinLock automatically reconnects.
          </p>
        </section>

        <section className="flex flex-col gap-1.5">
          <h3 className="px-3 text-[12px] font-medium uppercase tracking-wide text-slate-500">
            Help &amp; FAQ
          </h3>
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs divide-y divide-slate-900/8">
            <button
              type="button"
              onClick={onOpenOnboarding}
              className="flex w-full items-center gap-2.5 px-4 py-3 text-left text-[15px] font-medium text-blue-600 hover:bg-slate-50 cursor-pointer"
            >
              <BookOpen className="h-4 w-4 shrink-0" />
              <span>Open 3-Step Setup Guide</span>
            </button>

            {FAQ_ITEMS.map((item, idx) => {
              const isOpen = openFaqIdx === idx;
              return (
                <div key={item.q}>
                  <button
                    type="button"
                    onClick={() => setOpenFaqIdx(isOpen ? null : idx)}
                    className="flex w-full items-center justify-between gap-2 px-4 py-3 text-left text-[14.5px] font-medium text-slate-900 hover:bg-slate-50 cursor-pointer"
                  >
                    <span>{item.q}</span>
                    <ChevronDown
                      className={`h-4 w-4 shrink-0 text-slate-400 transition-transform ${
                        isOpen ? 'rotate-180' : ''
                      }`}
                    />
                  </button>
                  {isOpen && (
                    <div className="whitespace-pre-line px-4 pb-3.5 text-[13px] leading-relaxed text-slate-600">
                      {item.a}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        </section>

        <section className="flex flex-col gap-1.5">
          <div className="overflow-hidden rounded-[14px] bg-white shadow-xs">
            <button
              type="button"
              onClick={() => setShowAdvanced(true)}
              className="flex w-full items-center justify-between px-4 py-3.5 text-left text-[15px] font-medium text-slate-900 hover:bg-slate-50 cursor-pointer"
            >
              <span className="flex items-center gap-2.5">
                <Wrench className="h-4 w-4 text-slate-600" />
                <span>Advanced &amp; Diagnostics</span>
              </span>
              <ChevronRight className="h-4 w-4 text-slate-400" />
            </button>
          </div>
          <p className="px-3 text-[12px] text-slate-500">
            On-device pairing, port configuration, WireGuard server controls, and troubleshooting
            logs.
          </p>
        </section>
      </div>
    </SheetModal>
  );
}
