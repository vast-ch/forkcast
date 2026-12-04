import Component from '@glimmer/component';
import { service } from '@ember/service';
import Modifier from 'ember-modifier';
import { registerDestructor } from '@ember/destroyable';
import { buildWaiter } from '@ember/test-waiters';
import {
  AttributionControl,
  Map as GlMap,
  NavigationControl,
  Popup,
  type GeoJSONSource,
  type LngLat,
  type MapGeoJSONFeature,
  type MapMouseEvent,
  setWorkerUrl,
} from 'maplibre-gl';
// MapLibre's worker, bundled by Vite: MapLibre finds its own next to its
// code, which bundling moves.
import workerUrl from 'maplibre-gl/dist/maplibre-gl-worker.mjs?worker&url';
import type Owner from '@ember/owner';
import type AtlasService from 'forkcast/services/atlas';
import type PlannerService from 'forkcast/services/planner';
import {
  dayAtKm,
  milestones,
  type Milestones,
  type Trip,
  type TripDay,
} from 'forkcast/utils/itinerary';
import {
  temperatureRaster,
  rainDots,
  rainMarks,
  reliefRaster,
  windArrows,
  windColor,
  CALM_KMH,
  type Raster,
  isCapitalsOnly,
  isPlaceShown,
} from 'forkcast/utils/layers';
import { pointAt, type Route } from 'forkcast/utils/route';
import { DEFAULTS } from 'forkcast/utils/settings';
import { MAP_ZOOM, formatView, parseView } from 'forkcast/utils/view';
import type ClimateGrid from 'forkcast/utils/climate';
import {
  climateOn,
  STEADY,
  tempSwatch,
  tileArea,
  tileId,
  tilesIn,
} from 'forkcast/utils/climate';
import { fmtShortDate } from 'forkcast/utils/format';
import type { DetailKind } from 'forkcast/services/atlas';
import {
  MAP_DETAILS,
  OWN_COLOR,
  type CityLimit,
  type MapDetail,
  type RainMetric,
  type Ride,
  type TempMetric,
} from 'forkcast/services/planner';
import { imageId, mapImage } from 'forkcast/utils/map-images';
import {
  NIGHTS,
  OVERVIEW,
  RELIEF_TOP,
  RESTS,
  ROUTE_ACCENT,
  START,
  STOP_RING,
  STYLE,
  TEMP_TOP,
  type SourceId,
} from 'forkcast/utils/map-style';

type Feature = GeoJSON.Feature;

/** Layers that answer the pointer: a tooltip, a click. */
const HITS = [START, NIGHTS, RESTS, OVERVIEW];

/** What the map is showing, for tests to look at (a WebGL map has no
 * elements to find): the map, each source's features and each picture
 * layer's image. */
export interface ShownMap {
  map: GlMap;
  data: ReadonlyMap<SourceId, Feature[]>;
  pictures: ReadonlyMap<string, HTMLCanvasElement>;
}

setWorkerUrl(workerUrl);

/** Each element's map, as `ShownMap`. */
export const mapOf = new WeakMap<Element, ShownMap>();

/** The map at work (loading, taking in data, drawing) until it next comes
 * to rest, so tests wait for what it shows. */
const working = buildWaiter('wheel-map:working');

/** The Earth's circumference at the equator, m. */
const EARTH = 40_075_016.686;

/** Pixels between wind arrows. */
const WIND_SPACING = 44;

/** Rasters already drawn, per grid: by layer, week, metric. */
const rasters = new WeakMap<ClimateGrid, Map<string, Raster>>();
function cachedRaster(
  grid: ClimateGrid,
  key: string,
  draw: () => Raster,
): Raster {
  let byKey = rasters.get(grid);
  if (!byKey) rasters.set(grid, (byKey = new Map<string, Raster>()));
  let r = byKey.get(key);
  if (!r) byKey.set(key, (r = draw()));
  return r;
}

interface MapState {
  /** Quarter-month shown, 0–47, and its position in the year */
  week: number;
  phase: number;
  showTemp: boolean;
  showRain: boolean;
  showWind: boolean;
  tempMetric: TempMetric;
  rainMetric: RainMetric;
  rainThreshold: number;
  /** The selected routes, the first one leading; more than one to compare */
  rides: MapRide[];
  /** Your own routes (the selected ones among them too) */
  ownRoutes: Route[];
  isDrawing: boolean;
  /** Drawing the selected route further: the route shown is the drawing */
  isRedrawing: boolean;
  /** The sketch (the clicks) and the line drawn from it */
  sketch: { lat: number; lon: number }[];
  drawn: { lat: number; lon: number }[];
  highlightedDay?: number;
  /** What the map shows (see `view` in settings) */
  view: string;
  /** Dates over the night stops */
  dates: Milestones;
  /** Map details switched on in the Map section */
  details: Record<MapDetail, boolean>;
  /** Which city names show */
  cities: CityLimit;
  /** How many detail files have arrived, so the map redraws when one does */
  detailFiles: number;
  /** How many climate tiles are loaded, so the map redraws when one arrives */
  tiles: number;
  /** How many are on their way */
  loading: number;
  /** How many relief tiles are loaded */
  reliefTiles: number;
  /** Drawing with snapping on: show the cycle network to snap to */
  showCycleNet: boolean;
}

/** A selected route on the map. */
interface MapRide {
  route?: Route;
  trip?: Trip;
  color: string;
}

interface MapSignature {
  Element: HTMLDivElement;
  Args: {
    Named: {
      map: WheelMap;
      state: MapState;
      /** The map has come to rest showing `view` (zoom~lat~lon). */
      onMove: (view: string) => void;
      /** The map's size in pixels has changed. */
      onResize: (size: { width: number; height: number }) => void;
    };
  };
}

/**
 * Owns the MapLibre map. Its layers are fixed (`STYLE`); `sync` feeds each
 * source whenever what it shows changes, and keeps a picture layer per
 * climate tile in view.
 */
class MapModifier extends Modifier<MapSignature> implements ShownMap {
  declare map: GlMap;
  owner?: WheelMap;
  /** The `view` setting, as last handed down. */
  view = '';
  onMove?: (view: string) => void;
  onResize?: (size: { width: number; height: number }) => void;
  /** The style has loaded: sources can be fed. */
  isReady = false;
  data = new Map<SourceId, Feature[]>();
  pictures = new Map<string, HTMLCanvasElement>();
  last: Partial<Record<string, unknown>> = {};
  lastState?: MapState;
  /** The overview route under the pointer, drawn thicker. */
  hovered?: string | number;
  /** The waiter's token while the map is at work. */
  busy?: unknown;
  cleanups: (() => void)[] = [];

  constructor(
    owner: Owner,
    args: { named: MapSignature['Args']['Named']; positional: [] },
  ) {
    super(owner, args);
    registerDestructor(this, () => this.teardown());
  }

  teardown(): void {
    this.cleanups.forEach((f) => f());
    this.map?.remove();
  }

  modify(
    element: HTMLDivElement,
    _: [],
    { map: owner, state, onMove, onResize }: MapSignature['Args']['Named'],
  ) {
    this.owner = owner;
    this.onMove = onMove;
    this.onResize = onResize;
    if (!this.map) this.setup(element, state.view);
    // The setting changed: go there, unless the map's already there (it
    // reported this view itself).
    if (state.view !== this.view) {
      this.view = state.view;
      if (!this.isAt(state.view)) this.goTo(state.view);
    }
    this.sync(state);
  }

  setup(element: HTMLDivElement, view: string) {
    // Opens where the link says; from then on `goTo` takes it there.
    const [zoom, lat, lon] = parseView(view) ?? parseView(DEFAULTS.view)!;
    const map = new GlMap({
      container: element,
      style: STYLE,
      center: [lon, lat],
      zoom,
      minZoom: MAP_ZOOM.min,
      maxZoom: MAP_ZOOM.max,
      renderWorldCopies: false,
      attributionControl: false,
      dragRotate: false,
      pitchWithRotate: false,
      touchPitch: false,
    });
    this.map = map;
    mapOf.set(element, this);
    map.touchZoomRotate.disableRotation();
    map.keyboard.disableRotation();
    map.addControl(new NavigationControl({ showCompass: false }), 'top-left');
    // The two notices the route data's licences (ODbL) want next to the map;
    // every credit and licence in full is on the help page, one click away.
    map.addControl(
      new AttributionControl({
        compact: false,
        customAttribution:
          '© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a> · EuroVelo · <a href="/help/sources">Credits</a>',
      }),
    );
    map.setMissingStyleImageResolver((id) => {
      const picture = mapImage(id);
      if (picture)
        map.addImage(id, picture.data, { pixelRatio: picture.pixelRatio });
    });
    this.work();
    map.on('idle', () => this.rest());
    map.once('load', () => {
      this.isReady = true;
      if (this.lastState) this.sync(this.lastState);
    });

    // What a stop or another route is, in a tooltip while the pointer is on
    // it; the route under it drawn thicker, a hand where a click picks it.
    const tip = new Popup({
      closeButton: false,
      closeOnClick: false,
      className: 'wt-map-tip',
      offset: 10,
    });
    map.on('mousemove', HITS, (e) => {
      const hit = e.features?.[0];
      if (!hit || this.lastState?.isDrawing) return;
      this.hover(hit.layer.id === OVERVIEW ? hit.id : undefined);
      map.getCanvas().style.cursor = hit.layer.id === START ? '' : 'pointer';
      tip.setLngLat(e.lngLat).setText(String(hit.properties['tip'])).addTo(map);
    });
    map.on('mouseleave', HITS, () => {
      this.hover(undefined);
      map.getCanvas().style.cursor = this.lastState?.isDrawing
        ? 'crosshair'
        : '';
      tip.remove();
    });

    // The climate and the day where the pointer is, for the panel's card.
    let frame = 0;
    map.on('mousemove', (e: MapMouseEvent) => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => this.owner?.onHover(e.lngLat, map));
    });
    map.on('mouseout', () => {
      cancelAnimationFrame(frame);
      this.owner?.onLeave();
    });
    map.on('click', (e: MapMouseEvent) => this.click(e));
    map.on('dblclick', () => this.owner?.onDoubleClick());
    map.on('moveend', () => {
      // Moved off the setting's view (dragged, zoomed): say where to.
      if (!this.isAt(this.view)) this.onMove?.(this.viewNow());
      // Tiles come into view; rain and wind merge into fewer marks zoomed out.
      if (this.lastState) this.sync(this.lastState);
    });
    // The container keeps resizing while the page lays out (the day chart
    // appears under it a moment later); the map keeps its centre.
    const ro = new ResizeObserver(() => {
      map.resize();
      this.onResize?.({
        width: element.clientWidth,
        height: element.clientHeight,
      });
    });
    ro.observe(element);
    this.cleanups.push(
      () => ro.disconnect(),
      () => cancelAnimationFrame(frame),
      () => this.rest(),
    );
  }

  /** The map has work to do: busy until it comes to rest (`idle`). */
  work(): void {
    this.busy ??= working.beginAsync();
  }

  rest(): void {
    if (this.busy) working.endAsync(this.busy);
    this.busy = undefined;
  }

  /** A click: a night stop picks its day, another route is picked; anywhere
   * else it's the planner's (a drawing's next point, a day on the route, a
   * climate square to load). While drawing, every click is the drawing's. */
  click(e: MapMouseEvent): void {
    const s = this.lastState;
    const hit = s?.isDrawing ? undefined : this.hit(e.point);
    if (hit?.layer.id === OVERVIEW) {
      this.owner?.pickRoute(String(hit.properties['id']));
      return;
    }
    if (hit?.layer.id === NIGHTS || hit?.layer.id === RESTS) {
      const ride = s?.rides[Number(hit.properties['ride'])];
      const day = ride?.trip?.days[Number(hit.properties['n']) - 1];
      if (day) this.owner?.pickDay(day);
      return;
    }
    // Touch screens have no hover: work out what is under the tap first.
    this.owner?.onHover(e.lngLat, this.map);
    this.owner?.onClick(e.lngLat);
  }

  /** What answers the pointer at `point`: a stop, the start, another route. */
  hit({ x, y }: { x: number; y: number }): MapGeoJSONFeature | undefined {
    if (!this.isReady) return undefined;
    return this.map.queryRenderedFeatures([x, y], { layers: HITS })[0];
  }

  /** Draw overview route `id` (or none) thicker, as under the pointer. */
  hover(id: string | number | undefined): void {
    if (id === this.hovered) return;
    if (this.hovered !== undefined)
      this.map.setFeatureState(
        { source: 'overview', id: this.hovered },
        { hover: false },
      );
    if (id !== undefined)
      this.map.setFeatureState({ source: 'overview', id }, { hover: true });
    this.hovered = id;
  }

  /** The tile ids in view. */
  tilesInView(): string[] {
    const b = this.map.getBounds();
    return tilesIn([
      [Math.max(-90, b.getSouth()), Math.max(-180, b.getWest())],
      [Math.min(90, b.getNorth()), Math.min(180, b.getEast())],
    ]);
  }

  /** The grids to draw: the loaded tiles in view. */
  grids(): ClimateGrid[] {
    const climate = this.owner?.atlas.climate;
    if (!climate) return [];
    return this.tilesInView().flatMap((id) => {
      const g = climate.tiles.get(id);
      return g ? [g] : [];
    });
  }

  /** Whether `value` (or any item, for a list) differs from the last time. */
  changed(key: string, value: unknown): boolean {
    const last = this.last[key];
    const same = Array.isArray(value)
      ? Array.isArray(last) &&
        last.length === value.length &&
        value.every((v, i) => v === last[i])
      : last === value;
    this.last[key] = value;
    return !same;
  }

  /** Feed source `id` the features `build` makes, when any of `deps`
   * differs from the last sync. */
  feed(id: SourceId, deps: unknown[], build: () => Feature[]): void {
    if (!this.changed(id, deps)) return;
    const features = build();
    this.data.set(id, features);
    this.work();
    void this.map
      .getSource<GeoJSONSource>(id)!
      .setData({ type: 'FeatureCollection', features });
  }

  /** Show or hide layer `id`. */
  show(id: string, isShown: boolean): void {
    if (this.changed(`shown:${id}`, isShown))
      this.map.setLayoutProperty(
        id,
        'visibility',
        isShown ? 'visible' : 'none',
      );
  }

  /**
   * Keep a picture layer per raster `build` makes (keyed `kind:tile`), under
   * layer `below`, when any of `deps` differs from the last sync: new and
   * changed ones (re)added, the rest removed. The map takes the canvas
   * itself: no image to encode, and nothing to fetch.
   */
  showPictures(
    kind: string,
    below: string,
    deps: unknown[],
    build: () => [tile: string, raster: Raster][],
  ): void {
    if (!this.changed(kind, deps)) return;
    this.work();
    const map = this.map;
    const wanted = new Map(build().map(([t, r]) => [`${kind}:${t}`, r]));
    for (const [id, canvas] of this.pictures) {
      if (!id.startsWith(`${kind}:`)) continue;
      if (wanted.get(id)?.canvas === canvas) continue;
      map.removeLayer(id);
      map.removeSource(id);
      this.pictures.delete(id);
    }
    for (const [id, r] of wanted) {
      if (this.pictures.has(id)) continue;
      const [[south, west], [north, east]] = r.bounds;
      const coordinates: [
        [number, number],
        [number, number],
        [number, number],
        [number, number],
      ] = [
        [west, north],
        [east, north],
        [east, south],
        [west, south],
      ];
      map.addSource(id, {
        type: 'canvas',
        canvas: r.canvas,
        coordinates,
        animate: false,
      });
      map.addLayer(
        {
          id,
          type: 'raster',
          source: id,
          paint: { 'raster-fade-duration': 0 },
        },
        below,
      );
      this.pictures.set(id, r.canvas);
    }
  }

  /** What the map shows, as the `view` setting has it. */
  viewNow(): string {
    const c = this.map.getCenter();
    return formatView([this.map.getZoom(), c.lat, c.lng]);
  }

  /** Whether the map shows `view`: the same zoom (to its 2 decimals) and
   * centre, to the pixel. */
  isAt(view: string): boolean {
    const v = parseView(view);
    if (!v) return true;
    const map = this.map;
    const [zoom, lat, lon] = v;
    const a = map.project(map.getCenter());
    const b = map.project([lon, lat]);
    return (
      Math.abs(map.getZoom() - zoom) < 0.005 &&
      Math.hypot(a.x - b.x, a.y - b.y) < 1
    );
  }

  /** Jump to `view`. A jump, not a glide: it lands at once, exactly where
   * the setting says, so nothing is left in between to report or interrupt. */
  goTo(view: string) {
    const [zoom, lat, lon] = parseView(view)!;
    this.work();
    this.map.jumpTo({ center: [lon, lat], zoom });
  }

  /** Cells per rain dot (or emoji, or arrow), so they are at least `px`
   * apart at the current zoom. */
  block(step: number, px: number): number {
    const pxPerDeg = (512 * 2 ** this.map.getZoom()) / 360;
    return Math.max(1, Math.ceil(px / (step * pxPerDeg)));
  }

  sync(s: MapState) {
    this.lastState = s;
    if (!this.isReady) return;
    const atlas = this.owner!.atlas;
    const countries = atlas.countries;

    // The countries are also the land itself, so they always load; the
    // Borders toggle only shows or hides their outlines.
    this.feed('land', [countries], () => countries?.features ?? []);
    this.show('borders', s.details.borders);

    // The loaded tiles in view: grids differ per climate, so a switch
    // redraws everything that depends on them.
    const grids = this.grids();
    const tile = (g: ClimateGrid) => `${g.area[0][0]}_${g.area[0][1]}`;
    this.showPictures(
      'temp',
      TEMP_TOP,
      [s.week, s.tempMetric, s.showTemp, ...grids],
      () =>
        s.showTemp
          ? grids.map((g) => [
              tile(g),
              cachedRaster(g, `temp/${s.week}/${s.tempMetric}`, () =>
                temperatureRaster(g, s.phase, s.tempMetric),
              ),
            ])
          : [],
    );
    this.syncDetails(s, grids);
    this.syncSquares(s);

    const isEmoji = s.rainMetric === 'days';
    const step = grids[0]?.step ?? 0.25;
    const block = this.block(step, isEmoji ? 30 : 9);
    const rain = [
      s.week,
      s.rainMetric,
      s.rainThreshold,
      s.showRain,
      block,
      ...grids,
    ];
    this.feed('rainMarks', rain, () =>
      s.showRain && isEmoji
        ? grids
            .flatMap((g) => rainMarks(g, s.phase, s.rainThreshold, block))
            .map((m) =>
              point(m, { icon: imageId.rain(m.tier.px, m.tier.emoji) }),
            )
        : [],
    );
    this.feed('rainDots', rain, () =>
      s.showRain && !isEmoji
        ? grids
            .flatMap((g) =>
              rainDots(g, s.phase, s.rainMetric, s.rainThreshold, block),
            )
            .map((d) =>
              point(d, {
                // Its radius in pixels at zoom 0, from metres there.
                px0:
                  (d.radius * 512) /
                  (EARTH * Math.cos((d.lat * Math.PI) / 180)),
              }),
            )
        : [],
    );

    const windBlock = this.block(step, WIND_SPACING);
    this.feed('wind', [s.week, s.showWind, windBlock, ...grids], () =>
      s.showWind
        ? grids
            .flatMap((g) => windArrows(g, s.phase, windBlock))
            // Calm, or from a different side every day: no wind to point at.
            .filter((a) => a.speed * 3.6 >= CALM_KMH && a.steadiness >= STEADY)
            .map((a) =>
              point(a, {
                icon: imageId.arrow(windColor(a.speed * 3.6)),
                // Where it blows, degrees clockwise from north.
                rotate: (Math.atan2(a.u, a.v) * 180) / Math.PI,
              }),
            )
        : [],
    );

    // Every other route, dashed: the presets and your own routes. Click one
    // to pick it. The Routes toggle hides them (the selected route always
    // shows).
    const selected = s.rides.map((r) => r.route?.id).join(' ');
    this.feed(
      'overview',
      [selected, atlas.overview.length, s.ownRoutes, s.details.routes],
      () => {
        if (!s.details.routes) return [];
        const names = new Map(atlas.presets.map((r) => [r.id, r.name]));
        const others = [
          ...atlas.overview.map((r) => ({
            id: r.id,
            name: names.get(r.id) ?? r.id,
            color: r.color,
            line: r.lat.map((lat, i) => [r.lon[i]!, lat] as [number, number]),
          })),
          ...s.ownRoutes.map((r) => ({
            id: r.id,
            name: r.name,
            color: r.color,
            line: r.points.map(lonLat),
          })),
        ];
        return others
          .filter((r) => !s.rides.some((x) => x.route?.id === r.id))
          .map((r) => line(r.line, { id: r.id, color: r.color, tip: r.name }));
      },
    );

    // The selected routes, the first one on top; while one is being drawn
    // further, that's the new line (its trip follows the drawing).
    const routes = s.rides.map((r) => r.route);
    const colors = s.rides.map((r) => r.color);
    this.feed('routes', [...routes, ...colors], () =>
      s.rides.flatMap((r, i) =>
        r.route
          ? [
              line(r.route.points.map(lonLat), {
                color: r.color,
                order: s.rides.length - i,
              }),
            ]
          : [],
      ),
    );

    // Every route's start and night stops, and its selected day's stretch.
    const trips = s.rides.map((r) => r.trip);
    const hi = s.highlightedDay ?? 0;
    this.feed('stops', [...trips, hi], () =>
      s.rides.flatMap(({ trip, route }, ride) => {
        if (!trip || !route) return [];
        const stops: Feature[] = [
          point(route.points[0]!, { kind: 'start', tip: 'Start' }),
        ];
        for (const d of trip.days) {
          if (d.isRest) continue;
          // The rest days that follow are spent at this stop too (days are
          // numbered from 1, so trip.days[n] is the next one).
          let lastHere = d.n;
          while (trip.days[lastHere]?.isRest) lastHere++;
          const ring = hi >= d.n && hi <= lastHere ? ROUTE_ACCENT : STOP_RING;
          const fill = tempSwatch(d.weather.high, '#888');
          const hasRestNext = lastHere > d.n;
          stops.push(
            point(d.sleep, {
              kind: hasRestNext ? 'rest' : 'night',
              ride,
              n: d.n,
              fill,
              ring,
              icon: imageId.triangle(fill, ring),
              tip: `Night ${d.n} · ${fmtShortDate(d.date)}${hasRestNext ? ' · rest day next' : ''}`,
            }),
          );
        }
        return stops;
      }),
    );
    this.feed('stretch', [...trips, hi], () =>
      s.rides.flatMap((r) => {
        const d = r.trip?.days.find((x) => x.n === hi);
        if (!r.route || !d || d.isRest) return [];
        const seg = r.route.points.filter(
          (p) => p.km >= d.fromKm && p.km <= d.toKm,
        );
        const a = pointAt(r.route.points, d.fromKm);
        const b = pointAt(r.route.points, d.toKm);
        return [line([a, ...seg, b].map(lonLat), {})];
      }),
    );

    // Where the rider is as each month (or week) begins, over that night's
    // stop, on every route.
    this.feed('dates', [...trips, s.dates], () =>
      trips.flatMap((trip) =>
        trip
          ? milestones(trip, s.dates).map(({ day, label }) =>
              point(day.sleep, { icon: imageId.date(label), text: label }),
            )
          : [],
      ),
    );

    // A double-click zooms in, except while drawing: there it finishes the route.
    if (this.changed('drawing', s.isDrawing)) {
      if (s.isDrawing) this.map.doubleClickZoom.disable();
      else this.map.doubleClickZoom.enable();
      this.map.getCanvas().style.cursor = s.isDrawing ? 'crosshair' : '';
    }
    // While drawing: the clicks as a thin dashed sketch, the route made from
    // them (matched to the cycle routes, or straight) over it. A route drawn
    // further is the selected route already, so it isn't drawn twice.
    this.feed('sketch', [s.sketch.length, s.isDrawing], () =>
      s.isDrawing && s.sketch.length
        ? [line(s.sketch.map(lonLat), {}), ...s.sketch.map((p) => point(p, {}))]
        : [],
    );
    this.feed('drawn', [s.drawn, s.isDrawing, s.isRedrawing], () =>
      s.isDrawing && !s.isRedrawing && s.drawn.length
        ? [line(s.drawn.map(lonLat), { color: OWN_COLOR })]
        : [],
    );
  }

  /** Outline the squares with climate data that aren't loaded: a click loads one. */
  syncSquares(s: MapState): void {
    const atlas = this.owner!.atlas;
    const header = atlas.climate?.header;
    this.feed('squares', [header, s.tiles, s.loading], () => {
      if (!header) return [];
      return header.tiles
        .filter((id) => !atlas.tiles.has(id))
        .map((id) => {
          const [[south, west], [north, east]] = tileArea(id, header.tile);
          return {
            type: 'Feature',
            properties: { tile: id, isLoading: atlas.loading.has(id) },
            geometry: {
              type: 'Polygon',
              coordinates: [
                [
                  [west, south],
                  [east, south],
                  [east, north],
                  [west, north],
                  [west, south],
                ],
              ],
            },
          };
        });
    });
  }

  /**
   * Relief, water, the cycle network and names. Water and names come in
   * world files that are fetched the first time their layer is on (never
   * while it's off); the map redraws when they arrive.
   */
  syncDetails(s: MapState, grids: ClimateGrid[]): void {
    const atlas = this.owner!.atlas;
    const files = <K extends DetailKind>(kind: K) => {
      const data = atlas.detail(kind);
      if (!data) void atlas.loadDetail(kind);
      return data ? [data] : [];
    };

    this.showPictures(
      'relief',
      RELIEF_TOP,
      [...grids, s.details.relief, s.reliefTiles],
      () => {
        if (!s.details.relief) return [];
        return grids.flatMap((g): [string, Raster][] => {
          const [[south, west]] = g.area;
          const id = `${south}_${west}`;
          const relief = atlas.reliefTiles.get(id);
          if (!relief) {
            void atlas.loadRelief(id);
            return [];
          }
          // The terrain is the same in every climate: no week or metric in the key.
          return [
            [id, cachedRaster(g, 'relief', () => reliefRaster(g, relief))],
          ];
        });
      },
    );

    const water = s.details.water ? files('water') : [];
    this.feed('lakes', [s.detailFiles, s.details.water], () =>
      water.flatMap((w) => w.lakes.map((ring) => polygon(ring))),
    );
    this.feed('rivers', [s.detailFiles, s.details.water], () =>
      water.flatMap((w) => w.rivers.map((river) => line(river, {}))),
    );

    // While drawing with snapping on, the network the clicks snap to.
    this.feed('cyclenet', [s.detailFiles, s.showCycleNet], () =>
      s.showCycleNet
        ? files('cyclenet').flatMap((net) => net.lines.map((l) => line(l, {})))
        : [],
    );

    // Only the capitals when zoomed out, so a wide view stays readable.
    const zoom = this.map.getZoom();
    this.feed('places', [s.detailFiles, s.cities, isCapitalsOnly(zoom)], () => {
      if (s.cities === 'off') return [];
      return files('places').flatMap((p) =>
        p.places
          .filter(([, , , isCapital, pop, rank]) =>
            isPlaceShown(s.cities, zoom, pop, rank, isCapital === 1),
          )
          .map(([name, lon, lat, isCapital]) =>
            point(
              { lat, lon },
              {
                name,
                isCapital: isCapital === 1,
                icon: imageId.place(isCapital === 1, name),
              },
            ),
          ),
      );
    });
  }
}

/** A point of ours as GeoJSON's [lon, lat]. */
const lonLat = (p: { lat: number; lon: number }): [number, number] => [
  p.lon,
  p.lat,
];

function point(
  p: { lat: number; lon: number },
  properties: Record<string, unknown>,
): Feature {
  return {
    type: 'Feature',
    properties,
    geometry: { type: 'Point', coordinates: lonLat(p) },
  };
}

function line(
  coordinates: [number, number][],
  properties: Record<string, unknown>,
): Feature {
  return {
    type: 'Feature',
    properties,
    geometry: { type: 'LineString', coordinates },
  };
}

function polygon(ring: [number, number][]): Feature {
  return {
    type: 'Feature',
    properties: {},
    geometry: { type: 'Polygon', coordinates: [ring] },
  };
}

/** Whether `p` is in the map's view, with a tenth of it to spare around. */
function isNear(map: GlMap, p: { lat: number; lon: number }): boolean {
  const b = map.getBounds();
  const dLat = (b.getNorth() - b.getSouth()) * 0.1;
  const dLon = (b.getEast() - b.getWest()) * 0.1;
  return (
    p.lat >= b.getSouth() - dLat &&
    p.lat <= b.getNorth() + dLat &&
    p.lon >= b.getWest() - dLon &&
    p.lon <= b.getEast() + dLon
  );
}

interface WheelMapSignature {
  Element: HTMLDivElement;
}

export default class WheelMap extends Component<WheelMapSignature> {
  @service declare atlas: AtlasService;
  @service declare planner: PlannerService;

  get state(): MapState {
    const p = this.planner;
    return {
      week: p.week,
      phase: p.weekSlot.phase,
      showTemp: p.showTemp,
      showRain: p.showRain,
      showWind: p.showWind,
      tempMetric: p.tempMetric,
      rainMetric: p.rainMetric,
      rainThreshold: p.rainThreshold,
      rides: p.rides.map((r, i) => ({
        route: r.route,
        trip: p.trips[i],
        color: r.color,
      })),
      ownRoutes: p.ownRoutes,
      isDrawing: p.isDrawing,
      isRedrawing: p.isRedrawing,
      sketch: [...p.sketch],
      drawn: p.drawn,
      highlightedDay: p.highlightedDay,
      view: p.view,
      dates: p.dates,
      details: Object.fromEntries(
        MAP_DETAILS.map(({ key }) => [key, p[key]]),
      ) as Record<MapDetail, boolean>,
      cities: p.cities,
      detailFiles: this.atlas.details.size,
      tiles: this.atlas.tiles.size,
      loading: this.atlas.loading.size,
      reliefTiles: this.atlas.reliefTiles.size,
      showCycleNet: p.isDrawing && p.snapToRoutes,
    };
  }

  onHover = (lngLat: LngLat, map: GlMap) => {
    const grid = this.atlas.climate;
    if (!grid) return;
    const lat = lngLat.lat;
    const lon = lngLat.lng;
    const climate = grid.covers(lat, lon)
      ? grid.at(
          this.planner.weekSlot.phase,
          lat,
          lon,
          this.planner.rainThreshold,
        )
      : null;
    let onRoute: NonNullable<PlannerService['hover']>['onRoute'];
    if (!this.planner.isDrawing) {
      // Nearest point of a selected route within ~14 px of the pointer.
      const cursor = map.project(lngLat);
      let best = 14 * 14;
      let near: { ride: Ride; km: number } | undefined;
      for (const ride of this.planner.rides) {
        for (const p of ride.route?.points ?? []) {
          if (!isNear(map, p)) continue;
          const pt = map.project([p.lon, p.lat]);
          const d = (pt.x - cursor.x) ** 2 + (pt.y - cursor.y) ** 2;
          if (d < best) {
            best = d;
            near = { ride, km: p.km };
          }
        }
      }
      if (near) {
        const { ride, km } = near;
        const point = pointAt(ride.route!.points, km);
        const trip = this.planner.trips[ride.index];
        const day = trip ? dayAtKm(trip, km) : undefined;
        onRoute = {
          km,
          point,
          day,
          name: ride.name,
          isReversed: ride.isReversed,
          weather: day
            ? climateOn(grid, day.date, point, this.planner.rainThreshold)
            : undefined,
        };
      }
    }
    const id = tileId(lat, lon, grid.header.tile);
    const square =
      !grid.header.tiles.includes(id) || this.atlas.tiles.has(id)
        ? undefined
        : this.atlas.loading.has(id)
          ? 'loading'
          : 'unloaded';
    this.planner.hover = { lat, lon, climate, onRoute, square };
  };

  /** The map came to rest: the link keeps where. */
  moved = (view: string) => {
    this.planner.view = view;
  };

  /** The map's size changed: the planner zooms to boxes with it. */
  resized = (size: { width: number; height: number }) => {
    this.planner.mapSize = size;
  };

  onLeave = () => {
    this.planner.hover = undefined;
  };

  onClick = (lngLat: LngLat) => {
    if (this.planner.isDrawing) {
      this.planner.addDrawnPoint(lngLat.lat, lngLat.lng);
      return;
    }
    const day = this.planner.hover?.onRoute?.day;
    if (day) {
      this.planner.highlightDay(day);
      return;
    }
    const header = this.atlas.climate?.header;
    const id = header && tileId(lngLat.lat, lngLat.lng, header.tile);
    if (id && header.tiles.includes(id) && !this.atlas.tiles.has(id))
      void this.atlas.pick(id);
  };

  /** Another route clicked on the map: pick it. */
  pickRoute = (id: string) => {
    void this.planner.selectRoute(id);
  };

  /** A night stop clicked: its day. */
  pickDay = (day: TripDay) => {
    this.planner.highlightDay(day);
  };

  onDoubleClick = () => {
    if (this.planner.isDrawing && this.planner.canSave) {
      this.planner.saveEditing();
    }
  };

  get weekLabel() {
    return this.planner.weekSlot.label;
  }

  <template>
    {{! A shorter attribution on phones. }}
    <div
      class="h-full w-full bg-wt-sea font-body max-desktop:[&_.maplibregl-ctrl-attrib]:text-[9px] max-desktop:[&_.maplibregl-ctrl-attrib]:leading-[1.3] [&_.maplibregl-popup]:pointer-events-none [&_.maplibregl-popup-content]:px-2 [&_.maplibregl-popup-content]:py-1 [&_.maplibregl-popup-content]:text-xs [&_.maplibregl-popup-content]:text-wt-ink"
      aria-label="Map of the climate around {{this.weekLabel}} and routes"
      {{MapModifier
        map=this
        state=this.state
        onMove=this.moved
        onResize=this.resized
      }}
      ...attributes
    ></div>
  </template>
}
