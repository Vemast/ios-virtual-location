export type MapStyleChoice = 'standard' | 'hybrid' | 'imagery';

export const MAP_STYLE_ORDER: MapStyleChoice[] = ['standard', 'hybrid', 'imagery'];

export function nextMapStyle(current: MapStyleChoice): MapStyleChoice {
  const idx = MAP_STYLE_ORDER.indexOf(current);
  return MAP_STYLE_ORDER[(idx + 1) % MAP_STYLE_ORDER.length];
}

export function mapStyleTitle(style: MapStyleChoice): string {
  switch (style) {
    case 'standard':
      return 'Standard Map';
    case 'hybrid':
      return 'Hybrid Map';
    case 'imagery':
      return 'Satellite Map';
  }
}

export type EngineState =
  | 'idle'
  | 'starting_vpn'
  | 'connecting'
  | 'mounting_ddi'
  | 'reconnecting'
  | 'pairing'
  | 'resetting'
  | 'locked'
  | 'error';

export type PairingMode = 'none' | 'remote_pairing' | 'legacy_lockdown';
export type DdiStatus = 'not_downloaded' | 'downloading' | 'ready' | 'error';
export type LocationAuthStatus = 'notDetermined' | 'authorizedWhenInUse' | 'authorizedAlways' | 'denied';

export interface EngineStatusPayload {
  state: EngineState;
  message: string;
  locked_lat: number | null;
  locked_lng: number | null;
  wg_running: boolean;
  wg_port: number;
  has_pairing_file: boolean;
  pairing_mode: PairingMode;
  has_cached_ddi: boolean;
  device_ip: string;
  use_internal_wg: boolean;
  rp_port: number;
  ddi_status: DdiStatus;
  ddi_message: string;
  reconnect_attempt: number;
}

export interface Coordinate {
  latitude: number;
  longitude: number;
}

export interface SavedLocation {
  id: string;
  name: string;
  subtitle?: string;
  latitude: number;
  longitude: number;
}

export type ToastStyle = 'success' | 'info' | 'warning' | 'error';

export interface ToastMessage {
  id: string;
  icon: string;
  title: string;
  subtitle?: string;
  style: ToastStyle;
}

export type ActiveSheet = 'settings' | 'favorites' | 'coordinates' | 'onboarding' | null;

export interface SearchPlaceResult {
  id: string;
  name: string;
  subtitle: string;
  latitude: number;
  longitude: number;
}

export interface WgKeyBundle {
  server_private_b64: string;
  server_public_b64: string;
  client_private_b64: string;
  client_public_b64: string;
}
