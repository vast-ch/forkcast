import type {
  ExpressionSpecification,
  LayerSpecification,
  SourceSpecification,
  StyleSpecification,
  SymbolLayerSpecification,
} from 'maplibre-gl';
import { PLACE_DOT_X } from 'forkcast/utils/map-images';

/**
 * The map's style: every source and layer, bottom to top. The layers never
 * change; the map only feeds their sources (`setData`) and adds a picture
 * layer per climate tile in view (`TEMP_TOP`, `RELIEF_TOP`).
 */

/** The selected day, as everywhere in the app: its night stop's ring and its
 * stretch of route, a vivid purple that stands out on every temperature
 * colour. The other stops are ringed in plain ink. */
export const ROUTE_ACCENT = '#a020f0';
export const STOP_RING = '#17212b';

const SEA = '#cfdbe3';
const LAND = '#e7e9e4';
const BORDER = '#2d3a46';
const ACCENT = '#0d6b78';
const INK = '#17212b';

/** The GeoJSON sources, each fed whole by the map. */
export const SOURCES = [
  'land',
  'rainDots',
  'rainMarks',
  'wind',
  'lakes',
  'rivers',
  'cyclenet',
  'squares',
  'overview',
  'routes',
  'stretch',
  'sketch',
  'drawn',
  'stops',
  'places',
  'dates',
] as const;
export type SourceId = (typeof SOURCES)[number];

/** Empty layers that only mark a place in the stack: the climate tiles'
 * pictures go under the first, their relief under the second. */
export const TEMP_TOP = 'temp-top';
export const RELIEF_TOP = 'relief-top';

/** Layers that answer the pointer (a tooltip, a click). */
export const OVERVIEW = 'overview';
export const NIGHTS = 'stops-nights';
export const RESTS = 'stops-rests';
export const START = 'stops-start';

/** A circle's radius in pixels that keeps `px0` (its size at zoom 0) in
 * proportion to the land at every zoom: double for each zoom in. */
const GROWS_WITH_ZOOM: ExpressionSpecification = [
  'interpolate',
  ['exponential', 2],
  ['zoom'],
  0,
  ['get', 'px0'],
  24,
  ['*', ['get', 'px0'], 2 ** 24],
];

/** A picture's id from its feature, drawn as it is, overlapping freely. */
const PICTURE: SymbolLayerSpecification['layout'] = {
  'icon-image': ['get', 'icon'],
  'icon-allow-overlap': true,
  'icon-ignore-placement': true,
};

const empty = (promoteId?: string): SourceSpecification => ({
  type: 'geojson',
  data: { type: 'FeatureCollection', features: [] },
  ...(promoteId ? { promoteId } : {}),
});

const layers: LayerSpecification[] = [
  { id: 'sea', type: 'background', paint: { 'background-color': SEA } },
  // The countries are also the land itself.
  {
    id: 'land',
    type: 'fill',
    source: 'land',
    paint: { 'fill-color': LAND },
  },
  { id: TEMP_TOP, type: 'background', layout: { visibility: 'none' } },
  { id: RELIEF_TOP, type: 'background', layout: { visibility: 'none' } },
  {
    id: 'rain-dots',
    type: 'circle',
    source: 'rainDots',
    paint: {
      'circle-radius': GROWS_WITH_ZOOM,
      'circle-color': '#112f6e',
      'circle-opacity': 0.6,
      'circle-stroke-color': '#fff',
      'circle-stroke-opacity': 0.5,
      'circle-stroke-width': 0.8,
    },
  },
  { id: 'rain-marks', type: 'symbol', source: 'rainMarks', layout: PICTURE },
  {
    id: 'wind',
    type: 'symbol',
    source: 'wind',
    layout: { ...PICTURE, 'icon-rotate': ['get', 'rotate'] },
  },
  {
    id: 'lakes',
    type: 'fill',
    source: 'lakes',
    paint: { 'fill-color': SEA },
  },
  {
    id: 'rivers',
    type: 'line',
    source: 'rivers',
    paint: { 'line-color': '#5f8db3', 'line-opacity': 0.85, 'line-width': 1.2 },
  },
  // While drawing with snapping on, the network the clicks snap to: black
  // outline, white inside, like a road on a map; every outline first, then
  // every fill, so junctions stay white.
  {
    id: 'cyclenet-casing',
    type: 'line',
    source: 'cyclenet',
    layout: { 'line-cap': 'round', 'line-join': 'round' },
    paint: { 'line-color': INK, 'line-width': 4 },
  },
  {
    id: 'cyclenet',
    type: 'line',
    source: 'cyclenet',
    layout: { 'line-cap': 'round', 'line-join': 'round' },
    paint: { 'line-color': '#fff', 'line-width': 2 },
  },
  {
    id: 'borders',
    type: 'line',
    source: 'land',
    paint: { 'line-color': BORDER, 'line-opacity': 0.55, 'line-width': 0.8 },
  },
  // The climate's squares not loaded yet, dashed until a click starts
  // loading one.
  {
    id: 'squares-fill',
    type: 'fill',
    source: 'squares',
    paint: {
      'fill-color': ACCENT,
      'fill-opacity': ['case', ['get', 'isLoading'], 0.12, 0.04],
    },
  },
  {
    id: 'squares',
    type: 'line',
    source: 'squares',
    filter: ['!', ['get', 'isLoading']],
    paint: {
      'line-color': ACCENT,
      'line-opacity': 0.45,
      'line-dasharray': [4, 4],
    },
  },
  {
    id: 'squares-loading',
    type: 'line',
    source: 'squares',
    filter: ['get', 'isLoading'],
    paint: { 'line-color': ACCENT, 'line-opacity': 0.45 },
  },
  // Every other route, dashed; thicker under the pointer.
  {
    id: OVERVIEW,
    type: 'line',
    source: 'overview',
    paint: {
      'line-color': ['get', 'color'],
      'line-width': [
        'case',
        ['boolean', ['feature-state', 'hover'], false],
        4,
        2.5,
      ],
      'line-opacity': [
        'case',
        ['boolean', ['feature-state', 'hover'], false],
        1,
        0.75,
      ],
      'line-dasharray': [2.4, 2],
    },
  },
  // The selected routes, the first one on top.
  {
    id: 'routes-casing',
    type: 'line',
    source: 'routes',
    layout: { 'line-sort-key': ['get', 'order'] },
    paint: { 'line-color': '#fff', 'line-width': 7, 'line-opacity': 0.9 },
  },
  {
    id: 'routes',
    type: 'line',
    source: 'routes',
    layout: { 'line-sort-key': ['get', 'order'] },
    paint: { 'line-color': ['get', 'color'], 'line-width': 4 },
  },
  {
    id: 'stretch',
    type: 'line',
    source: 'stretch',
    paint: { 'line-color': ROUTE_ACCENT, 'line-width': 4 },
  },
  // While drawing: the clicks as a thin dashed sketch, the route made from
  // them over it.
  {
    id: 'sketch',
    type: 'line',
    source: 'sketch',
    filter: ['==', ['geometry-type'], 'LineString'],
    paint: {
      'line-color': '#5d6b78',
      'line-width': 1.5,
      'line-dasharray': [2, 3.3],
    },
  },
  {
    id: 'sketch-points',
    type: 'circle',
    source: 'sketch',
    filter: ['==', ['geometry-type'], 'Point'],
    paint: {
      'circle-radius': 3,
      'circle-color': '#5d6b78',
      'circle-stroke-color': '#fff',
      'circle-stroke-width': 1,
    },
  },
  {
    id: 'drawn',
    type: 'line',
    source: 'drawn',
    layout: { 'line-cap': 'round', 'line-join': 'round' },
    paint: {
      'line-color': ['get', 'color'],
      'line-width': 4,
      'line-opacity': 0.9,
    },
  },
  // The start and the night stops: a circle for a night, a triangle where a
  // rest day follows (two nights there), each with a white glow.
  {
    id: 'stops-glow',
    type: 'circle',
    source: 'stops',
    filter: ['==', ['get', 'kind'], 'night'],
    paint: {
      'circle-radius': 7.5,
      'circle-color': '#fff',
      'circle-opacity': 0.9,
      'circle-blur': 0.6,
    },
  },
  {
    id: NIGHTS,
    type: 'circle',
    source: 'stops',
    filter: ['==', ['get', 'kind'], 'night'],
    paint: {
      'circle-radius': 4.5,
      'circle-color': ['get', 'fill'],
      'circle-stroke-color': ['get', 'ring'],
      'circle-stroke-width': 2,
    },
  },
  {
    id: RESTS,
    type: 'symbol',
    source: 'stops',
    filter: ['==', ['get', 'kind'], 'rest'],
    layout: { ...PICTURE, 'icon-offset': [0, -1] },
  },
  {
    id: START,
    type: 'circle',
    source: 'stops',
    filter: ['==', ['get', 'kind'], 'start'],
    paint: {
      'circle-radius': 4.5,
      'circle-color': '#111',
      'circle-stroke-color': '#fff',
      'circle-stroke-width': 2,
    },
  },
  // City names, above the routes so they stay readable: the picture's dot
  // on the town.
  {
    id: 'places',
    type: 'symbol',
    source: 'places',
    layout: {
      ...PICTURE,
      'icon-anchor': 'left',
      'icon-offset': [-PLACE_DOT_X, 0],
    },
  },
  // Where the rider is as each month (or week) begins, just above that
  // night's stop.
  {
    id: 'dates',
    type: 'symbol',
    source: 'dates',
    layout: { ...PICTURE, 'icon-anchor': 'bottom', 'icon-offset': [0, -8] },
  },
];

export const STYLE: StyleSpecification = {
  version: 8,
  sources: {
    ...Object.fromEntries(SOURCES.map((id) => [id, empty()])),
    overview: empty('id'),
  },
  layers,
};
