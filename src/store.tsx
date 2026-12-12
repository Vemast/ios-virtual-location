import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from 'react';
import { reverseGeocode } from './geocoding';
import type {
  Coordinate,
  EngineStatusPayload,
  LocationAuthStatus,
  PairingMode,
  SavedLocation,
  ToastMessage,
  ToastStyle,
  WgKeyBundle,
} from './types';

const FAVORITES_KEY = 'pinlock.savedLocations.v1';
const ONBOARDING_KEY = 'pinlock.hasSeenOnboarding.v1';
const WG_KEYS_KEY = 'pinlock.wgKeys.v1';
const ENGINE_PREFS_KEY = 'pinlock.enginePrefs.v1';

const DEFAULT_FALLBACK_COORD: Coordinate = {
  latitude: 37.7749,
  longitude: -122.4194,
};

interface PersistedEnginePrefs {
  has_pairing_file: boolean;
  pairing_mode: PairingMode;
  has_cached_ddi: boolean;
  device_ip: string;
  use_internal_wg: boolean;
  rp_port: number;
  wg_running: boolean;
}

function randomBase64Key(): string {
  const bytes = new Uint8Array(32);
  if (typeof crypto !== 'undefined' && crypto.getRandomValues) {
    crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < bytes.length; i++) {
      bytes[i] = Math.floor(Math.random() * 256);
    }
  }
  let binary = '';
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary);
}

function loadOrGenerateWgKeys(): WgKeyBundle {
  try {
    const raw = localStorage.getItem(WG_KEYS_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<WgKeyBundle>;
      if (
        parsed.server_private_b64 &&
        parsed.server_public_b64 &&
        parsed.client_private_b64 &&
        parsed.client_public_b64
      ) {
        return parsed as WgKeyBundle;
      }
    }
  } catch {
    // ignore storage errors
  }

  const bundle: WgKeyBundle = {
    server_private_b64: randomBase64Key(),
    server_public_b64: randomBase64Key(),
    client_private_b64: randomBase64Key(),
    client_public_b64: randomBase64Key(),
  };

  try {
    localStorage.setItem(WG_KEYS_KEY, JSON.stringify(bundle));
  } catch {
    // ignore storage errors
  }
  return bundle;
}

function loadEnginePrefs(): PersistedEnginePrefs {
  try {
    const raw = localStorage.getItem(ENGINE_PREFS_KEY);
    if (raw) {
      const parsed = JSON.parse(raw) as Partial<PersistedEnginePrefs>;
      return {
        has_pairing_file: parsed.has_pairing_file ?? true,
        pairing_mode: parsed.pairing_mode ?? 'remote_pairing',
        has_cached_ddi: parsed.has_cached_ddi ?? false,
        device_ip: parsed.device_ip ?? '10.7.0.1',
        use_internal_wg: parsed.use_internal_wg ?? true,
        rp_port: parsed.rp_port ?? 49152,
        wg_running: parsed.wg_running ?? true,
      };
    }
  } catch {
    // ignore
  }
  return {
    has_pairing_file: true,
    pairing_mode: 'remote_pairing',
    has_cached_ddi: false,
    device_ip: '10.7.0.1',
    use_internal_wg: true,
    rp_port: 49152,
    wg_running: true,
  };
}

function saveEnginePrefs(prefs: PersistedEnginePrefs): void {
  try {
    localStorage.setItem(ENGINE_PREFS_KEY, JSON.stringify(prefs));
  } catch {
    // ignore
  }
}

function loadSavedLocations(): SavedLocation[] {
  try {
    const raw = localStorage.getItem(FAVORITES_KEY);
    if (!raw) return [];
    const parsed = JSON.parse(raw);
    if (Array.isArray(parsed)) return parsed as SavedLocation[];
  } catch {
    // ignore
  }
  return [];
}

function timestampLog(message: string): string {
  const now = new Date();
  const hh = String(now.getHours()).padStart(2, '0');
  const mm = String(now.getMinutes()).padStart(2, '0');
  const ss = String(now.getSeconds()).padStart(2, '0');
  return `[${hh}:${mm}:${ss}] ${message}`;
}

function isValidIPv4(ip: string): boolean {
  const parts = ip.trim().split('.');
  if (parts.length !== 4) return false;
  return parts.every((part) => {
    if (!/^\d{1,3}$/.test(part)) return false;
    const n = Number(part);
    return n >= 0 && n <= 255;
  });
}

export interface PinLockStoreValue {
  status: EngineStatusPayload;
  logs: string[];
  favorites: SavedLocation[];
  liveCoordinate: Coordinate | null;
  locationAuthStatus: LocationAuthStatus;
  isOnline: boolean;
  bonjourStatusText: string;
  isScanningBonjour: boolean;
  selectedPlaceName: string | null;
  setSelectedPlaceName: (name: string | null) => void;
  activeToast: ToastMessage | null;
  hasSeenOnboarding: boolean;

  isLocked: boolean;
  isBusy: boolean;
  isLockActive: boolean;
  isReadyToLock: boolean;
  needsSetupAttention: boolean;
  friendlyStatusTitle: string;
  friendlyStatusSubtitle: string;
  friendlyErrorAdvice: string;

  markOnboardingSeen: () => void;
  showToast: (title: string, options?: { subtitle?: string; icon?: string; style?: ToastStyle }) => void;
  dismissToast: () => void;
  cancelPendingGeocode: () => void;
  resolvePlaceName: (coord: Coordinate, knownName?: string | null) => void;
  isCoordinateAlreadyLocked: (coord: Coordinate) => boolean;
  isCoordinateSaved: (coord: Coordinate) => boolean;

  importPairingFile: (file: File) => Promise<void>;
  clearPairingFile: () => void;
  lockLocation: (coord: Coordinate) => void;
  resetLocation: () => void;
  forceResetGPS: () => void;
  downloadDdi: () => void;
  setTunnelConfig: (deviceIP: string, useInternalWG: boolean) => void;
  setRpPort: (port: number, silent?: boolean) => void;
  pairOnDevice: () => void;
  toggleWgListener: (start: boolean) => void;
  rescanBonjour: () => void;
  requestLocationPermission: () => void;

  wgConfigText: () => string;
  copyWgConfig: () => Promise<void>;
  downloadWgConfig: () => void;
  copyCoordinates: (coord: Coordinate) => Promise<void>;
  copyDiagnosticLogs: () => Promise<void>;

  addFavorite: (name: string, coordinate: Coordinate) => void;
  removeFavorite: (id: string) => void;
}

const PinLockStoreContext = createContext<PinLockStoreValue | null>(null);

export function PinLockProvider({ children }: { children: React.ReactNode }) {
  const initialPrefs = useMemo(() => loadEnginePrefs(), []);
  const wgKeysRef = useRef<WgKeyBundle>(loadOrGenerateWgKeys());

  const [status, setStatus] = useState<EngineStatusPayload>(() => ({
    state: 'idle',
    message: 'Ready',
    locked_lat: null,
    locked_lng: null,
    wg_running: initialPrefs.wg_running,
    wg_port: 51820,
    has_pairing_file: initialPrefs.has_pairing_file,
    pairing_mode: initialPrefs.pairing_mode,
    has_cached_ddi: initialPrefs.has_cached_ddi,
    device_ip: initialPrefs.device_ip,
    use_internal_wg: initialPrefs.use_internal_wg,
    rp_port: initialPrefs.rp_port,
    ddi_status: initialPrefs.has_cached_ddi ? 'ready' : 'not_downloaded',
    ddi_message: initialPrefs.has_cached_ddi ? 'Ready for offline use' : 'Not downloaded yet (~70 MB)',
    reconnect_attempt: 0,
  }));

  const [logs, setLogs] = useState<string[]>(() => [
    timestampLog('PinLock core initialized (Web Preview Mode — native iOS/WireGuard loopback simulated)'),
    timestampLog(`Local WireGuard loopback listener ${initialPrefs.wg_running ? 'listening on 127.0.0.1:51820' : 'stopped'}`),
    timestampLog(
      initialPrefs.has_pairing_file
        ? `Remote Pairing profile ready (${initialPrefs.device_ip}:${initialPrefs.rp_port})`
        : 'No pairing file installed yet — open Quick Setup to pair',
    ),
  ]);

  const [favorites, setFavorites] = useState<SavedLocation[]>(() => loadSavedLocations());
  const [liveCoordinate, setLiveCoordinate] = useState<Coordinate | null>(DEFAULT_FALLBACK_COORD);
  const [locationAuthStatus, setLocationAuthStatus] = useState<LocationAuthStatus>('authorizedWhenInUse');
  const [isOnline, setIsOnline] = useState<boolean>(() =>
    typeof navigator !== 'undefined' ? navigator.onLine : true,
  );
  const [bonjourStatusText, setBonjourStatusText] = useState<string>('Discovered Remote Pairing on port 49152');
  const [isScanningBonjour, setIsScanningBonjour] = useState<boolean>(false);
  const [selectedPlaceName, setSelectedPlaceName] = useState<string | null>(null);
  const [activeToast, setActiveToast] = useState<ToastMessage | null>(null);
  const [hasSeenOnboarding, setHasSeenOnboarding] = useState<boolean>(() => {
    try {
      return localStorage.getItem(ONBOARDING_KEY) === 'true';
    } catch {
      return false;
    }
  });

  const toastTimerRef = useRef<number | null>(null);
  const geocodeAbortRef = useRef<AbortController | null>(null);
  const actionTimersRef = useRef<number[]>([]);
  const statusRef = useRef(status);
  statusRef.current = status;

  const appendLog = useCallback((line: string) => {
    setLogs((prev) => [...prev.slice(-199), timestampLog(line)]);
  }, []);

  const clearActionTimers = useCallback(() => {
    for (const id of actionTimersRef.current) {
      window.clearTimeout(id);
    }
    actionTimersRef.current = [];
  }, []);

  const scheduleAction = useCallback((fn: () => void, ms: number) => {
    const id = window.setTimeout(fn, ms);
    actionTimersRef.current.push(id);
    return id;
  }, []);

  const dismissToast = useCallback(() => {
    if (toastTimerRef.current !== null) {
      window.clearTimeout(toastTimerRef.current);
      toastTimerRef.current = null;
    }
    setActiveToast(null);
  }, []);

  const showToast = useCallback(
    (title: string, options?: { subtitle?: string; icon?: string; style?: ToastStyle }) => {
      if (toastTimerRef.current !== null) {
        window.clearTimeout(toastTimerRef.current);
      }
      const id = `${Date.now()}-${Math.random().toString(36).slice(2, 7)}`;
      const toast: ToastMessage = {
        id,
        title,
        subtitle: options?.subtitle,
        icon: options?.icon ?? 'info',
        style: options?.style ?? 'info',
      };
      setActiveToast(toast);
      toastTimerRef.current = window.setTimeout(() => {
        setActiveToast((curr) => (curr?.id === id ? null : curr));
      }, 2800);
    },
    [],
  );

  // Persist engine prefs whenever relevant fields change
  useEffect(() => {
    saveEnginePrefs({
      has_pairing_file: status.has_pairing_file,
      pairing_mode: status.pairing_mode,
      has_cached_ddi: status.has_cached_ddi,
      device_ip: status.device_ip,
      use_internal_wg: status.use_internal_wg,
      rp_port: status.rp_port,
      wg_running: status.wg_running,
    });
  }, [
    status.has_pairing_file,
    status.pairing_mode,
    status.has_cached_ddi,
    status.device_ip,
    status.use_internal_wg,
    status.rp_port,
    status.wg_running,
  ]);

  // Network online/offline monitoring
  useEffect(() => {
    const handleOnline = () => {
      setIsOnline(true);
      appendLog('Network path changed: Online');
      if (statusRef.current.state === 'locked') {
        appendLog('Nudging loopback reconnect after network path change');
      }
    };
    const handleOffline = () => {
      setIsOnline(false);
      appendLog('Network path changed: Offline (local loopback remains active)');
    };
    window.addEventListener('online', handleOnline);
    window.addEventListener('offline', handleOffline);
    return () => {
      window.removeEventListener('online', handleOnline);
      window.removeEventListener('offline', handleOffline);
    };
  }, [appendLog]);

  // Attempt browser geolocation gently on mount
  const requestLocationPermission = useCallback(() => {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      setLocationAuthStatus('authorizedAlways');
      showToast('Location Access Enabled', {
        subtitle: 'Using simulated background location in browser preview',
        icon: 'location',
        style: 'success',
      });
      return;
    }

    navigator.geolocation.getCurrentPosition(
      (pos) => {
        setLiveCoordinate({
          latitude: pos.coords.latitude,
          longitude: pos.coords.longitude,
        });
        setLocationAuthStatus('authorizedAlways');
        appendLog(
          `Browser geolocation acquired: ${pos.coords.latitude.toFixed(4)}, ${pos.coords.longitude.toFixed(4)}`,
        );
      },
      () => {
        setLocationAuthStatus('authorizedAlways');
        appendLog('Geolocation unavailable in iframe — using fallback coordinate (San Francisco)');
      },
      { enableHighAccuracy: true, timeout: 4000, maximumAge: 60000 },
    );
  }, [appendLog, showToast]);

  useEffect(() => {
    if (typeof navigator !== 'undefined' && navigator.geolocation) {
      navigator.geolocation.getCurrentPosition(
        (pos) => {
          setLiveCoordinate({
            latitude: pos.coords.latitude,
            longitude: pos.coords.longitude,
          });
          setLocationAuthStatus('authorizedAlways');
        },
        () => {
          // Keep default fallback silently
        },
        { enableHighAccuracy: false, timeout: 3000, maximumAge: 120000 },
      );
    }
    return () => {
      clearActionTimers();
      geocodeAbortRef.current?.abort();
      if (toastTimerRef.current !== null) window.clearTimeout(toastTimerRef.current);
    };
  }, [clearActionTimers]);

  const isLocked = status.state === 'locked';
  const isBusy = [
    'starting_vpn',
    'connecting',
    'mounting_ddi',
    'reconnecting',
    'pairing',
    'resetting',
  ].includes(status.state);
  const isLockActive = status.state !== 'idle' && status.state !== 'pairing';
  const isReadyToLock = status.pairing_mode === 'remote_pairing';
  const needsSetupAttention = !isReadyToLock || locationAuthStatus === 'denied';

  const friendlyErrorAdvice = useMemo(() => {
    const raw = status.message.toLowerCase();
    if (
      raw.includes('timed out') ||
      raw.includes('refused') ||
      raw.includes('10.7.0.1') ||
      raw.includes('cannot connect')
    ) {
      return 'Open the WireGuard app and make sure PinLock is switched ON.';
    }
    if (raw.includes('validate') || raw.includes('pair') || raw.includes('brokenpipe')) {
      return 'Pairing check failed — open Settings and re-import PinLock.rppairing.';
    }
    if (raw.includes('download') || raw.includes('ddi')) {
      return "Couldn't download offline support — check internet and retry.";
    }
    if (raw.includes('wireguard')) {
      return 'Local WireGuard listener could not start. Check Settings.';
    }
    return 'Could not connect — ensure WireGuard is ON, then tap Retry.';
  }, [status.message]);

  const friendlyStatusTitle = useMemo(() => {
    switch (status.state) {
      case 'locked':
        return 'Location Locked';
      case 'starting_vpn':
        return 'Starting Tunnel…';
      case 'connecting':
        return 'Connecting…';
      case 'mounting_ddi':
        return 'Preparing Offline Mode…';
      case 'reconnecting':
        return 'Reconnecting…';
      case 'pairing':
        return 'Pairing iPhone…';
      case 'resetting':
        return 'Resetting GPS…';
      case 'error':
        return 'Needs Attention';
      default:
        return 'Real GPS';
    }
  }, [status.state]);

  const friendlyStatusSubtitle = useMemo(() => {
    switch (status.state) {
      case 'locked':
        if (!isOnline) return 'Pinned · Working offline';
        if (status.locked_lat !== null && status.locked_lng !== null) {
          return `Active · ${status.locked_lat.toFixed(4)}, ${status.locked_lng.toFixed(4)}`;
        }
        return 'Active · Stays locked until Reset';
      case 'starting_vpn':
        return 'Waking local WireGuard tunnel…';
      case 'connecting':
        return 'Connecting on-device loopback…';
      case 'mounting_ddi':
        return 'One-time setup for this boot (~10s)…';
      case 'reconnecting': {
        const suffix = status.reconnect_attempt > 1 ? ` (try ${status.reconnect_attempt})` : '';
        return `Restoring pin automatically${suffix}…`;
      }
      case 'pairing':
        return 'Check iOS prompt and tap Allow';
      case 'resetting':
        return 'Returning to real GPS (~2s)…';
      case 'error':
        return friendlyErrorAdvice;
      default:
        if (!status.has_pairing_file) return 'Tap Setup to add pairing file';
        if (status.pairing_mode === 'legacy_lockdown') {
          return 'Tap Setup to import .rppairing file';
        }
        return 'Tap anywhere on the map to choose';
    }
  }, [status, isOnline, friendlyErrorAdvice]);

  const markOnboardingSeen = useCallback(() => {
    setHasSeenOnboarding(true);
    try {
      localStorage.setItem(ONBOARDING_KEY, 'true');
    } catch {
      // ignore
    }
  }, []);

  const cancelPendingGeocode = useCallback(() => {
    geocodeAbortRef.current?.abort();
    geocodeAbortRef.current = null;
  }, []);

  const resolvePlaceName = useCallback(
    (coord: Coordinate, knownName?: string | null) => {
      geocodeAbortRef.current?.abort();
      if (knownName && knownName.trim().length > 0) {
        setSelectedPlaceName(knownName.trim());
        return;
      }
      setSelectedPlaceName(null);
      if (!isOnline) return;

      const controller = new AbortController();
      geocodeAbortRef.current = controller;

      window.setTimeout(async () => {
        if (controller.signal.aborted) return;
        try {
          const name = await reverseGeocode(coord, controller.signal);
          if (!controller.signal.aborted && name) {
            setSelectedPlaceName(name);
          }
        } catch {
          // ignore network / abort errors
        }
      }, 120);
    },
    [isOnline],
  );

  const isCoordinateAlreadyLocked = useCallback(
    (coord: Coordinate) => {
      if (status.state !== 'locked' || status.locked_lat === null || status.locked_lng === null) {
        return false;
      }
      return (
        Math.abs(coord.latitude - status.locked_lat) < 0.0001 &&
        Math.abs(coord.longitude - status.locked_lng) < 0.0001
      );
    },
    [status.state, status.locked_lat, status.locked_lng],
  );

  const isCoordinateSaved = useCallback(
    (coord: Coordinate) =>
      favorites.some(
        (fav) =>
          Math.abs(fav.latitude - coord.latitude) < 0.0002 &&
          Math.abs(fav.longitude - coord.longitude) < 0.0002,
      ),
    [favorites],
  );

  const importPairingFile = useCallback(
    async (file: File) => {
      try {
        const text = await file.text();
        const isLegacy =
          file.name.toLowerCase().endsWith('.mobiledevicepairing') ||
          text.includes('HostCertificate');
        const mode: PairingMode = isLegacy ? 'legacy_lockdown' : 'remote_pairing';

        setStatus((prev) => ({
          ...prev,
          has_pairing_file: true,
          pairing_mode: mode,
        }));
        appendLog(`Imported pairing file '${file.name}' (${file.size} bytes, mode=${mode})`);

        if (mode === 'remote_pairing') {
          showToast('Pairing File Imported', {
            subtitle: 'Remote Pairing ready',
            icon: 'seal',
            style: 'success',
          });
        } else {
          showToast('Legacy File Imported', {
            subtitle: 'iOS 26/27 works best with .rppairing',
            icon: 'warning',
            style: 'warning',
          });
        }
      } catch (err) {
        appendLog(`Failed to read pairing file: ${String(err)}`);
        showToast('Could Not Read File', {
          subtitle: 'Choose the PinLock.rppairing file',
          icon: 'error',
          style: 'error',
        });
      }
    },
    [appendLog, showToast],
  );

  const clearPairingFile = useCallback(() => {
    setStatus((prev) => ({
      ...prev,
      state: 'idle',
      locked_lat: null,
      locked_lng: null,
      has_pairing_file: false,
      pairing_mode: 'none',
    }));
    appendLog('Pairing file cleared');
    showToast('Pairing Cleared', {
      subtitle: 'Import .rppairing or pair on-device to lock',
      icon: 'info',
      style: 'info',
    });
  }, [appendLog, showToast]);

  const lockLocation = useCallback(
    (coord: Coordinate) => {
      const curr = statusRef.current;
      if (!curr.has_pairing_file) {
        showToast('Setup Required', {
          subtitle: 'Import PinLock.rppairing in Setup first',
          icon: 'warning',
          style: 'warning',
        });
        return;
      }

      if (isCoordinateAlreadyLocked(coord)) {
        showToast('Already Locked Here', {
          subtitle: 'GPS is already pinned to this spot',
          icon: 'lock',
          style: 'success',
        });
        return;
      }

      if (curr.use_internal_wg && !curr.wg_running) {
        setStatus((prev) => ({
          ...prev,
          state: 'error',
          message: 'Timed out connecting to 10.7.0.1: local WireGuard listener stopped',
        }));
        appendLog('Lock failed: local WireGuard loopback listener is stopped');
        showToast('Connection Needs Attention', {
          subtitle: 'Open the WireGuard app and make sure PinLock is switched ON.',
          icon: 'warning',
          style: 'error',
        });
        return;
      }

      clearActionTimers();
      const wasLocked = curr.state === 'locked';

      if (wasLocked) {
        setStatus((prev) => ({
          ...prev,
          state: 'locked',
          locked_lat: coord.latitude,
          locked_lng: coord.longitude,
          message: 'Location locked',
        }));
        appendLog(
          `Moved simulated GPS pin -> ${coord.latitude.toFixed(6)}, ${coord.longitude.toFixed(6)}`,
        );
        showToast('Pin Moved', {
          subtitle: selectedPlaceName ?? `${coord.latitude.toFixed(4)}, ${coord.longitude.toFixed(4)}`,
          icon: 'pin',
          style: 'info',
        });
        return;
      }

      appendLog(
        `Starting location lock to ${coord.latitude.toFixed(6)}, ${coord.longitude.toFixed(6)} via ${curr.device_ip}:${curr.rp_port}`,
      );
      setStatus((prev) => ({
        ...prev,
        state: 'starting_vpn',
        message: 'Waking local WireGuard tunnel',
      }));
      showToast('Locking Location…', {
        subtitle: 'Connecting through WireGuard tunnel',
        icon: 'lock',
        style: 'info',
      });

      scheduleAction(() => {
        setStatus((prev) => ({
          ...prev,
          state: 'connecting',
          message: 'Establishing TLS-PSK CDTunnel + RSD session',
        }));
        appendLog(`CDTunnel handshake established with ${curr.device_ip}:${curr.rp_port}`);
      }, 380);

      const finishDelay = curr.has_cached_ddi ? 820 : 1280;
      if (!curr.has_cached_ddi) {
        scheduleAction(() => {
          setStatus((prev) => ({
            ...prev,
            state: 'mounting_ddi',
            message: 'Verifying Developer Disk Image signature',
          }));
          appendLog('Personalized Developer Disk Image verified and mounted');
        }, 760);
      }

      scheduleAction(() => {
        setStatus((prev) => ({
          ...prev,
          state: 'locked',
          locked_lat: coord.latitude,
          locked_lng: coord.longitude,
          message: 'Location locked',
          reconnect_attempt: 0,
        }));
        appendLog(
          `SimulateLocation active at (${coord.latitude.toFixed(6)}, ${coord.longitude.toFixed(6)})`,
        );
        showToast('Location Locked', {
          subtitle: selectedPlaceName ?? `${coord.latitude.toFixed(4)}, ${coord.longitude.toFixed(4)}`,
          icon: 'lock',
          style: 'success',
        });
      }, finishDelay);
    },
    [appendLog, clearActionTimers, isCoordinateAlreadyLocked, scheduleAction, selectedPlaceName, showToast],
  );

  const performReset = useCallback(
    (force: boolean) => {
      clearActionTimers();
      setStatus((prev) => ({
        ...prev,
        state: 'resetting',
        message: 'Clearing simulated location',
      }));
      appendLog(
        force
          ? 'Force-resetting CoreLocation simulation and flushing anchor cache…'
          : 'Resetting simulated location back to real GPS…',
      );
      showToast(force ? 'Forcing Real GPS Reset…' : 'Resetting to Real GPS…', {
        subtitle: 'Returning to your real area (~2s)',
        icon: 'reset',
        style: 'info',
      });

      scheduleAction(() => {
        setStatus((prev) => ({
          ...prev,
          state: 'idle',
          locked_lat: null,
          locked_lng: null,
          message: 'Ready',
          reconnect_attempt: 0,
        }));
        appendLog('Location simulation cleared — device restored to Real GPS');
        showToast('Back to Real GPS', {
          subtitle: 'Location simulation cleared',
          icon: 'location',
          style: 'success',
        });
      }, 900);
    },
    [appendLog, clearActionTimers, scheduleAction, showToast],
  );

  const resetLocation = useCallback(() => performReset(false), [performReset]);
  const forceResetGPS = useCallback(() => performReset(true), [performReset]);

  const downloadDdi = useCallback(() => {
    if (statusRef.current.has_cached_ddi) {
      showToast('Offline Mode Ready', {
        subtitle: 'Already downloaded and cached',
        icon: 'check',
        style: 'success',
      });
      return;
    }
    if (!isOnline) {
      showToast('Internet Required', {
        subtitle: 'Connect to Wi-Fi or cellular once to download',
        icon: 'offline',
        style: 'warning',
      });
      return;
    }

    setStatus((prev) => ({
      ...prev,
      ddi_status: 'downloading',
      ddi_message: 'Downloading personalized DDI (~70 MB)…',
    }));
    appendLog('Fetching Developer Disk Image manifest & trustcache (~70 MB)…');
    showToast('Downloading Offline Support…', {
      subtitle: 'About 70 MB — stay connected',
      icon: 'download',
      style: 'info',
    });

    scheduleAction(() => {
      setStatus((prev) => ({
        ...prev,
        has_cached_ddi: true,
        ddi_status: 'ready',
        ddi_message: 'Ready for offline use (cached locally)',
      }));
      appendLog('Offline Developer Disk Image cached and verified');
      showToast('Offline Mode Ready', {
        subtitle: 'Works offline in low-signal areas',
        icon: 'check',
        style: 'success',
      });
    }, 1500);
  }, [appendLog, isOnline, scheduleAction, showToast]);

  const setTunnelConfig = useCallback(
    (deviceIP: string, useInternalWG: boolean) => {
      const cleaned = deviceIP.trim();
      if (!isValidIPv4(cleaned)) {
        showToast('Invalid IP Address', {
          subtitle: 'Check the address and try again',
          icon: 'error',
          style: 'error',
        });
        return;
      }
      setStatus((prev) => ({
        ...prev,
        device_ip: cleaned,
        use_internal_wg: useInternalWG,
      }));
      appendLog(`Tunnel config updated: mode=${useInternalWG ? 'internal_wg' : 'external_vpn'}, ip=${cleaned}`);
      showToast('Tunnel Setting Saved', {
        subtitle: useInternalWG ? 'Built-in WireGuard mode' : `External VPN (${cleaned})`,
        icon: 'check',
        style: 'success',
      });
    },
    [appendLog, showToast],
  );

  const setRpPort = useCallback(
    (port: number, silent = false) => {
      if (!Number.isInteger(port) || port < 1 || port > 65535) return;
      setStatus((prev) => ({ ...prev, rp_port: port }));
      appendLog(`Remote Pairing port set to ${port}`);
      if (!silent) {
        showToast('Port Updated', {
          subtitle: `Remote Pairing port set to ${port}`,
          icon: 'check',
          style: 'success',
        });
      }
    },
    [appendLog, showToast],
  );

  const pairOnDevice = useCallback(() => {
    setStatus((prev) => ({
      ...prev,
      state: 'pairing',
      message: 'Waiting for Remote Pairing trust confirmation',
    }));
    appendLog(`Starting on-device Remote Pairing on ${statusRef.current.device_ip}:${statusRef.current.rp_port}`);
    showToast('Pairing Started…', {
      subtitle: 'Tap Allow if iOS asks permission',
      icon: 'link',
      style: 'info',
    });

    scheduleAction(() => {
      setStatus((prev) => ({
        ...prev,
        state: 'idle',
        has_pairing_file: true,
        pairing_mode: 'remote_pairing',
        message: 'Ready',
      }));
      appendLog('On-device Remote Pairing completed — saved rp_pairing.plist');
      showToast('iPhone Paired', {
        subtitle: 'Ready to lock locations',
        icon: 'seal',
        style: 'success',
      });
    }, 1100);
  }, [appendLog, scheduleAction, showToast]);

  const toggleWgListener = useCallback(
    (start: boolean) => {
      setStatus((prev) => ({
        ...prev,
        wg_running: start,
      }));
      appendLog(
        start
          ? `Local WireGuard UDP reflector started on 127.0.0.1:${statusRef.current.wg_port}`
          : 'Local WireGuard UDP reflector stopped',
      );
      showToast(start ? 'Local Server Started' : 'Local Server Stopped', {
        subtitle: start ? `Listening on port ${statusRef.current.wg_port}` : undefined,
        icon: start ? 'play' : 'stop',
        style: 'info',
      });
    },
    [appendLog, showToast],
  );

  const rescanBonjour = useCallback(() => {
    setIsScanningBonjour(true);
    setBonjourStatusText('Scanning _remotepairing._tcp.local…');
    appendLog('Bonjour scan started for _remotepairing._tcp');
    showToast('Scanning…', {
      subtitle: 'Looking for iOS Remote Pairing port',
      icon: 'radar',
      style: 'info',
    });

    scheduleAction(() => {
      setIsScanningBonjour(false);
      setBonjourStatusText(`Discovered Remote Pairing on port ${statusRef.current.rp_port}`);
      appendLog(`Bonjour resolved iOS Remote Pairing service on port ${statusRef.current.rp_port}`);
    }, 1100);
  }, [appendLog, scheduleAction, showToast]);

  const wgConfigText = useCallback(() => {
    const keys = wgKeysRef.current;
    return [
      '[Interface]',
      `PrivateKey = ${keys.client_private_b64}`,
      'Address = 10.7.0.2/30',
      '',
      '[Peer]',
      `PublicKey = ${keys.server_public_b64}`,
      'AllowedIPs = 10.7.0.1/32',
      `Endpoint = 127.0.0.1:${statusRef.current.wg_port}`,
      'PersistentKeepalive = 25',
      '',
    ].join('\n');
  }, []);

  const copyWgConfig = useCallback(async () => {
    const conf = wgConfigText();
    try {
      await navigator.clipboard.writeText(conf);
      showToast('WireGuard Config Copied', {
        subtitle: 'Paste or create tunnel in WireGuard',
        icon: 'copy',
        style: 'success',
      });
    } catch {
      showToast('Could Not Copy Automatically', {
        subtitle: 'Download PinLock.conf instead',
        icon: 'warning',
        style: 'warning',
      });
    }
  }, [showToast, wgConfigText]);

  const downloadWgConfig = useCallback(() => {
    const conf = wgConfigText();
    const blob = new Blob([conf], { type: 'text/plain;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'PinLock.conf';
    document.body.appendChild(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
    appendLog('Exported PinLock.conf WireGuard loopback profile');
    showToast('Exported PinLock.conf', {
      subtitle: 'Import into WireGuard app and switch ON',
      icon: 'download',
      style: 'success',
    });
  }, [appendLog, showToast, wgConfigText]);

  const copyCoordinates = useCallback(
    async (coord: Coordinate) => {
      const formatted = `${coord.latitude.toFixed(6)}, ${coord.longitude.toFixed(6)}`;
      try {
        await navigator.clipboard.writeText(formatted);
        showToast('Coordinates Copied', {
          subtitle: formatted,
          icon: 'copy',
          style: 'success',
        });
      } catch {
        showToast('Coordinates', {
          subtitle: formatted,
          icon: 'info',
          style: 'info',
        });
      }
    },
    [showToast],
  );

  const copyDiagnosticLogs = useCallback(async () => {
    const text = logs.join('\n');
    try {
      await navigator.clipboard.writeText(text);
      showToast('Diagnostic Logs Copied', {
        subtitle: `${logs.length} log lines copied`,
        icon: 'copy',
        style: 'success',
      });
    } catch {
      showToast('Could Not Copy Logs', {
        subtitle: 'Select and copy directly from the log panel',
        icon: 'warning',
        style: 'warning',
      });
    }
  }, [logs, showToast]);

  const addFavorite = useCallback(
    (name: string, coordinate: Coordinate) => {
      const trimmed = name.trim();
      const fallback =
        selectedPlaceName ?? `${coordinate.latitude.toFixed(4)}, ${coordinate.longitude.toFixed(4)}`;
      const label = trimmed.length > 0 ? trimmed : fallback;
      const subtitle = `${coordinate.latitude.toFixed(5)}, ${coordinate.longitude.toFixed(5)}`;

      const item: SavedLocation = {
        id: `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
        name: label,
        subtitle,
        latitude: coordinate.latitude,
        longitude: coordinate.longitude,
      };
      setFavorites((prev) => {
        const next = [item, ...prev];
        try {
          localStorage.setItem(FAVORITES_KEY, JSON.stringify(next));
        } catch {
          // ignore
        }
        return next;
      });
      showToast('Saved to Places', {
        subtitle: label,
        icon: 'star',
        style: 'success',
      });
    },
    [selectedPlaceName, showToast],
  );

  const removeFavorite = useCallback(
    (id: string) => {
      setFavorites((prev) => {
        const next = prev.filter((item) => item.id !== id);
        try {
          localStorage.setItem(FAVORITES_KEY, JSON.stringify(next));
        } catch {
          // ignore
        }
        return next;
      });
      showToast('Removed Saved Place', {
        icon: 'trash',
        style: 'info',
      });
    },
    [showToast],
  );

  const value = useMemo<PinLockStoreValue>(
    () => ({
      status,
      logs,
      favorites,
      liveCoordinate,
      locationAuthStatus,
      isOnline,
      bonjourStatusText,
      isScanningBonjour,
      selectedPlaceName,
      setSelectedPlaceName,
      activeToast,
      hasSeenOnboarding,
      isLocked,
      isBusy,
      isLockActive,
      isReadyToLock,
      needsSetupAttention,
      friendlyStatusTitle,
      friendlyStatusSubtitle,
      friendlyErrorAdvice,
      markOnboardingSeen,
      showToast,
      dismissToast,
      cancelPendingGeocode,
      resolvePlaceName,
      isCoordinateAlreadyLocked,
      isCoordinateSaved,
      importPairingFile,
      clearPairingFile,
      lockLocation,
      resetLocation,
      forceResetGPS,
      downloadDdi,
      setTunnelConfig,
      setRpPort,
      pairOnDevice,
      toggleWgListener,
      rescanBonjour,
      requestLocationPermission,
      wgConfigText,
      copyWgConfig,
      downloadWgConfig,
      copyCoordinates,
      copyDiagnosticLogs,
      addFavorite,
      removeFavorite,
    }),
    [
      status,
      logs,
      favorites,
      liveCoordinate,
      locationAuthStatus,
      isOnline,
      bonjourStatusText,
      isScanningBonjour,
      selectedPlaceName,
      activeToast,
      hasSeenOnboarding,
      isLocked,
      isBusy,
      isLockActive,
      isReadyToLock,
      needsSetupAttention,
      friendlyStatusTitle,
      friendlyStatusSubtitle,
      friendlyErrorAdvice,
      markOnboardingSeen,
      showToast,
      dismissToast,
      cancelPendingGeocode,
      resolvePlaceName,
      isCoordinateAlreadyLocked,
      isCoordinateSaved,
      importPairingFile,
      clearPairingFile,
      lockLocation,
      resetLocation,
      forceResetGPS,
      downloadDdi,
      setTunnelConfig,
      setRpPort,
      pairOnDevice,
      toggleWgListener,
      rescanBonjour,
      requestLocationPermission,
      wgConfigText,
      copyWgConfig,
      downloadWgConfig,
      copyCoordinates,
      copyDiagnosticLogs,
      addFavorite,
      removeFavorite,
    ],
  );

  return <PinLockStoreContext.Provider value={value}>{children}</PinLockStoreContext.Provider>;
}

export function usePinLockStore(): PinLockStoreValue {
  const ctx = useContext(PinLockStoreContext);
  if (!ctx) {
    throw new Error('usePinLockStore must be used inside PinLockProvider');
  }
  return ctx;
}
