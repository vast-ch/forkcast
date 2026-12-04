import { module, test } from 'qunit';
import {
  isPlaceShown,
  pushColor,
  rainEmojiTier,
  rainEmojiTiers,
  windColor,
} from 'forkcast/utils/layers';

module('Unit | Utility | layers', function () {
  test('rainy days a week pick an emoji, none under one', function (assert) {
    assert.strictEqual(rainEmojiTier(0.9, 5), undefined);
    assert.strictEqual(rainEmojiTier(1, 5)?.label, '1–1½');
    assert.strictEqual(rainEmojiTier(1.7, 5)?.label, '1½–2');
    assert.strictEqual(rainEmojiTier(4, 5)?.label, '2+ days');
  });

  test('each rainy-day threshold has steps its rain reaches', function (assert) {
    const labels = (mm: number) => rainEmojiTiers(mm).map((t) => t.label);
    assert.deepEqual(labels(1), ['1–2', '2–3', '3+ days']);
    assert.deepEqual(labels(5), ['1–1½', '1½–2', '2+ days']);
    assert.deepEqual(labels(10), ['1–1½', '1½+ days']);
    assert.strictEqual(rainEmojiTier(0.9, 1), undefined, 'under 1 never shows');
  });

  test('zoomed in, the city setting picks the towns', function (assert) {
    assert.true(isPlaceShown('top10', 7, 60_000, 10, false));
    assert.false(isPlaceShown('top10', 7, 2_000_000, 11, false));
    assert.true(isPlaceShown('big', 7, 600_000, 30, false));
    assert.false(isPlaceShown('big', 7, 400_000, 1, false));
    assert.false(isPlaceShown('off', 7, 600_000, 1, true));
  });

  test('zoomed out, only the capitals', function (assert) {
    assert.false(isPlaceShown('top10', 4.5, 9_000_000, 2, false));
    assert.false(isPlaceShown('big', 4.5, 9_000_000, 2, false));
    assert.true(isPlaceShown('top10', 4.5, 9_000_000, 1, true));
    assert.false(isPlaceShown('off', 4.5, 9_000_000, 1, true));
    assert.true(isPlaceShown('top10', 5, 9_000_000, 2, false));
  });

  test('capitals show with every setting but off', function (assert) {
    // Bern: a capital of about 120,000, not the biggest Swiss town.
    assert.true(isPlaceShown('big', 7, 120_000, 5, true));
    assert.true(isPlaceShown('big', 5.5, 120_000, 5, true));
  });

  test('wind colours: white to purple', function (assert) {
    assert.strictEqual(windColor(10), 'rgb(255, 255, 255)');
    assert.strictEqual(windColor(17.5), 'rgb(216, 147, 255)');
    assert.strictEqual(windColor(25), '#b026ff');
    assert.strictEqual(
      windColor(100),
      '#b026ff',
      'beyond the scale: its last colour',
    );
  });

  test("the wind's colour: green from behind, red against, grey across", function (assert) {
    const green = (pct: number) =>
      `color-mix(in oklab, var(--color-wt-go) ${pct}%, var(--color-wt-across))`;
    const red = (pct: number) =>
      `color-mix(in oklab, var(--color-wt-against) ${pct}%, var(--color-wt-across))`;
    // Riding east (90°); the wind blows toward…
    assert.strictEqual(pushColor(90, 90), green(100), 'east: straight behind');
    assert.strictEqual(pushColor(90, 270), red(100), 'west: straight against');
    assert.strictEqual(pushColor(90, 0), green(0), 'north: across, all grey');
    assert.strictEqual(pushColor(90, 180), green(0), 'south: across, all grey');
    // In between, by how much of the wind pushes along (cos of the angle).
    assert.strictEqual(pushColor(90, 135), green(71), '45° off behind');
    assert.strictEqual(pushColor(90, 30), green(50), '60° off behind');
    assert.strictEqual(pushColor(90, 210), red(50), '60° off against');
    assert.strictEqual(pushColor(90, 315), red(71), '45° off against');
    // Either side of north is the same angle.
    assert.strictEqual(pushColor(350, 10), green(94), 'across north, behind');
    assert.strictEqual(pushColor(10, 190), red(100), 'across north, against');
    assert.strictEqual(
      pushColor(Number.NaN, 90),
      'var(--color-wt-across)',
      'no heading: grey',
    );
  });
});
