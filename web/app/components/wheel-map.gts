import Component from '@glimmer/component';
import { service } from '@ember/service';
import Modifier from 'ember-modifier';
import { registerDestructor } from '@ember/destroyable';
import L from 'leaflet';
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
  type RainMark,
  type Raster,
  type WindArrow,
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

/** The selected day, as everywhere in the app: its night stop's ring and its
 * stretch of route, a vivid purple that stands out on every temperature
 * colour, drawn just like the other stops and the route otherwise. The other
 * stops are ringed in plain ink; every stop has a white halo that keeps it
 * apart from the colours below. */
const ROUTE_ACCENT = '#a020f0';
const STOP_RING = '#17212b';
const STOP_HALO = 'drop-shadow-[0_0_2px_rgb(255_255_255/0.9)]';
/** Every stop's circle, the start's too: one size, whatever the day. */
const STOP_RADIUS = 4.5;
/** A picked route's line, and the selected day's stretch over it. */
const ROUTE_WEIGHT = 4;

/** A map label's text: a white halo keeps it readable over any colour. */
const LABEL_TEXT =
  '[&>span]:pointer-events-none [&>span]:absolute [&>span]:whitespace-nowrap';
/** A town: its name beside a dot, on a zero-size marker at its point. */
const PLACE = `wt-place ${LABEL_TEXT} [&>span]:top-[-0.6em] [&>span]:left-[5px] [&>span]:text-[10px] [&>span]:text-wt-ink [&>span]:[text-shadow:0_0_2px_#fff,0_0_2px_#fff,0_0_3px_#fff] before:absolute before:-top-0.5 before:-left-0.5 before:size-1 before:rounded-full before:bg-wt-ink before:shadow-[0_0_0_1px_#fff] before:content-['']`;
/** A date over a night stop: a small tag just above the pin. */
const STOP_DATE = `wt-stop-date ${LABEL_TEXT} [&>span]:bottom-2 [&>span]:left-0 [&>span]:-translate-x-1/2 [&>span]:rounded [&>span]:bg-wt-ink/85 [&>span]:px-1 [&>span]:text-[10px] [&>span]:leading-normal [&>span]:font-semibold [&>span]:text-white`;

/** Each element's Leaflet map, for tests to move it as a rider would. */
export const mapOf = new WeakMap<Element, L.Map>();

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

/** Tooltips that follow the pointer along a shape. */
const STICKY_TIP: L.TooltipOptions = { sticky: true, direction: 'top' };

/** Map panes, bottom to top, and whether they take pointer events. The
 * selected route and the stops are in Leaflet's own overlay pane (400). */
const PANES: [name: string, zIndex: number, isInteractive: boolean][] = [
  ['land', 200, false],
  ['climate', 300, false],
  // Relief shading, multiplied onto the colours (see the map's classes).
  ['relief', 320, false],
  ['rain', 350, false],
  ['wind', 355, false],
  ['water', 360, false],
  ['borders', 380, false],
  // The climate's squares not loaded yet: a click on one loads it.
  ['squares', 385, false],
  // Other routes: above the climate layers, below the selected route.
  ['overview', 390, true],
  // The start and the night stops, above every line (the route and the
  // selected day's stretch pass under them), below the names.
  ['stops', 420, true],
  // City names, above the routes so they stay readable.
  ['labels', 450, false],
];

type GroupLayer =
  | 'overview'
  | 'squares'
  | 'temp'
  | 'relief'
  | 'rain'
  | 'wind'
  | 'water'
  | 'borders'
  | 'labels'
  | 'cyclenet'
  | 'drawn'
  | 'routes'
  | 'stops'
  | 'dates';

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

interface LeafletSignature {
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

/** Owns the Leaflet instance; `modify` re-syncs layers whenever the state changes. */
class LeafletModifier extends Modifier<LeafletSignature> {
  map?: L.Map;
  owner?: WheelMap;
  /** The `view` setting, as last handed down. */
  view = '';
  onMove?: (view: string) => void;
  onResize?: (size: { width: number; height: number }) => void;
  layers: {
    borders?: L.LayerGroup;
    land?: L.GeoJSON;
    relief?: L.LayerGroup;
    water?: L.LayerGroup;
    labels?: L.LayerGroup;
    cyclenet?: L.LayerGroup;
    overview?: L.LayerGroup;
    squares?: L.LayerGroup;
    temp?: L.LayerGroup;
    rain?: L.LayerGroup;
    wind?: L.LayerGroup;
    routes?: L.LayerGroup;
    stops?: L.LayerGroup;
    dates?: L.LayerGroup;
    drawn?: L.LayerGroup;
    cursor?: L.CircleMarker;
  } = {};
  last: Partial<Record<string, unknown>> = {};
  rainRenderer?: L.Canvas;
  netRenderer?: L.Canvas;
  lastState?: MapState;
  cleanups: (() => void)[] = [];

  constructor(
    owner: Owner,
    args: { named: LeafletSignature['Args']['Named']; positional: [] },
  ) {
    super(owner, args);
    registerDestructor(this, () => this.teardown());
  }

  /** Stop everything still pending (a resize, a hover, an animation), then
   * remove the map: Leaflet throws if a timer fires on a removed map. */
  teardown(): void {
    this.cleanups.forEach((f) => f());
    const map = this.map;
    if (!map) return;
    map.stop();
    // A zoom animation ends on a 250 ms timer that remove() doesn't cancel
    // (Leaflet 1.9); with this flag off the timer does nothing.
    (map as unknown as { _animatingZoom: boolean })._animatingZoom = false;
    map.remove();
    this.map = undefined;
  }

  modify(
    element: HTMLDivElement,
    _: [],
    { map: owner, state, onMove, onResize }: LeafletSignature['Args']['Named'],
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
    // Opens where the link says; from then on `show` takes it there.
    const [zoom, lat, lon] = parseView(view) ?? parseView(DEFAULTS.view)!;
    const map = L.map(element, {
      center: [lat, lon],
      zoom,
      minZoom: MAP_ZOOM.min,
      maxZoom: MAP_ZOOM.max,
      zoomSnap: 0.5,
      worldCopyJump: false,
      attributionControl: true,
    });
    map.attributionControl.setPrefix(false);
    // The two notices the route data's licences (ODbL) want next to the map;
    // every credit and licence in full is on the help page, one click away.
    map.attributionControl.addAttribution(
      '© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a> · EuroVelo · <a href="/help/sources">Credits</a>',
    );
    for (const [name, zIndex, isInteractive] of PANES) {
      const pane = map.createPane(name);
      pane.style.zIndex = String(zIndex);
      if (!isInteractive) pane.style.pointerEvents = 'none';
    }

    let frame = 0;
    map.on('mousemove', (e: L.LeafletMouseEvent) => {
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(() => this.owner?.onHover(e.latlng, map));
    });
    map.on('mouseout', () => this.owner?.onLeave());
    map.on('click', (e: L.LeafletMouseEvent) => {
      // Touch screens have no hover: work out what is under the tap first.
      this.owner?.onHover(e.latlng, map);
      this.owner?.onClick(e.latlng);
    });
    // Rain dots merge into bigger ones when zoomed out; re-check on every zoom.
    map.on('zoomend', () => {
      if (this.lastState) this.sync(this.lastState);
    });
    map.on('dblclick', () => this.owner?.onDoubleClick());
    map.on('moveend', () => {
      // Moved off the setting's view (dragged, zoomed): say where to.
      if (!this.isAt(this.view)) this.onMove?.(this.viewNow());
      if (this.lastState) this.sync(this.lastState);
    });
    this.map = map;
    mapOf.set(element, map);
    // The container keeps resizing while the page lays out (the day chart
    // appears under it a moment later); the map keeps its centre.
    const ro = new ResizeObserver(() => {
      map.invalidateSize();
      const { x: width, y: height } = map.getSize();
      this.onResize?.({ width, height });
    });
    ro.observe(element);
    this.cleanups.push(
      () => ro.disconnect(),
      () => cancelAnimationFrame(frame),
    );
  }

  /** The tile ids in view. */
  tilesInView(): string[] {
    const b = this.map!.getBounds();
    return tilesIn([
      [b.getSouth(), b.getWest()],
      [b.getNorth(), b.getEast()],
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

  /** Replace a layer group with a freshly built one (`build` may leave it empty). */
  replace(key: GroupLayer, build: (group: L.LayerGroup) => void): void {
    this.layers[key]?.remove();
    const group = L.layerGroup();
    build(group);
    this.layers[key] = group.addTo(this.map!);
  }

  /** Rebuild a layer group when any of `deps` differs from the last sync. */
  layer(
    key: GroupLayer,
    deps: unknown[],
    build: (group: L.LayerGroup) => void,
  ): void {
    if (this.changed(key, deps)) this.replace(key, build);
  }

  /** A click handler that does nothing while a route is being drawn. */
  unlessDrawing(f: () => void): () => void {
    return () => {
      if (!this.owner?.planner.isDrawing) f();
    };
  }

  /**
   * Relief, water and names. Water and names come in world files that are
   * fetched the first time their layer is on (never while it's off); the map
   * redraws when they arrive.
   */
  /** Outline the squares with climate data that aren't loaded: a click loads one. */
  syncSquares(s: MapState): void {
    const atlas = this.owner?.atlas;
    const header = atlas?.climate?.header;
    this.layer('squares', [header, s.tiles, s.loading], (group) => {
      if (!atlas || !header) return;
      for (const id of header.tiles) {
        if (atlas.tiles.has(id)) continue;
        const square = L.rectangle(tileArea(id, header.tile), {
          pane: 'squares',
          interactive: false,
          weight: 1,
          // Dashed until a click starts loading it.
          className: atlas.loading.has(id)
            ? 'stroke-wt-accent [stroke-opacity:0.45] fill-wt-accent [fill-opacity:0.12]'
            : 'stroke-wt-accent [stroke-opacity:0.45] [stroke-dasharray:4_4] fill-wt-accent [fill-opacity:0.04]',
        }).addTo(group);
        // Its path exists once the group is on the map.
        square.on('add', () =>
          square.getElement()?.setAttribute('data-tile', id),
        );
      }
    });
  }

  syncDetails(s: MapState, grids: ClimateGrid[]): void {
    const atlas = this.owner!.atlas;
    const files = <K extends DetailKind>(kind: K) => {
      const data = atlas.detail(kind);
      if (!data) void atlas.loadDetail(kind);
      return data ? [data] : [];
    };

    this.layer(
      'relief',
      [...grids, s.details.relief, s.reliefTiles],
      (group) => {
        if (!s.details.relief) return;
        grids.forEach((g) => {
          const [[south, west]] = g.area;
          const id = `${south}_${west}`;
          const relief = atlas.reliefTiles.get(id);
          if (!relief) {
            void atlas.loadRelief(id);
            return;
          }
          // The terrain is the same in every climate: no week or metric in the key.
          const r = cachedRaster(g, 'relief', () => reliefRaster(g, relief));
          L.imageOverlay(r.url, r.bounds, {
            pane: 'relief',
            interactive: false,
          }).addTo(group);
        });
      },
    );

    this.layer('water', [s.detailFiles, s.details.water], (group) => {
      if (!s.details.water) return;
      for (const w of files('water')) {
        for (const lake of w.lakes) {
          L.polygon(lake.map(lonLat), {
            pane: 'water',
            interactive: false,
            stroke: false,
            fillOpacity: 1,
            className: 'fill-wt-sea',
          }).addTo(group);
        }
        for (const river of w.rivers) {
          L.polyline(river.map(lonLat), {
            pane: 'water',
            interactive: false,
            weight: 1.2,
            className: 'stroke-[#5f8db3]/85',
          }).addTo(group);
        }
      }
    });

    // While drawing with snapping on, the network the clicks snap to.
    this.layer('cyclenet', [s.detailFiles, s.showCycleNet], (group) => {
      if (!s.showCycleNet) return;
      const renderer = (this.netRenderer ??= L.canvas({ pane: 'water' }));
      // Black outline, white inside, like a road on a map, so the routes
      // stand apart from everything else: every outline first, then every
      // fill, so junctions stay white.
      const lines = files('cyclenet').flatMap((net) =>
        net.lines.map((line) => line.map(lonLat)),
      );
      for (const [color, weight] of [
        ['#17212b', 4],
        ['#fff', 2],
      ] as const) {
        for (const line of lines) {
          L.polyline(line, {
            renderer,
            interactive: false,
            weight,
            color,
            opacity: 1,
            lineCap: 'round',
            lineJoin: 'round',
          }).addTo(group);
        }
      }
    });

    // Only the capitals when zoomed out, so a wide view stays readable.
    const zoom = this.map!.getZoom();
    const deps = [s.detailFiles, s.cities, isCapitalsOnly(zoom)];
    this.layer('labels', deps, (group) => {
      if (s.cities === 'off') return;
      for (const p of files('places')) {
        for (const [name, lon, lat, isCapital, pop, rank] of p.places) {
          if (!isPlaceShown(s.cities, zoom, pop, rank, isCapital === 1))
            continue;
          label(
            name,
            lat,
            lon,
            isCapital
              ? `${PLACE} is-capital [&>span]:text-[11px] [&>span]:font-semibold`
              : PLACE,
          ).addTo(group);
        }
      }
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

  /** What the map shows, as the `view` setting has it. */
  viewNow(): string {
    const c = this.map!.getCenter();
    return formatView([this.map!.getZoom(), c.lat, c.lng]);
  }

  /** Whether the map shows `view`, to the pixel (Leaflet keeps its position
   * in whole pixels, so a view read back can differ in the last decimals). */
  isAt(view: string): boolean {
    const v = parseView(view);
    if (!v) return true;
    const map = this.map!;
    const [zoom, lat, lon] = v;
    const off = map
      .project(map.getCenter())
      .distanceTo(map.project([lat, lon]));
    return map.getZoom() === zoom && off < 1;
  }

  /** Jump to `view`. A jump, not a glide: it lands at once, exactly where
   * the setting says, so nothing is left in between to report or interrupt. */
  goTo(view: string) {
    const [zoom, lat, lon] = parseView(view)!;
    this.map!.setView([lat, lon], zoom, { animate: false });
  }

  /** Cells per rain dot (or emoji), so they are at least `px` apart at the current zoom. */
  rainBlock(step: number, px: number): number {
    const pxPerDeg = (256 * 2 ** (this.map?.getZoom() ?? 5)) / 360;
    return Math.max(1, Math.ceil(px / (step * pxPerDeg)));
  }

  sync(s: MapState) {
    this.lastState = s;
    const map = this.map!;
    const atlas = this.owner!.atlas;
    const countries = atlas.countries;

    // The countries are also the land itself, so they always load; the
    // Borders toggle only shows or hides their outlines.
    if (countries && this.changed('countries', countries)) {
      this.layers.land?.remove();
      this.layers.land = L.geoJSON(countries, {
        pane: 'land',
        interactive: false,
        style: { stroke: false, fillOpacity: 1, className: 'fill-wt-land' },
      }).addTo(map);
    }
    this.layer('borders', [countries, s.details.borders], (group) => {
      if (!countries || !s.details.borders) return;
      L.geoJSON(countries, {
        pane: 'borders',
        interactive: false,
        style: { weight: 0.8, fill: false, className: 'stroke-wt-border/55' },
      }).addTo(group);
    });
    // The loaded tiles in view: grids differ per climate, so a switch
    // redraws everything that depends on them.
    const grids = this.grids();
    this.syncDetails(s, grids);
    this.syncSquares(s);

    this.layer(
      'temp',
      [s.week, s.tempMetric, s.showTemp, ...grids],
      (group) => {
        if (!s.showTemp) return;
        for (const g of grids) {
          const r = cachedRaster(g, `temp/${s.week}/${s.tempMetric}`, () =>
            temperatureRaster(g, s.phase, s.tempMetric),
          );
          L.imageOverlay(r.url, r.bounds, {
            pane: 'climate',
            interactive: false,
          }).addTo(group);
        }
      },
    );
    const isEmoji = s.rainMetric === 'days';
    const block = this.rainBlock(grids[0]?.step ?? 0.25, isEmoji ? 30 : 9);
    this.layer(
      'rain',
      [s.week, s.rainMetric, s.rainThreshold, s.showRain, block, ...grids],
      (group) => {
        if (!s.showRain) return;
        if (isEmoji) {
          const marks = grids.flatMap((g) =>
            rainMarks(g, s.phase, s.rainThreshold, block),
          );
          new EmojiLayer(marks).addTo(group);
          return;
        }
        const renderer = (this.rainRenderer ??= L.canvas({
          pane: 'rain',
          padding: 0.3,
        }));
        for (const g of grids) {
          for (const d of rainDots(
            g,
            s.phase,
            s.rainMetric,
            s.rainThreshold,
            block,
          )) {
            L.circle(latLng(d), {
              radius: d.radius,
              renderer,
              interactive: false,
              color: '#ffffff',
              opacity: 0.5,
              weight: 0.8,
              fillColor: '#112f6e',
              fillOpacity: 0.6,
            }).addTo(group);
          }
        }
      },
    );

    if (grids.length) {
      const block = this.rainBlock(grids[0]!.step, WIND_SPACING);
      this.layer('wind', [s.week, s.showWind, block, ...grids], (group) => {
        if (!s.showWind) return;
        new WindLayer(
          grids.flatMap((g) => windArrows(g, s.phase, block)),
        ).addTo(group);
      });
    }

    // Every other route, dashed: the presets and your own routes. Click one to pick it. The Routes toggle hides them (the
    // selected route always shows).
    const selected = s.rides.map((r) => r.route?.id).join(' ');
    this.layer(
      'overview',
      [selected, atlas.overview.length, s.ownRoutes, s.details.routes],
      (group) => {
        if (!s.details.routes) return;
        const names = new Map(atlas.presets.map((r) => [r.id, r.name]));
        const others = [
          ...atlas.overview.map((r) => ({
            id: r.id,
            name: names.get(r.id) ?? r.id,
            color: r.color,
            line: r.lat.map((lat, i) => [lat, r.lon[i]!] as [number, number]),
          })),
          ...s.ownRoutes.map((r) => ({
            id: r.id,
            name: r.name,
            color: r.color,
            line: r.points.map(latLng),
          })),
        ];
        for (const r of others) {
          if (s.rides.some((x) => x.route?.id === r.id)) continue;
          L.polyline(r.line, {
            pane: 'overview',
            color: r.color,
            weight: 2.5,
            opacity: 0.75,
            dashArray: '6 5',
            className: 'cursor-pointer hover:stroke-4 hover:[stroke-opacity:1]',
          })
            .bindTooltip(r.name, STICKY_TIP)
            .on(
              'click',
              this.unlessDrawing(
                () => void this.owner?.planner.selectRoute(r.id),
              ),
            )
            .addTo(group);
        }
      },
    );

    // The selected routes, the first one on top; while one is being drawn
    // further, that's the new line (its trip follows the drawing).
    const routes = s.rides.map((r) => r.route);
    const colors = s.rides.map((r) => r.color);
    this.layer('routes', [...routes, ...colors], (group) => {
      for (const r of [...s.rides].reverse()) {
        if (!r.route) continue;
        const latlngs = r.route.points.map(latLng);
        L.polyline(latlngs, {
          color: '#fff',
          weight: 7,
          opacity: 0.9,
          interactive: false,
        }).addTo(group);
        L.polyline(latlngs, {
          color: r.color,
          weight: ROUTE_WEIGHT,
          interactive: false,
        }).addTo(group);
      }
    });
    // Every route's start and night stops, and its selected day's stretch.
    const trips = s.rides.map((r) => r.trip);
    this.layer('stops', [...trips, s.highlightedDay], (group) => {
      // A circle for a night, a triangle where a rest day follows (two
      // nights there); the same size either way.
      const stop = (d: TripDay, isHi: boolean, hasRestNext: boolean) => {
        const ring = isHi ? ROUTE_ACCENT : STOP_RING;
        const weight = 2;
        const glow = STOP_HALO;
        const fill = tempSwatch(d.weather.high, '#888');
        const m = hasRestNext
          ? L.marker(latLng(d.sleep), {
              pane: 'stops',
              keyboard: false,
              icon: L.divIcon({
                className: '',
                iconSize: [14, 13],
                iconAnchor: [7, 8],
                html: `<svg width="14" height="13" viewBox="0 0 14 13" class="${glow} overflow-visible"><polygon points="7,1.5 13,11.5 1,11.5" style="fill:${fill};stroke:${ring};stroke-width:${weight};stroke-linejoin:round" /></svg>`,
              }),
            })
          : L.circleMarker(latLng(d.sleep), {
              pane: 'stops',
              radius: STOP_RADIUS,
              color: ring,
              weight,
              className: glow,
              fillColor: fill,
              fillOpacity: 1,
            });
        m.bindTooltip(
          `Night ${d.n} · ${fmtShortDate(d.date)}${hasRestNext ? ' · rest day next' : ''}`,
          { direction: 'top', offset: [0, -4] },
        );
        m.on('click', () => this.owner?.planner.highlightDay(d));
        m.addTo(group);
      };
      for (const { trip, route } of s.rides) {
        if (!trip || !route) continue;
        L.circleMarker(latLng(route.points[0]!), {
          pane: 'stops',
          radius: STOP_RADIUS,
          color: '#fff',
          weight: 2,
          fillColor: '#111',
          fillOpacity: 1,
        })
          .bindTooltip('Start', { direction: 'top' })
          .addTo(group);
        for (const d of trip.days) {
          if (d.isRest) continue;
          // The rest days that follow are spent at this stop too (days are
          // numbered from 1, so trip.days[n] is the next one).
          let lastHere = d.n;
          while (trip.days[lastHere]?.isRest) lastHere++;
          const hi = s.highlightedDay ?? 0;
          stop(d, hi >= d.n && hi <= lastHere, lastHere > d.n);
        }
      }
      if (!s.highlightedDay) return;
      for (const r of s.rides) {
        const d = r.trip?.days.find((x) => x.n === s.highlightedDay);
        if (!r.route || !d || d.isRest) continue;
        const seg = r.route.points.filter(
          (p) => p.km >= d.fromKm && p.km <= d.toKm,
        );
        const a = pointAt(r.route.points, d.fromKm);
        const b = pointAt(r.route.points, d.toKm);
        L.polyline([latLng(a), ...seg.map(latLng), latLng(b)], {
          color: ROUTE_ACCENT,
          weight: ROUTE_WEIGHT,
          interactive: false,
        }).addTo(group);
      }
    });

    // Where the rider is as each month (or week) begins, over that night's
    // stop, on every route.
    this.layer('dates', [...trips, s.dates], (group) => {
      for (const trip of trips) {
        if (!trip) continue;
        for (const { day, label: text } of milestones(trip, s.dates)) {
          label(text, day.sleep.lat, day.sleep.lon, STOP_DATE).addTo(group);
        }
      }
    });

    // A double-click zooms in, except while drawing: there it finishes the route.
    if (this.changed('drawing', s.isDrawing)) {
      if (s.isDrawing) map.doubleClickZoom.disable();
      else map.doubleClickZoom.enable();
      map.getContainer().style.cursor = s.isDrawing ? 'crosshair' : '';
    }
    // While drawing: the clicks as a thin dashed sketch, the route made from
    // them (matched to the cycle routes, or straight) over it. A route drawn
    // further is the selected route already, so it isn't drawn twice.
    this.layer('drawn', [s.drawn, s.sketch.length, s.isRedrawing], (group) => {
      if (!s.isDrawing || !s.sketch.length) return;
      L.polyline(s.sketch.map(latLng), {
        color: '#5d6b78',
        weight: 1.5,
        dashArray: '3 5',
        interactive: false,
      }).addTo(group);
      for (const p of s.sketch) {
        L.circleMarker(latLng(p), {
          radius: 3,
          color: '#fff',
          weight: 1,
          fillColor: '#5d6b78',
          fillOpacity: 1,
          interactive: false,
        }).addTo(group);
      }
      if (s.isRedrawing) return;
      L.polyline(s.drawn.map(latLng), {
        color: OWN_COLOR,
        weight: 4,
        opacity: 0.9,
        lineCap: 'round',
        lineJoin: 'round',
        interactive: false,
      }).addTo(group);
    });
  }
}

/**
 * Rainy-day emoji drawn into map tiles: text on a canvas, so thousands of them
 * stay cheap, at the same size in pixels at every zoom.
 */
class EmojiLayer extends L.GridLayer {
  constructor(readonly marks: RainMark[]) {
    super({ pane: 'rain', updateWhenZooming: false });
  }

  createTile(coords: L.Coords): HTMLCanvasElement {
    const size = this.getTileSize();
    const tile = document.createElement('canvas');
    const ratio = window.devicePixelRatio || 1;
    tile.width = size.x * ratio;
    tile.height = size.y * ratio;
    const ctx = tile.getContext('2d')!;
    ctx.scale(ratio, ratio);
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    // Clouds are white and grey: a soft shadow keeps them apart from pale land.
    ctx.shadowColor = 'rgb(0 0 0 / 0.45)';
    ctx.shadowBlur = 3;
    const map = this._map;
    const origin = coords.scaleBy(size);
    // Emoji near the edge spill into the next tile: draw those too.
    const margin = 16;
    for (const m of this.marks) {
      const p = map.project([m.lat, m.lon], coords.z).subtract(origin);
      if (
        p.x < -margin ||
        p.y < -margin ||
        p.x > size.x + margin ||
        p.y > size.y + margin
      )
        continue;
      ctx.font = `${m.tier.px}px sans-serif`;
      ctx.fillText(m.tier.emoji, p.x, p.y);
    }
    return tile;
  }
}

/** Pixels between wind arrows. */
const WIND_SPACING = 44;

/** An arrow's length and its head, px: the same for every wind; its colour is the strength. */
const ARROW = 11;
const HEAD = 6;

/**
 * The windiest riding hour's wind as arrows, pointing where it blows and
 * coloured by its speed (windColor), drawn into map tiles like the rain emoji, at the same size in pixels at
 * every zoom.
 */
class WindLayer extends L.GridLayer {
  constructor(readonly arrows: WindArrow[]) {
    super({ pane: 'wind', updateWhenZooming: false });
  }

  createTile(coords: L.Coords): HTMLCanvasElement {
    const size = this.getTileSize();
    const tile = document.createElement('canvas');
    const ratio = window.devicePixelRatio || 1;
    tile.width = size.x * ratio;
    tile.height = size.y * ratio;
    const ctx = tile.getContext('2d')!;
    ctx.scale(ratio, ratio);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    const map = this._map;
    const origin = coords.scaleBy(size);
    const margin = 20;
    for (const a of this.arrows) {
      const steady = Math.hypot(a.u, a.v);
      // Calm, or from a different side every day: no wind to point at.
      if (!(a.speed * 3.6 >= CALM_KMH) || !(a.steadiness >= STEADY)) continue;
      const p = map.project([a.lat, a.lon], coords.z).subtract(origin);
      if (
        p.x < -margin ||
        p.y < -margin ||
        p.x > size.x + margin ||
        p.y > size.y + margin
      )
        continue;
      // Screen y grows southwards; the arrow is centred on its point.
      const dx = a.u / steady;
      const dy = -a.v / steady;
      const tip = [p.x + (dx * ARROW) / 2, p.y + (dy * ARROW) / 2] as const;
      ctx.beginPath();
      ctx.moveTo(p.x - (dx * ARROW) / 2, p.y - (dy * ARROW) / 2);
      ctx.lineTo(...tip);
      ctx.moveTo(
        tip[0] - HEAD * (dx - dy * 0.6),
        tip[1] - HEAD * (dy + dx * 0.6),
      );
      ctx.lineTo(...tip);
      ctx.lineTo(
        tip[0] - HEAD * (dx + dy * 0.6),
        tip[1] - HEAD * (dy - dx * 0.6),
      );
      // A dark edge keeps the colour readable on the light ones.
      ctx.strokeStyle = 'rgb(0 0 0 / 0.6)';
      ctx.lineWidth = 5.5;
      ctx.stroke();
      ctx.strokeStyle = windColor(a.speed * 3.6);
      ctx.lineWidth = 3.25;
      ctx.stroke();
    }
    return tile;
  }
}

/** A [lon, lat] pair from the data files as Leaflet's [lat, lng]. */
const lonLat = ([lon, lat]: [number, number]): [number, number] => [lat, lon];

/** A map label: the name as text (never HTML), in the labels pane. */
function label(name: string, lat: number, lon: number, className: string) {
  const html = document.createElement('span');
  html.textContent = name;
  return L.marker([lat, lon], {
    pane: 'labels',
    interactive: false,
    keyboard: false,
    icon: L.divIcon({ className, html, iconSize: [0, 0] }),
  });
}

/** A point as Leaflet's [lat, lng]. */
const latLng = (p: { lat: number; lon: number }): [number, number] => [
  p.lat,
  p.lon,
];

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

  onHover = (latlng: L.LatLng, map: L.Map) => {
    const grid = this.atlas.climate;
    if (!grid) return;
    const lat = latlng.lat;
    const lon = latlng.lng;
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
      const cursor = map.latLngToContainerPoint(latlng);
      const bounds = map.getBounds().pad(0.1);
      let best = 14 * 14;
      let near: { ride: Ride; km: number } | undefined;
      for (const ride of this.planner.rides) {
        for (const p of ride.route?.points ?? []) {
          if (!bounds.contains(latLng(p))) continue;
          const pt = map.latLngToContainerPoint(latLng(p));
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

  onClick = (latlng: L.LatLng) => {
    if (this.planner.isDrawing) {
      this.planner.addDrawnPoint(latlng.lat, latlng.lng);
      return;
    }
    const day = this.planner.hover?.onRoute?.day;
    if (day) {
      this.planner.highlightDay(day);
      return;
    }
    const header = this.atlas.climate?.header;
    const id = header && tileId(latlng.lat, latlng.lng, header.tile);
    if (id && header.tiles.includes(id) && !this.atlas.tiles.has(id))
      void this.atlas.pick(id);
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
    {{! Leaflet's own elements: tooltips in the app's type, a shorter
        attribution on phones, the relief multiplied onto the colours, and no
        zoom animation for those who'd rather not. }}
    <div
      class="h-full w-full bg-wt-sea font-body [&_.leaflet-relief-pane]:mix-blend-multiply [&_.leaflet-tooltip]:text-[12px] max-desktop:[&_.leaflet-control-attribution]:text-[9px] max-desktop:[&_.leaflet-control-attribution]:leading-[1.3] motion-reduce:[&.leaflet-zoom-anim_.leaflet-zoom-animated]:transition-none!"
      aria-label="Map of the climate around {{this.weekLabel}} and routes"
      {{LeafletModifier
        map=this
        state=this.state
        onMove=this.moved
        onResize=this.resized
      }}
      ...attributes
    ></div>
  </template>
}
