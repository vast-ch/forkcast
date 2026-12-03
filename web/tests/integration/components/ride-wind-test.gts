import { module, test } from 'qunit';
import { render } from '@ember/test-helpers';
import { setupRenderingTest } from 'forkcast/tests/helpers';
import RideWind from 'forkcast/components/ride-wind';
import type { TripDay } from 'forkcast/utils/itinerary';

/**
 * A riding day heading `bearing`, with a wind of `speed` m/s whose mean
 * vector blows toward (u, v): the shorter that vector against the speed, the
 * less steady the wind (see windSteadiness).
 */
const day = (
  bearing: number,
  speed: number,
  u: number,
  v: number,
  windPush: TripDay['windPush'],
) =>
  ({
    bearing,
    windPush,
    weather: { windSpeed: speed, windU: u, windV: v },
  }) as unknown as TripDay;

const GREEN = 'var(--color-wt-go)';
const RED = 'var(--color-wt-against)';

/** The wind segment's stroke colour, as the component sets it. */
const stroke = () =>
  document.querySelector('.wt-wind-way')?.getAttribute('style') ?? '';

module('Integration | Component | ride-wind', function (hooks) {
  setupRenderingTest(hooks);

  test('the rider turned the way ridden, the wind on its side', async function (assert) {
    const d = day(90, 5, 4, 0, 'behind');
    await render(<template><RideWind @day={{d}} /></template>);
    assert
      .dom('.wt-ride-wind > :not(.sr-only):not(svg)')
      .doesNotExist('nothing shown but the picture');
    assert.dom('.wt-ride-wind .sr-only').includesText('a tailwind');
    assert
      .dom('.wt-ride-wind')
      .hasAttribute('title', 'Wind 18 km/h, from W, riding E: a tailwind');
    assert.dom('.wt-bike').hasAttribute('transform', 'rotate(90 16 16)');
    assert.dom('.wt-wind-way').hasAttribute('transform', 'rotate(90 16 16)');
  });

  test('straight from behind: all green', async function (assert) {
    const d = day(90, 5, 4, 0, 'behind');
    await render(<template><RideWind @day={{d}} /></template>);
    assert.strictEqual(
      stroke(),
      `stroke: color-mix(in oklab, ${GREEN} 100%, var(--color-wt-across))`,
    );
  });

  test('straight against: all red', async function (assert) {
    const d = day(90, 5, -4, 0, 'against');
    await render(<template><RideWind @day={{d}} /></template>);
    assert.strictEqual(
      stroke(),
      `stroke: color-mix(in oklab, ${RED} 100%, var(--color-wt-across))`,
    );
  });

  test('straight across: grey, from either side', async function (assert) {
    const fromSouth = day(90, 5, 0, 4, 'side');
    await render(<template><RideWind @day={{fromSouth}} /></template>);
    assert.ok(stroke().includes(' 0%,'), stroke());
    const fromNorth = day(90, 5, 0, -4, 'side');
    await render(<template><RideWind @day={{fromNorth}} /></template>);
    assert.ok(stroke().includes(' 0%,'), stroke());
  });

  test('in between: blended by the angle', async function (assert) {
    // Riding east, the wind blowing south-east: 45° off a tailwind.
    const behind = day(90, 5, 3, -3, 'behind');
    await render(<template><RideWind @day={{behind}} /></template>);
    assert.ok(stroke().includes(`${GREEN} 71%`), stroke());
    // Blowing north-west: 45° off a headwind.
    const against = day(90, 5, -3, 3, 'against');
    await render(<template><RideWind @day={{against}} /></template>);
    assert.ok(stroke().includes(`${RED} 71%`), stroke());
  });

  test('from behind but not steady enough to count as a tailwind: still green', async function (assert) {
    // Riding west, the wind blowing west: its mean vector is under 40% of
    // the speed's push along the ride, so the words call it a crosswind, but
    // it comes from straight behind.
    const d = day(270, 5, -2.1, 0, 'side');
    await render(<template><RideWind @day={{d}} /></template>);
    assert.strictEqual(
      stroke(),
      `stroke: color-mix(in oklab, ${GREEN} 100%, var(--color-wt-across))`,
    );
  });

  test('a wind from a different side every day: no segment', async function (assert) {
    const d = day(90, 5, 0.5, 0, 'varied');
    await render(<template><RideWind @day={{d}} /></template>);
    assert.dom('.wt-bike').exists('the rider');
    assert.dom('.wt-wind-way').doesNotExist();
  });
});
