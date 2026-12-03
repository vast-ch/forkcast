import type { Box } from 'forkcast/utils/route';

/**
 * The map's view as the `view` setting holds it: zoom~lat~lon, as
 * OpenStreetMap's links have it. The setting is the one thing that says
 * where the map is: the map goes where it says, and says where the rider
 * moves it to.
 */
export type View = [zoom: number, lat: number, lon: number];

/** How far the map zooms out and in. */
export const MAP_ZOOM = { min: 3, max: 11 } as const;

/** `view` as [zoom, lat, lon], or undefined if it isn't one. */
export function parseView(view: string): View | undefined {
  const parts = view.split('~').map(Number);
  if (parts.length !== 3 || parts.some((x) => !Number.isFinite(x)))
    return undefined;
  const [zoom, lat, lon] = parts as View;
  const fits =
    zoom >= MAP_ZOOM.min &&
    zoom <= MAP_ZOOM.max &&
    Math.abs(lat) <= 90 &&
    Math.abs(lon) <= 180;
  return fits ? [zoom, lat, lon] : undefined;
}

/** A view as the setting holds it, to 4 decimals (about 10 m), no trailing
 * zeros: one place, one string. */
export function formatView([zoom, lat, lon]: View): string {
  return `${zoom}~${+lat.toFixed(4)}~${+lon.toFixed(4)}`;
}

/** Room left around a box shown on the map, in pixels. */
const MARGIN = 30;
/** Zoom levels go in halves, as the map's do. */
const STEP = 0.5;

/** Web Mercator: a latitude's distance down a world one unit tall. */
const mercY = (lat: number) =>
  (1 - Math.asinh(Math.tan((lat * Math.PI) / 180)) / Math.PI) / 2;
const latOf = (y: number) =>
  (Math.atan(Math.sinh(Math.PI * (1 - 2 * y))) * 180) / Math.PI;

/**
 * The view showing all of `box` on a map `size` pixels big: centred on it,
 * at the closest zoom it fits (no closer than `maxZoom`).
 */
export function viewShowing(
  [s, w, n, e]: Box,
  size: { width: number; height: number },
  maxZoom: number = MAP_ZOOM.max,
): string {
  const [top, bottom] = [mercY(n), mercY(s)];
  // A world 256 pixels wide at zoom 0, twice as wide at each zoom.
  const fit = (px: number, part: number) =>
    part > 0 ? Math.log2((px - 2 * MARGIN) / (256 * part)) : Infinity;
  const zoom = Math.min(
    fit(size.width, (e - w) / 360),
    fit(size.height, bottom - top),
    maxZoom,
  );
  const stepped = Math.floor(zoom / STEP) * STEP;
  return formatView([
    Math.max(MAP_ZOOM.min, stepped),
    latOf((top + bottom) / 2),
    (w + e) / 2,
  ]);
}
