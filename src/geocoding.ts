import type { Coordinate, SearchPlaceResult } from './types';

interface NominatimItem {
  place_id: number;
  display_name: string;
  name?: string;
  lat: string;
  lon: string;
}

interface NominatimReverseResponse {
  name?: string;
  display_name?: string;
  address?: {
    amenity?: string;
    building?: string;
    road?: string;
    neighbourhood?: string;
    suburb?: string;
    city?: string;
    town?: string;
    village?: string;
    state?: string;
    country?: string;
  };
}

export async function searchPlaces(
  query: string,
  signal?: AbortSignal,
): Promise<SearchPlaceResult[]> {
  const trimmed = query.trim();
  if (!trimmed) return [];

  const url = new URL('https://nominatim.openstreetmap.org/search');
  url.searchParams.set('q', trimmed);
  url.searchParams.set('format', 'json');
  url.searchParams.set('limit', '6');
  url.searchParams.set('addressdetails', '1');

  const response = await fetch(url.toString(), {
    headers: {
      Accept: 'application/json',
    },
    signal,
  });

  if (!response.ok) {
    throw new Error(`Search failed (${response.status})`);
  }

  const items = (await response.json()) as NominatimItem[];
  return items
    .map((item) => {
      const lat = Number.parseFloat(item.lat);
      const lng = Number.parseFloat(item.lon);
      if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
      const segments = item.display_name.split(',').map((s) => s.trim());
      const primary = item.name && item.name.length > 0 ? item.name : segments[0] || 'Selected Place';
      const subtitle = segments.slice(1).join(', ');
      return {
        id: String(item.place_id),
        name: primary,
        subtitle,
        latitude: lat,
        longitude: lng,
      };
    })
    .filter((entry): entry is SearchPlaceResult => entry !== null);
}

export async function reverseGeocode(
  coord: Coordinate,
  signal?: AbortSignal,
): Promise<string | null> {
  const url = new URL('https://nominatim.openstreetmap.org/reverse');
  url.searchParams.set('lat', coord.latitude.toFixed(6));
  url.searchParams.set('lon', coord.longitude.toFixed(6));
  url.searchParams.set('format', 'json');
  url.searchParams.set('zoom', '16');

  const response = await fetch(url.toString(), {
    headers: {
      Accept: 'application/json',
    },
    signal,
  });

  if (!response.ok) return null;
  const data = (await response.json()) as NominatimReverseResponse;

  const addr = data.address;
  const primary =
    data.name ||
    addr?.amenity ||
    addr?.building ||
    addr?.road ||
    addr?.neighbourhood ||
    addr?.suburb;
  const locality = addr?.city || addr?.town || addr?.village || addr?.state;

  const parts = [primary, locality].filter((p): p is string => Boolean(p && p.trim().length > 0));
  if (parts.length > 0) {
    return Array.from(new Set(parts)).join(', ');
  }

  if (data.display_name) {
    return data.display_name
      .split(',')
      .slice(0, 2)
      .map((s) => s.trim())
      .join(', ');
  }

  return null;
}
