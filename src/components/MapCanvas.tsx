import { useEffect, useRef } from 'react';
import L from 'leaflet';
import type { Coordinate, MapStyleChoice } from '../types';

interface MapCanvasProps {
  mapStyle: MapStyleChoice;
  liveCoord: Coordinate | null;
  selectedCoord: Coordinate | null;
  lockedCoord: Coordinate | null;
  selectedLabel: string;
  isBusy: boolean;
  cameraTarget: { coord: Coordinate; zoom?: number; seq: number } | null;
  onMapTap: (coord: Coordinate) => void;
}

function escapeHtml(raw: string): string {
  return raw
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

function createPinIcon(variant: 'locked' | 'selected', label: string, isBusy: boolean): L.DivIcon {
  const safeLabel = escapeHtml(label);
  const bg =
    variant === 'locked'
      ? 'linear-gradient(180deg, #34c759 0%, #248a3d 100%)'
      : isBusy
        ? 'linear-gradient(180deg, #ff9f0a 0%, #d97706 100%)'
        : 'linear-gradient(180deg, #0a84ff 0%, #0066cc 100%)';
  const shadow =
    variant === 'locked'
      ? '0 3px 10px rgba(34, 197, 94, 0.45)'
      : isBusy
        ? '0 3px 10px rgba(245, 158, 11, 0.45)'
        : '0 3px 10px rgba(10, 132, 255, 0.45)';

  const svgIcon =
    variant === 'locked'
      ? `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="11" width="18" height="11" rx="2" ry="2"/><path d="M7 11V7a5 5 0 0 1 10 0v4"/></svg>`
      : `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="white" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="M20 10c0 6-8 12-8 12s-8-6-8-12a8 8 0 0 1 16 0Z"/><circle cx="12" cy="10" r="3"/></svg>`;

  const pulseRing =
    variant === 'locked'
      ? `<span class="pinlock-pulse-ring" style="position:absolute;width:44px;height:44px;border-radius:9999px;border:3px solid rgba(52,199,89,0.55);pointer-events:none;"></span>`
      : '';

  return L.divIcon({
    className: 'pinlock-div-icon',
    iconSize: [140, 74],
    iconAnchor: [70, 56],
    html: `
      <div style="display:flex;flex-direction:column;align-items:center;gap:4px;pointer-events:none;width:140px;">
        <div class="pinlock-glass-capsule" style="max-width:136px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;padding:3px 9px;border-radius:9999px;font-size:11px;font-weight:700;color:#0f172a;line-height:1.25;">
          ${safeLabel}
        </div>
        <div class="pinlock-pin-pop" style="position:relative;display:flex;align-items:center;justify-content:center;width:44px;height:44px;">
          ${pulseRing}
          <div style="width:36px;height:36px;border-radius:9999px;background:${bg};border:2.5px solid #ffffff;box-shadow:${shadow};display:flex;align-items:center;justify-content:center;">
            ${svgIcon}
          </div>
        </div>
      </div>
    `,
  });
}

function createUserLocationIcon(): L.DivIcon {
  return L.divIcon({
    className: 'pinlock-div-icon',
    iconSize: [24, 24],
    iconAnchor: [12, 12],
    html: `
      <div style="position:relative;width:24px;height:24px;display:flex;align-items:center;justify-content:center;pointer-events:none;">
        <div style="position:absolute;width:24px;height:24px;border-radius:9999px;background:rgba(10,132,255,0.22);"></div>
        <div style="width:13px;height:13px;border-radius:9999px;background:#0a84ff;border:2.5px solid #ffffff;box-shadow:0 1px 5px rgba(0,0,0,0.28);"></div>
      </div>
    `,
  });
}

export function MapCanvas({
  mapStyle,
  liveCoord,
  selectedCoord,
  lockedCoord,
  selectedLabel,
  isBusy,
  cameraTarget,
  onMapTap,
}: MapCanvasProps) {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const mapRef = useRef<L.Map | null>(null);
  const tileLayersRef = useRef<L.TileLayer[]>([]);
  const userMarkerRef = useRef<L.Marker | null>(null);
  const lockedMarkerRef = useRef<L.Marker | null>(null);
  const selectedMarkerRef = useRef<L.Marker | null>(null);
  const onMapTapRef = useRef(onMapTap);
  onMapTapRef.current = onMapTap;

  // Initialize Leaflet map once
  useEffect(() => {
    if (!containerRef.current || mapRef.current) return;

    const initialCenter: [number, number] = liveCoord
      ? [liveCoord.latitude, liveCoord.longitude]
      : [37.7749, -122.4194];

    const map = L.map(containerRef.current, {
      center: initialCenter,
      zoom: 13,
      zoomControl: false,
      attributionControl: true,
    });

    mapRef.current = map;

    let tapTimer: number | null = null;
    let isMoving = false;

    map.on('movestart zoomstart', () => {
      isMoving = true;
      if (tapTimer !== null) {
        window.clearTimeout(tapTimer);
        tapTimer = null;
      }
    });

    map.on('moveend zoomend', () => {
      window.setTimeout(() => {
        isMoving = false;
      }, 100);
    });

    map.on('dblclick', () => {
      if (tapTimer !== null) {
        window.clearTimeout(tapTimer);
        tapTimer = null;
      }
    });

    map.on('click', (e: L.LeafletMouseEvent) => {
      if (isMoving) return;
      if (tapTimer !== null) {
        window.clearTimeout(tapTimer);
      }
      const { lat, lng } = e.latlng;
      tapTimer = window.setTimeout(() => {
        if (!isMoving) {
          onMapTapRef.current({ latitude: lat, longitude: lng });
        }
        tapTimer = null;
      }, 180);
    });

    return () => {
      if (tapTimer !== null) window.clearTimeout(tapTimer);
      map.remove();
      mapRef.current = null;
    };
  }, []);

  // Update tile layers when mapStyle changes
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    for (const layer of tileLayersRef.current) {
      map.removeLayer(layer);
    }
    tileLayersRef.current = [];

    if (mapStyle === 'standard') {
      const osm = L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
        maxZoom: 19,
        attribution: '&copy; OpenStreetMap contributors',
      });
      osm.addTo(map);
      tileLayersRef.current.push(osm);
    } else if (mapStyle === 'imagery') {
      const esri = L.tileLayer(
        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
        {
          maxZoom: 19,
          attribution: 'Tiles &copy; Esri',
        },
      );
      esri.addTo(map);
      tileLayersRef.current.push(esri);
    } else {
      const esri = L.tileLayer(
        'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
        {
          maxZoom: 19,
          attribution: 'Tiles &copy; Esri',
        },
      );
      const labels = L.tileLayer(
        'https://server.arcgisonline.com/ArcGIS/rest/services/Reference/World_Boundaries_and_Places/MapServer/tile/{z}/{y}/{x}',
        {
          maxZoom: 19,
          opacity: 0.9,
        },
      );
      esri.addTo(map);
      labels.addTo(map);
      tileLayersRef.current.push(esri, labels);
    }
  }, [mapStyle]);

  // Update live user location dot
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    if (!liveCoord) {
      if (userMarkerRef.current) {
        map.removeLayer(userMarkerRef.current);
        userMarkerRef.current = null;
      }
      return;
    }

    const pos: [number, number] = [liveCoord.latitude, liveCoord.longitude];
    if (!userMarkerRef.current) {
      userMarkerRef.current = L.marker(pos, {
        icon: createUserLocationIcon(),
        interactive: false,
        zIndexOffset: 100,
      }).addTo(map);
    } else {
      userMarkerRef.current.setLatLng(pos);
    }
  }, [liveCoord]);

  // Update locked pin marker
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    if (!lockedCoord) {
      if (lockedMarkerRef.current) {
        map.removeLayer(lockedMarkerRef.current);
        lockedMarkerRef.current = null;
      }
      return;
    }

    const pos: [number, number] = [lockedCoord.latitude, lockedCoord.longitude];
    const icon = createPinIcon('locked', 'Locked', false);
    if (!lockedMarkerRef.current) {
      lockedMarkerRef.current = L.marker(pos, {
        icon,
        interactive: false,
        zIndexOffset: 300,
      }).addTo(map);
    } else {
      lockedMarkerRef.current.setLatLng(pos);
      lockedMarkerRef.current.setIcon(icon);
    }
  }, [lockedCoord]);

  // Update selected pin marker
  useEffect(() => {
    const map = mapRef.current;
    if (!map) return;

    const showSeparate =
      selectedCoord !== null &&
      !(
        lockedCoord !== null &&
        Math.abs(selectedCoord.latitude - lockedCoord.latitude) < 0.0001 &&
        Math.abs(selectedCoord.longitude - lockedCoord.longitude) < 0.0001
      );

    if (!showSeparate || !selectedCoord) {
      if (selectedMarkerRef.current) {
        map.removeLayer(selectedMarkerRef.current);
        selectedMarkerRef.current = null;
      }
      return;
    }

    const pos: [number, number] = [selectedCoord.latitude, selectedCoord.longitude];
    const icon = createPinIcon('selected', selectedLabel, isBusy);
    if (!selectedMarkerRef.current) {
      selectedMarkerRef.current = L.marker(pos, {
        icon,
        interactive: false,
        zIndexOffset: 250,
      }).addTo(map);
    } else {
      selectedMarkerRef.current.setLatLng(pos);
      selectedMarkerRef.current.setIcon(icon);
    }
  }, [selectedCoord, lockedCoord, selectedLabel, isBusy]);

  // Smooth camera animation when requested
  useEffect(() => {
    const map = mapRef.current;
    if (!map || !cameraTarget) return;
    map.flyTo(
      [cameraTarget.coord.latitude, cameraTarget.coord.longitude],
      cameraTarget.zoom ?? Math.max(map.getZoom(), 14),
      { duration: 0.45 },
    );
  }, [cameraTarget]);

  return <div ref={containerRef} className="absolute inset-0 h-full w-full" aria-label="Interactive Location Map" />;
}
