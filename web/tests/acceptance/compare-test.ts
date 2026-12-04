import { module, test } from 'qunit';
import {
  click,
  currentURL,
  find,
  findAll,
  select,
  triggerEvent,
  visit,
} from '@ember/test-helpers';
import {
  drawnProps,
  planURL,
  setupApplicationTest,
  theMap,
} from 'forkcast/tests/helpers';
import { ROUTE_COLORS } from 'forkcast/services/planner';
import { isoDate } from 'forkcast/utils/settings';
import { boxOf } from 'forkcast/utils/route';
import { addDays } from 'forkcast/utils/itinerary';

/** The map's lines drawn in a colour: picked routes, or the picked day's
 * stretches in the accent. */
const lines = (color: string) =>
  color === PICK
    ? drawnProps('stretch')
    : drawnProps('routes').filter((p) => p['color'] === color);

/** The day chart's column for day `n`. */
const column = (n: number) =>
  findAll('[role="slider"] g.cursor-pointer').find(
    (g) => g.querySelector('text')?.textContent?.trim() === String(n),
  )!;

/** The selected day on each route, as the chart's table has it: the route's
 * name and its climbing. */
const days = () =>
  findAll('.wt-compare tbody tr').map((tr) =>
    [...tr.querySelectorAll('td')]
      .slice(0, 2)
      .map((td) => td.textContent?.trim()),
  );

/** The purple of the selected day's stretch on the map. */
const PICK = '#a020f0';

module('Acceptance | compare routes', function (hooks) {
  setupApplicationTest(hooks);

  test('one route looks just like several: a row, a band, a column', async function (assert) {
    await visit('/?highlightedDay=3');
    assert.dom('.wt-ride').exists({ count: 1 });
    assert.dom('.wt-band').exists({ count: 1 }, 'its band, in its colour');
    assert.ok(lines(ROUTE_COLORS[0]!).length, 'the first colour, alone too');
    assert.dom('.wt-compare tbody tr').exists({ count: 1 }, "the day's table");
    assert
      .dom('.wt-summary thead th:not(:first-child)')
      .exists({ count: 1 }, 'a stats column');
    assert
      .dom('[aria-label="Remove Interlaken – Málaga"]')
      .isDisabled('the last route stays');
  });

  test("the size buttons share the day's line: the day's table gets the whole width", async function (assert) {
    await visit('/?highlightedDay=3');
    const panel = find('.wt-chart-size')!.parentElement!.parentElement!;
    const table = find('.wt-compare')!.parentElement!.getBoundingClientRect();
    const buttons = find('.wt-chart-size')!.getBoundingClientRect();
    const day = find('.wt-chart-size')!.previousElementSibling!;
    assert.dom(day).hasText(/^Day 3/, 'the day on their left');
    assert.strictEqual(
      Math.round(table.right),
      Math.round(panel.getBoundingClientRect().right),
      'the table reaches the edge',
    );
    assert.ok(
      buttons.bottom <= table.top,
      'under the buttons, not beside them',
    );
  });

  test('a route added goes into the URL, onto the map and into the chart', async function (assert) {
    await visit('/');
    await select('#add-route', 'ev15');
    assert.strictEqual(planURL(), '/?routeIds=interlaken-malaga~ev15');
    assert.dom('.wt-ride').exists({ count: 2 });
    assert.dom('#route-2 option:checked').includesText('Rhine');
    assert.dom('#add-route').hasValue('', 'the add list goes back to empty');
    assert.dom('.wt-band').exists({ count: 2 }, 'a band per route');
    assert.ok(lines(ROUTE_COLORS[0]!).length, 'the first in its colour');
    assert.ok(lines(ROUTE_COLORS[1]!).length, 'the second in its own');
    assert
      .dom('.wt-summary thead th:not(:first-child)')
      .exists({ count: 2 }, 'the trips at a glance, a column each');
  });

  test('one selected day, on every route', async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev15');
    await click(column(3));
    assert.ok(planURL().includes('highlightedDay=3'), planURL());
    const rows = days();
    assert.strictEqual(rows.length, 2);
    assert.ok(rows[0]![0]!.includes('Interlaken'), rows[0]![0]);
    assert.ok(rows[1]![0]!.includes('Rhine'), rows[1]![0]);
    assert.ok(
      rows.every(([, climbing]) => /^\d+m$/.test(climbing ?? '')),
      'the climbing',
    );
    assert.strictEqual(lines(PICK).length, 2, "each route's stretch");
  });

  test('a shorter trip has arrived on later days', async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev14');
    await click(column(31));
    assert.deepEqual(days()[1]?.[1], '🏁');
    assert.strictEqual(lines(PICK).length, 1, 'only the longer one rides on');
  });

  test('a route turns round, and only the first one clears the day', async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev15&highlightedDay=4');
    await click(
      '[aria-label="Ride EuroVelo 15 – Rhine Cycle Route the other way"]',
    );
    assert.ok(planURL().includes('routeIds=interlaken-malaga~!ev15'));
    assert.ok(planURL().includes('highlightedDay=4'), 'the day stays');
    await click('[aria-label="Ride Interlaken – Málaga the other way"]');
    assert.ok(planURL().includes('routeIds=!interlaken-malaga~!ev15'));
    assert.notOk(planURL().includes('highlightedDay'), 'the day goes');
  });

  test('a route is swapped in its own list, keeping its place', async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev15&highlightedDay=4');
    await select('#route-2', 'ev14');
    assert.ok(planURL().includes('routeIds=interlaken-malaga~ev14'));
    assert.ok(planURL().includes('highlightedDay=4'), 'the day stays');
    await select('#route-1', 'ev6');
    assert.strictEqual(planURL(), '/?routeIds=ev6~ev14', 'the day goes');
  });

  test('the same route again comes the other way', async function (assert) {
    await visit('/?routeIds=ev6');
    await select('#add-route', 'ev6');
    assert.strictEqual(planURL(), '/?routeIds=ev6~!ev6');
  });

  test('up to three routes, and each can go again', async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev15');
    await select('#add-route', 'ev14');
    assert.dom('#add-route').doesNotExist('no room for a fourth');
    assert.dom('.wt-band').exists({ count: 3 });
    await click('[aria-label="Remove EuroVelo 15 – Rhine Cycle Route"]');
    assert.strictEqual(planURL(), '/?routeIds=interlaken-malaga~ev14');
    await click('[aria-label="Remove EuroVelo 14 – Waters of Central Europe"]');
    assert.strictEqual(planURL(), '/', 'the default route alone');
    assert
      .dom('.wt-summary thead th:not(:first-child)')
      .exists({ count: 1 }, 'the stats have one column again');
  });

  test('a link keeps the routes it can, and a broken one reads as the default', async function (assert) {
    await visit('/?routeIds=ev15~nowhere~ev15~ev14~ev6');
    assert.dom('#route-1 option:checked').includesText('Rhine');
    assert.dom('.wt-ride').exists({ count: 3 }, 'unknown and twice go');
    await visit('/?routeIds=ev15,ev14');
    assert.dom('#route-1 option:checked').includesText('Interlaken');
    assert.dom('.wt-ride').exists({ count: 1 });
  });

  test("a rest day picks its stop's triangle, in purple", async function (assert) {
    // Five riding days, then a rest: day 6 is spent where day 5 ended.
    const picked = () =>
      drawnProps('stops').filter(
        (p) => p['kind'] === 'rest' && p['ring'] === PICK,
      );
    await visit('/?highlightedDay=6');
    assert.strictEqual(picked().length, 1, 'the rest day');
    await visit('/?highlightedDay=5');
    assert.strictEqual(picked().length, 1, 'the day riding there');
    await visit('/?highlightedDay=7');
    assert.strictEqual(picked().length, 0, 'the next riding day: a circle');
  });

  test("the day's wind: its speed, the way ridden and the way it blows", async function (assert) {
    await visit('/?highlightedDay=3');
    assert.dom('.wt-compare .wt-ride-wind').exists({ count: 1 });
    assert.dom('.wt-compare .wt-ride-wind').hasText(/\d+ km\/h/);
    assert
      .dom('.wt-compare .wt-ride-wind')
      .hasAttribute('title', /^Wind \d+ km\/h.*riding (N|NE|E|SE|S|SW|W|NW)/);
    assert.dom('.wt-compare .wt-ride-way .wt-bike').exists('the rider');
  });

  test('clicking the picked day again keeps it picked', async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev15');
    await click(column(3));
    await click(column(3));
    assert.ok(planURL().includes('highlightedDay=3'), planURL());
  });

  test("a double click zooms the map to that day on the band's own route", async function (assert) {
    await visit('/?routeIds=interlaken-malaga~ev15');
    const planner = this.owner.lookup('service:planner');
    const band = (i: number) => {
      const r = findAll('.wt-band')[i]!.getBoundingClientRect();
      return r.top + r.height / 2;
    };

    /** Whether the map, and so the link, is on day 3 of ride `i`: that
     * day's stretch centred, near enough (the zoom is in tenths). */
    const onDay3 = (i: number) => {
      const day = planner.trips[i]!.days[2]!;
      const points = planner.rides[i]!.route!.points;
      const [s, w, n, e] = boxOf(
        points.filter((p) => p.km >= day.fromKm && p.km <= day.toKm),
      )!;
      const map = theMap();
      const middle = map.project([(w + e) / 2, (s + n) / 2]);
      const { clientWidth, clientHeight } = map.getContainer();
      const off = Math.hypot(
        middle.x - clientWidth / 2,
        middle.y - clientHeight / 2,
      );
      return off < 10 && currentURL().includes('view=');
    };

    await triggerEvent(column(3), 'dblclick', { clientY: band(1) });
    assert.true(onDay3(1), 'the second route’s day 3, in the link');
    assert.false(onDay3(0));

    await triggerEvent(column(3), 'dblclick', { clientY: band(0) });
    assert.true(onDay3(0), 'and the first’s');
  });

  test('a trip under way outlines today', async function (assert) {
    const started = isoDate(addDays(new Date(), -2));
    await visit(`/?start=${started}`);
    assert.dom('.wt-today').exists({ count: 1 });
    assert.dom(column(3).querySelector('.wt-today')).exists('on day 3');

    const later = isoDate(addDays(new Date(), 5));
    await visit(`/?start=${later}`);
    assert.dom('.wt-today').doesNotExist('not before the trip');
  });
});
