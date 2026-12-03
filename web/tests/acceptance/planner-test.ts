import { module, test } from 'qunit';
import {
  click,
  currentURL,
  fillIn,
  find,
  findAll,
  visit,
} from '@ember/test-helpers';
import { setupApplicationTest } from 'forkcast/tests/helpers';
import { button, field } from 'forkcast/tests/helpers/find';
import { isoDate } from 'forkcast/utils/settings';

/** A link's view of the central Alps, close enough for town names. */
const ALPS = '45.5~6.5~47.5~9.5';

/** The summary's value for a label, e.g. "Days". */
const summary = (label: string) =>
  (findAll('.wt-summary tbody tr') as HTMLTableRowElement[])
    .find((tr) => tr.cells[0]?.textContent?.trim() === label)
    ?.cells[1]?.textContent?.trim();

module('Acceptance | planner', function (hooks) {
  setupApplicationTest(hooks);

  test('it opens on the default route with a trip summary', async function (assert) {
    await visit('/');
    assert.strictEqual(currentURL(), '/');
    assert.dom('#route-1 option:checked').includesText('Interlaken – Málaga');
    assert.ok(Number(summary('Days')) > 0, 'the trip has days');
    assert.dom('[aria-label="Weather by day"]').exists('the day chart shows');
  });

  test('days come with how far they stray, place by place', async function (assert) {
    const atlas = this.owner.lookup('service:atlas');
    await visit('/');
    await atlas.pick('50_30');
    await atlas.pick('0_100');
    const at = (phase: number, lat: number, lon: number) =>
      atlas.climate!.at(phase, lat, lon, 5);
    const moscowJanuary = at(0.04, 55.75, 37.6).lowSpread;
    const singaporeJanuary = at(0.04, 1.35, 103.8).lowSpread;
    assert.true(moscowJanuary > 5, `Moscow's January nights ±${moscowJanuary}`);
    assert.true(singaporeJanuary < 2, `Singapore's ±${singaporeJanuary}`);
    const cold = Number.parseFloat(summary('Lowest low') ?? '');
    const average = Number.parseFloat(
      (summary('Lowest day') ?? '').split(', ')[1] ?? '',
    );
    assert.true(cold < average, `likely ${cold} °C, on average ${average} °C`);
  });

  test('trip settings go into the URL and change the trip', async function (assert) {
    await visit('/');
    const days = Number(summary('Days'));
    await fillIn(field('km per day'), '160');
    assert.strictEqual(currentURL(), '/?kmPerDay=160');
    assert.true(Number(summary('Days')) < days, 'longer days, fewer of them');
  });

  test('settings in the URL are read back', async function (assert) {
    await visit('/?kmPerDay=160&restDays=0');
    assert.dom(field('km per day')).hasValue('160');
    assert.strictEqual(summary('Rest days'), '0');
  });

  test('the trip uses the full-detail tiles along its route', async function (assert) {
    const atlas = this.owner.lookup('service:atlas');
    await visit('/');
    // Interlaken – Málaga crosses 40–50° N, 0–10° E and 30–40° N, 10–0° W.
    assert.true(atlas.tiles.has('40_0'), 'the Alps and eastern Spain');
    assert.true(atlas.tiles.has('30_-10'), 'Andalusia');
    const climate = atlas.climate!;
    assert.strictEqual(
      climate.gridAt(46.69, 7.86)?.step,
      0.25,
      'Interlaken is read from its tile',
    );
  });

  test('only the squares of the route load, and a click on the map loads another', async function (assert) {
    const atlas = this.owner.lookup('service:atlas');
    await visit('/');
    assert.deepEqual(
      [...atlas.tiles.keys()].sort(),
      ['30_-10', '30_0', '40_0'],
      'Interlaken – Málaga: three squares, nothing world-wide',
    );
    assert.true(
      Number.isNaN(atlas.climate!.at(0.04, 55.75, 37.6, 5).high),
      'Moscow: nothing known yet',
    );
    assert.dom('[data-tile="50_30"]').exists('its square is outlined');
    // A real click on an outlined square (the test page is scaled, so where
    // exactly it lands is Leaflet's business): that square loads.
    const square = find('[data-tile="50_30"]')!;
    const box = square.getBoundingClientRect();
    await click(square, {
      clientX: box.left + box.width / 2,
      clientY: box.top + box.height / 2,
    });
    const [picked] = atlas.squares;
    assert.strictEqual(atlas.squares.length, 1, 'kept for the next visit');
    assert.true(atlas.tiles.has(picked!), 'the clicked square loaded');
    assert.dom(`[data-tile="${picked}"]`).doesNotExist('its outline is gone');
    await atlas.pick('50_30');
    assert.false(
      Number.isNaN(atlas.climate!.at(0.04, 55.75, 37.6, 5).high),
      'Moscow, once its square is in',
    );
  });
  test('the climate switches the grids the map and the trip use', async function (assert) {
    const atlas = this.owner.lookup('service:atlas');
    // Madrid, mid-July: last 5 years are warmer than the 15-year average.
    const july = () => atlas.climate!.at(0.54, 40.4, -3.7, 5).high;
    const colours = () =>
      findAll('.leaflet-climate-pane img').map((i) => i.getAttribute('src'));
    await visit('/');
    await atlas.pick('40_-10'); // Madrid's square: off the default route
    const usual = { july: july(), colours: colours() };
    assert.true(usual.colours.length > 0, 'temperature images');
    await click(button('5 yrs'));
    assert.strictEqual(currentURL(), '/?climate=last5');
    assert.strictEqual(atlas.climateId, 'last5');
    assert.notStrictEqual(july(), usual.july, 'another grid');
    assert.notDeepEqual(colours(), usual.colours, 'the map is redrawn');
    await click(button('15 yrs'));
    assert.strictEqual(currentURL(), '/');
    assert.strictEqual(july(), usual.july, 'back to the usual one');
    assert.deepEqual(colours(), usual.colours);
  });

  test('1 yr is a real year, 2025: Madrid had a record-hot June', async function (assert) {
    const atlas = this.owner.lookup('service:atlas');
    const june = () => atlas.climate!.at(5.5 / 12, 40.4, -3.7, 5).high;
    await visit('/');
    await atlas.pick('40_-10'); // Madrid's square: off the default route
    const usual = june();
    await click(button('1 yr'));
    assert.strictEqual(currentURL(), '/?climate=last1');
    // Above 15 yrs even brought forward for the warming.
    assert.true(june() > usual + 1.5, `${june()} °C against ${usual} °C`);
  });

  test('the climate switch fills its row, and scrolls sideways on a narrow panel', async function (assert) {
    await visit('/');
    const panel = find('.wt-panel') as HTMLElement;
    const content = find('.wt-panel-scroll') as HTMLElement;
    const control = find('[aria-label="Climate"]') as HTMLElement;
    const block = control.closest('div.flex-col') as HTMLElement;
    // Layout widths: the test page shows the app scaled down, which
    // getBoundingClientRect() would include.
    panel.style.width = '600px';
    assert.strictEqual(
      control.offsetWidth,
      control.parentElement!.clientWidth,
      'as wide as its row',
    );
    panel.style.width = '240px';
    const width = content.scrollWidth;
    block.style.display = 'none';
    assert.strictEqual(
      content.scrollWidth,
      width,
      "it doesn't widen a narrow panel's content",
    );
    block.style.display = '';
    const row = control.parentElement!;
    assert.true(row.scrollWidth > row.clientWidth, 'it scrolls instead');
  });

  test('a climate in the URL is loaded, an unknown one reads as the usual', async function (assert) {
    const atlas = this.owner.lookup('service:atlas');
    await visit('/?climate=elnino');
    assert.strictEqual(atlas.climateId, 'elnino');
    await visit('/?climate=nino');
    assert.strictEqual(atlas.climateId, 'last15');
  });

  test('map details switch their layers on and off', async function (assert) {
    await visit('/');
    assert.dom('.leaflet-relief-pane img').exists();
    await click(button('Relief'));
    assert.strictEqual(currentURL(), '/?relief=false');
    assert.dom('.leaflet-relief-pane img').doesNotExist();
    await click(button('Relief'));
    assert.strictEqual(currentURL(), '/');
    assert.dom('.leaflet-relief-pane img').exists();
  });

  test('city names: the 10 biggest per country, the big ones, or none', async function (assert) {
    const places = () => findAll('.leaflet-labels-pane .wt-place').length;
    // Zoomed in on the Alps, past where only capitals are named.
    await visit(`/?view=${ALPS}`);
    const top10 = places();
    assert.ok(top10 > 0, 'the 10 biggest per country show at first');
    await click(button('500k+'));
    assert.strictEqual(currentURL(), `/?cities=big&view=${ALPS}`);
    assert.notStrictEqual(places(), top10, 'a different set of towns');
    assert.dom('.leaflet-labels-pane .wt-place').exists();
    const off = findAll('[aria-label="City names shown"] button').find(
      (b) => b.textContent?.trim() === 'Off',
    )!;
    await click(off);
    assert.strictEqual(currentURL(), `/?cities=off&view=${ALPS}`);
    assert.dom('.leaflet-labels-pane .wt-place').doesNotExist();
  });

  test('zoomed out on the continent, only the capitals are named', async function (assert) {
    await visit('/?view=40~0~60~20');
    const places = findAll('.leaflet-labels-pane .wt-place');
    assert.ok(places.length > 20, 'the capitals');
    assert.true(places.every((p) => p.classList.contains('is-capital')));
  });

  test('rain shows as rainy-day emoji, or as mm dots', async function (assert) {
    await visit('/');
    assert.dom('.wt-legend-emoji').includesText('2+ days');
    await click(button('1mm'));
    assert
      .dom('.wt-legend-emoji')
      .includesText('3+ days', 'steps for 1 mm days');
    assert.dom('.leaflet-rain-pane .leaflet-tile').exists('emoji tiles');
    await click(button('mm'));
    assert.strictEqual(currentURL(), '/?rainMetric=mm&rainThreshold=1');
    assert.dom('.wt-legend-emoji').doesNotExist();
    assert.dom('.wt-legend-dots').includesText('60mm');
    assert.dom('.leaflet-rain-pane .leaflet-tile').doesNotExist();
  });

  test('the day chart marks rainy days with the map’s emoji', async function (assert) {
    const emoji = () =>
      findAll('.wt-rain-emoji').map((e) => e.textContent?.trim());
    // Late autumn in the Alps: a wet start.
    await visit('/?start=2026-11-17');
    const at5 = emoji();
    assert.ok(at5.length > 0, 'some days get one');
    assert.true(at5.every((e) => ['🌦️', '🌧️', '☔'].includes(e)));
    await click(button('1mm'));
    assert.ok(emoji().length >= at5.length, 'more days count as rainy at 1 mm');
    await click(button('10mm'));
    assert.ok(emoji().length <= at5.length, 'fewer at 10 mm');
  });

  test('dates over the night stops: months, weeks or none', async function (assert) {
    const dates = () =>
      findAll('.leaflet-labels-pane .wt-stop-date').map((d) =>
        d.textContent?.trim(),
      );
    const option = (text: string) =>
      findAll('[aria-label="Dates on the route"] button').find(
        (b) => b.textContent?.trim() === text,
      )!;
    const month = (m: number) =>
      new Date(2025, m, 1).toLocaleDateString(undefined, { month: 'short' });
    await visit('/?start=2025-03-28');
    assert.deepEqual(
      dates(),
      [month(3), month(4)],
      'where the rider is on 1 April and 1 May; no mark for March',
    );
    await click(option('Weeks'));
    assert.strictEqual(currentURL(), '/?dates=weeks&start=2025-03-28');
    assert.strictEqual(dates()[0], 'Week 1');
    assert.strictEqual(dates()[1], 'Week 2');
    await click(option('Off'));
    assert.deepEqual(dates(), []);
  });

  test('cancel leaves the route as it was', async function (assert) {
    await visit('/');
    await click(button('Draw a route'));
    await click(button('Cancel'));
    assert.dom('[aria-label="Drawing a route"]').doesNotExist();
    assert.dom('#route-1 option:checked').includesText('Interlaken – Málaga');
  });

  test('the start picker colours each day by the weather at the start', async function (assert) {
    /** The temperature a day of the open calendar shows, from its title. */
    const tempOn = (day: number) => {
      const cell = findAll('.wt-temp-day.has-temp').find(
        (d) =>
          d.textContent?.trim() === String(day) &&
          !d.classList.contains('is-outside'),
      );
      return Number(/(-?\d+)°C/.exec(cell?.getAttribute('title') ?? '')?.[1]);
    };

    await visit('/?start=2026-01-15');
    await click('#start-date');
    assert.ok(tempOn(15) < 10, 'a cold day in January at Interlaken');
    assert
      .dom('.wt-temp-day.has-temp')
      .hasAttribute('style', /background: rgb/);

    await click(`[data-key="2026-01-20"]`);
    assert.true(currentURL().includes('start=2026-01-20'), 'the day is picked');

    await visit('/?start=2026-07-15');
    await click('#start-date');
    assert.ok(tempOn(15) > 18, 'a warm one in July');
  });

  test('the start picker marks today', async function (assert) {
    await visit('/');
    await click('#start-date');
    assert
      .dom(`[data-key="${isoDate()}"] .wt-temp-day`)
      .hasClass('is-today', 'today is marked');
    assert
      .dom('.wt-temp-day.is-today')
      .exists({ count: 1 }, 'and no other day');
  });

  test('the Today button in the start picker starts the trip today', async function (assert) {
    await visit('/?start=2026-01-15');
    await click('#start-date');
    await click(button('Today'));
    assert.false(currentURL().includes('start='), 'today is the default start');
    assert.dom('[data-key]').doesNotExist('the calendar closes');
  });

  test('the chart can be made big and small again', async function (assert) {
    await visit('/');
    const height = () =>
      Number(find('[role="slider"] svg')!.getAttribute('height'));
    const small = height();
    await click(button('Big'));
    assert.ok(height() > small * 1.5, `${height()} over ${small}`);
    await click(button('Small'));
    assert.strictEqual(height(), small);
  });
});
