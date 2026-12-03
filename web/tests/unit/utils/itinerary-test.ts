import { module, test } from 'qunit';
import {
  bearingBetween,
  headwindBetween,
  windPush,
  likelyExtreme,
  milestones,
  planTrip,
  rainyDaysRange,
} from 'forkcast/utils/itinerary';
import { withDistances } from 'forkcast/utils/route';
import type { ClimateSource, DayClimate } from 'forkcast/utils/climate';
import { closeTo } from 'forkcast/tests/helpers/close-to';

/** The same weather everywhere, always. */
const climate: ClimateSource = {
  years: [2011, 2025],
  covers: () => true,
  at: (): DayClimate => ({
    high: 20,
    low: 10,
    highSpread: 4,
    lowSpread: 3,
    windSpeed: 2,
    windU: 2, // from the west
    windV: 0,
    rainMm: 1,
    rainChance: 0.25,
    wetDayMm: 4,
    highAltitudeShift: 0,
    lowAltitudeShift: 0,
  }),
};
// A straight route east along 46°N, about 460 km.
const route = (() => {
  const points = withDistances(
    Array.from({ length: 61 }, (_, i) => ({
      lat: 46,
      lon: 6 + i * 0.1,
      ele: 500,
    })),
  );
  return {
    id: 'test',
    name: 'Test',
    group: 'Test',
    color: '#000',
    isPreset: false,
    points,
    km: points[points.length - 1]!.km,
  };
})();
const settings = {
  start: '2026-06-01',
  kmPerDay: 100,
  speed: 20,
  rideDays: 2,
  restDays: 1,
  rainThreshold: 5,
};

/** n days alike, as [mean, spread]. */
const days = (n: number, d: [number, number]): [number, number][] =>
  Array.from({ length: n }, () => d);

module('Unit | Utility | itinerary', function () {
  const trip = planTrip(route, climate, settings);

  test('it rides and rests in the pattern, and never ends on a rest day', function (assert) {
    assert.strictEqual(
      trip.days.map((d) => (d.isRest ? 'R' : 'r')).join(''),
      'rrRrrRr',
    );
    assert.false(trip.days[trip.days.length - 1]!.isRest);
    assert.strictEqual(trip.ridingDays, 5);
    assert.strictEqual(trip.restDays, 2);
  });

  test('it covers the route day by day', function (assert) {
    const riding = trip.days.filter((d) => !d.isRest);
    assert.strictEqual(riding[0]!.fromKm, 0);
    closeTo(assert, riding[riding.length - 1]!.toKm, route.km, 5);
    assert.true(
      riding.every((d, i) => i === 0 || d.fromKm === riding[i - 1]!.toKm),
    );
  });

  test('it gives each riding day its riding time and daylight', function (assert) {
    const day = trip.days[0]!;
    closeTo(assert, day.ridingHours, 100 / 20, 5);
    assert.true(day.daylight > 15, 'June in the Alps');
    assert.false(day.needsLights);
    assert.strictEqual(trip.days[2]!.ridingHours, 0, 'a rest day');
  });

  test('it flags days with more riding than daylight', function (assert) {
    const slow = planTrip(route, climate, {
      ...settings,
      start: '2026-12-21',
      speed: 10,
    });
    assert.true(slow.days[0]!.needsLights);
    assert.true(slow.days.filter((d) => d.isRest).every((d) => !d.needsLights));
  });

  test('it adds up the rain chances into expected rainy days', function (assert) {
    closeTo(assert, trip.rainyDays, 5 * 0.25, 5);
    const [low, high] = trip.rainyDaysRange;
    assert.true(low <= 1, `from ${low}`);
    assert.true(high >= 2, `to ${high}`);
  });

  test('the rainy-day range is wider than for independent days', function (assert) {
    // 30 days at 30%: independent days give 6–12 in 8 trips out of 10.
    const chances = Array<number>(30).fill(0.3);
    const [low, high] = rainyDaysRange(chances, 1);
    assert.true(low <= 5, `1 mm: from ${low}`);
    assert.true(high >= 13, `1 mm: to ${high}`);
    const [low10, high10] = rainyDaysRange(chances, 10);
    assert.true(
      high10 - low10 < high - low,
      `heavy rain clusters less: ${low10}–${high10}`,
    );
  });

  test('the rainy-day range is exact when there is no doubt', function (assert) {
    assert.deepEqual(rainyDaysRange([], 1), [0, 0]);
    assert.deepEqual(rainyDaysRange([0, 0, 0], 1), [0, 0]);
    assert.deepEqual(rainyDaysRange([1, 1], 5), [2, 2]);
    assert.deepEqual(rainyDaysRange([0.5], 1), [0, 1]);
  });

  test('it tags the 1st of each month, rest day or not', function (assert) {
    // Ride, ride, rest from 29 June: 1 July is day 3, a rest day.
    const june = planTrip(route, climate, { ...settings, start: '2026-06-29' });
    const tags = milestones(june, 'months');
    assert.deepEqual(
      tags.map((t) => t.day.n),
      [3],
    );
    assert.true(tags[0]!.day.isRest);
    assert.deepEqual(milestones(june, 'off'), []);
  });

  test('it tags the first day of each week of the trip', function (assert) {
    // Every other day a rest day: 9 days, so weeks 1 and 2.
    const trip = planTrip(route, climate, {
      ...settings,
      rideDays: 1,
      restDays: 1,
    });
    assert.deepEqual(
      milestones(trip, 'weeks').map((t) => [t.day.n, t.label]),
      [
        [1, 'Week 1'],
        [8, 'Week 2'],
      ],
    );
  });

  test('the likely lowest low and highest high: as likely beaten as not, counting spells', function (assert) {
    // One night: its mean. 14 nights of 10 ± 3 °C, as 7 tries: each mild
    // with 0.25^(1/14), 1.315 spreads below the mean.
    closeTo(assert, likelyExtreme([[10, 3]], 'lowest'), 10);
    closeTo(assert, likelyExtreme(days(14, [10, 3]), 'lowest'), 6.06);
    // 10 days of 20 ± 4 °C, as 4 tries: 0.998 spreads above.
    closeTo(assert, likelyExtreme(days(10, [20, 4]), 'highest'), 23.99);
    assert.true(Number.isNaN(likelyExtreme([[10, Number.NaN]], 'lowest')));
    // The trip: 7 nights of 10 ± 3, 5 riding days of 20 ± 4.
    closeTo(
      assert,
      trip.likelyLowest,
      likelyExtreme(days(7, [10, 3]), 'lowest'),
      6,
    );
    assert.true(trip.likelyLowest < 10);
    assert.true(trip.likelyHighest > 20);
  });

  test('how the wind meets the ride: against, behind, across or from all sides', function (assert) {
    assert.strictEqual(windPush(3, 5, 0.9), 'against');
    assert.strictEqual(windPush(-3, 5, 0.9), 'behind');
    assert.strictEqual(windPush(0.5, 5, 0.9), 'side', 'steady, but across');
    assert.strictEqual(
      windPush(0.5, 5, 0.1),
      'varied',
      'from every side in turn',
    );
    assert.strictEqual(windPush(Number.NaN, 5, 0.9), undefined);
  });

  test('the headwind: the wind against the way ridden', function (assert) {
    // East along 46°N with a west wind of 2 m/s: a tailwind, the whole way.
    for (const d of trip.days.filter((x) => !x.isRest)) {
      closeTo(assert, d.headwind, -2);
      assert.strictEqual(d.windPush, 'behind');
    }
    assert.true(
      trip.days.filter((x) => x.isRest).every((x) => Number.isNaN(x.headwind)),
    );
    closeTo(assert, trip.headwind, -2);
    assert.strictEqual(trip.windPush, 'behind');
    // Due north into a north wind (blowing south at 3 m/s): all of it.
    const a = { lat: 46, lon: 7 };
    const b = { lat: 46.9, lon: 7 };
    closeTo(assert, headwindBetween(a, b, 99.5, 0, -3), 3);
    // Twice the distance for the same way (a winding road): half the push.
    closeTo(assert, headwindBetween(a, b, 199, 0, -3), 1.5);
  });

  test('the bearing: which way a day heads', function (assert) {
    const here = { lat: 46, lon: 7 };
    closeTo(assert, bearingBetween(here, { lat: 47, lon: 7 }), 0);
    closeTo(assert, bearingBetween(here, { lat: 46, lon: 8 }), 90);
    closeTo(assert, bearingBetween(here, { lat: 45, lon: 7 }), 180);
    closeTo(assert, bearingBetween(here, { lat: 46, lon: 6 }), 270);
    assert.true(Number.isNaN(bearingBetween(here, here)), 'nowhere to head');
    // The test trip runs east; rest days head nowhere.
    const rides = trip.days.filter((d) => !d.isRest);
    const rests = trip.days.filter((d) => d.isRest);
    for (const d of rides) closeTo(assert, d.bearing, 90);
    assert.true(rests.every((d) => Number.isNaN(d.bearing)));
  });
});
