import {
  setupApplicationTest as upstreamSetupApplicationTest,
  setupRenderingTest as upstreamSetupRenderingTest,
  setupTest as upstreamSetupTest,
  type SetupTestOptions,
} from 'ember-qunit';
import { click, currentURL, find } from '@ember/test-helpers';
import type { Map as GlMap } from 'maplibre-gl';
import { mapOf, type ShownMap } from 'forkcast/components/wheel-map';
import type { SourceId } from 'forkcast/utils/map-style';
import { storage } from 'forkcast/utils/stored';

/** Tests keep what the app stores in the browser under their own keys,
 * never touching yours, and start each test with nothing stored. */
storage.prefix = 'forkcast:test:';
function isolateStorage(hooks: NestedHooks) {
  hooks.beforeEach(function () {
    for (const key of Object.keys(localStorage)) {
      if (key.startsWith(storage.prefix)) localStorage.removeItem(key);
    }
    storage.failed = false;
  });
}

/** Store `value` under `key` as the app would, e.g. as left by an earlier
 * visit. */
export function storeAsApp(key: string, value: unknown): void {
  localStorage.setItem(storage.prefix + key, JSON.stringify(value));
}

/** The current URL without the map's `view`, which picking routes writes
 * too: for tests about everything else in the plan. */
export function planURL(): string {
  return (
    currentURL().replace(/([?&])view=[^&]*(&|$)/, (_m, a: string, b: string) =>
      b ? a : '',
    ) || '/'
  );
}

/** What the map on the page shows (a WebGL map has no elements to look at). */
function shown(): ShownMap {
  return mapOf.get(find('.maplibregl-map')!)!;
}

/** The map on the page. */
export function theMap(): GlMap {
  return shown().map;
}

/** What the map's source `id` was last given to draw. */
export function drawn(id: SourceId): GeoJSON.Feature[] {
  return shown().data.get(id) ?? [];
}

/** Its features' properties. */
export function drawnProps(id: SourceId): Record<string, unknown>[] {
  return drawn(id).map((f) => f.properties ?? {});
}

/** A real click on the map at `lat`, `lon` (the test page is scaled: the
 * map's pixels aren't the screen's). */
export async function clickMap(lat: number, lon: number): Promise<void> {
  const map = theMap();
  const canvas = map.getCanvas();
  const box = canvas.getBoundingClientRect();
  const scale = box.width / canvas.clientWidth;
  const { x, y } = map.project([lon, lat]);
  await click(canvas, {
    clientX: box.left + x * scale,
    clientY: box.top + y * scale,
  });
}

/** The map's picture layers of `kind` ('temp', 'relief'): their images (as
 * data URLs, to compare), by tile. */
export function pictures(kind: string): string[] {
  return [...shown().pictures]
    .filter(([id]) => id.startsWith(`${kind}:`))
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([, canvas]) => canvas.toDataURL());
}

/** Whether the map is centred on `lat`, `lon`, to the pixel. */
export function isCentredOn(lat: number, lon: number): boolean {
  const map = theMap();
  const a = map.project(map.getCenter());
  const b = map.project([lon, lat]);
  return Math.hypot(a.x - b.x, a.y - b.y) < 1;
}

/** What the app stored under `key`. */
export function storedByApp(key: string): unknown {
  const raw = localStorage.getItem(storage.prefix + key);
  return raw === null ? undefined : JSON.parse(raw);
}

// This file exists to provide wrappers around ember-qunit's
// test setup functions. This way, you can easily extend the setup that is
// needed per test type.

function setupApplicationTest(hooks: NestedHooks, options?: SetupTestOptions) {
  upstreamSetupApplicationTest(hooks, options);
  isolateStorage(hooks);

  // Additional setup for application tests can be done here.
  //
  // For example, if you need an authenticated session for each
  // application test, you could do:
  //
  // hooks.beforeEach(async function () {
  //   await authenticateSession(); // ember-simple-auth
  // });
  //
  // This is also a good place to call test setup functions coming
  // from other addons:
  //
  // setupIntl(hooks, 'en-us'); // ember-intl
  // setupMirage(hooks); // ember-cli-mirage
}

function setupRenderingTest(hooks: NestedHooks, options?: SetupTestOptions) {
  upstreamSetupRenderingTest(hooks, options);
  isolateStorage(hooks);

  // Additional setup for rendering tests can be done here.
}

function setupTest(hooks: NestedHooks, options?: SetupTestOptions) {
  upstreamSetupTest(hooks, options);
  isolateStorage(hooks);

  // Additional setup for unit tests can be done here.
}

export { setupApplicationTest, setupRenderingTest, setupTest };
