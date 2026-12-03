import { module, test } from 'qunit';
import { click, currentURL, select, visit } from '@ember/test-helpers';
import {
  setupApplicationTest,
  storeAsApp,
  storedByApp,
} from 'forkcast/tests/helpers';
import { parseView } from 'forkcast/utils/settings';

module('Acceptance | last visit', function (hooks) {
  setupApplicationTest(hooks);

  /** What an earlier visit left in storage. */
  function leftAt(plan: string) {
    storeAsApp('last-plan', plan);
  }

  /** The map's view the URL holds, as [south, west, north, east]. */
  function view() {
    const raw = new URLSearchParams(currentURL().split('?')[1]).get('view');
    return raw === null ? undefined : parseView(raw);
  }

  test('opening Forkcast with nothing in the address picks up the last settings', async function (assert) {
    leftAt('kmPerDay=120&speed=18');
    await visit('/');

    assert.ok(currentURL().includes('kmPerDay=120'), currentURL());
    assert.ok(currentURL().includes('speed=18'), currentURL());
  });

  test('a link with settings opens what it says, and is remembered', async function (assert) {
    leftAt('kmPerDay=120');
    await visit('/?kmPerDay=90');
    assert.notOk(currentURL().includes('kmPerDay=120'), currentURL());
    assert.strictEqual(storedByApp('last-plan'), 'kmPerDay=90');
  });

  test('the last view comes back with the last settings', async function (assert) {
    leftAt('view=46.3~7.8~46.7~8.2');
    await visit('/');
    assert.deepEqual(view(), [46.3, 7.8, 46.7, 8.2]);
  });

  test('picking a route sets the view to it', async function (assert) {
    await visit('/');
    assert.strictEqual(view(), undefined, 'none at first: Europe');
    await select('#route-1', 'ev6');
    const [, w, , e] = view()!;
    assert.true(w < -1, `as far west as the Atlantic: ${w}`);
    assert.true(e > 28, `as far east as the Black Sea: ${e}`);
  });

  test('adding and removing routes fits them all; turning one round leaves it', async function (assert) {
    await visit('/?routeIds=interlaken-malaga');
    await select('#add-route', 'ev15');
    const both = view()!;
    assert.true(both[2] > 51, 'as far north as the Rhine’s mouth');

    await click('[aria-label="Ride Interlaken – Málaga the other way"]');
    assert.deepEqual(view(), both, 'turning round keeps the view');

    await click('[aria-label="Remove EuroVelo 15 – Rhine Cycle Route"]');
    const [south, , north] = view()!;
    assert.true(south > 35, `only Interlaken – Málaga: ${south}°N…`);
    assert.true(north < 48, `…${north}°N`);
  });
});
