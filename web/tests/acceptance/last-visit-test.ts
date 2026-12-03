import { module, test } from 'qunit';
import { click, currentURL, select, visit } from '@ember/test-helpers';
import {
  isCentredOn,
  setupApplicationTest,
  theMap as map,
  storeAsApp,
  storedByApp,
} from 'forkcast/tests/helpers';

module('Acceptance | last visit', function (hooks) {
  setupApplicationTest(hooks);

  /** What an earlier visit left in storage. */
  function leftAt(plan: string) {
    storeAsApp('last-plan', plan);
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

  test('the map comes back where it was left', async function (assert) {
    leftAt('view=9~46.5~8');
    await visit('/');
    assert.strictEqual(map().getZoom(), 9);
    assert.true(isCentredOn(46.5, 8), 'centred');
  });

  test('picking, adding and removing routes shows them all; turning one round stays put', async function (assert) {
    await visit('/?routeIds=interlaken-malaga');
    const shows = (lat: number, lon: number) =>
      map().getBounds().contains([lat, lon]);

    await select('#route-1', 'ev6');
    assert.true(shows(47.25, -2.0), 'EuroVelo 6 from the Atlantic…');
    assert.true(shows(44.2, 28.4), '…to the Black Sea');

    await select('#add-route', 'ev15');
    assert.true(shows(51.98, 4.12), 'and the Rhine’s mouth');
    const view = currentURL().match(/view=([^&]*)/)![1];

    await click(
      '[aria-label="Ride EuroVelo 6 – Atlantic – Black Sea the other way"]',
    );
    assert.strictEqual(
      currentURL().match(/view=([^&]*)/)![1],
      view,
      'turning round keeps the view',
    );

    await click(
      '[aria-label="Remove EuroVelo 6 – Atlantic – Black Sea (other way)"]',
    );
    assert.false(shows(44.2, 28.4), 'only EuroVelo 15 now');
    assert.true(shows(51.98, 4.12));
  });
});
