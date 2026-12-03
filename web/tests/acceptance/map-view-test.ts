import { module, test } from 'qunit';
import { currentURL, settled, visit } from '@ember/test-helpers';
import {
  isCentredOn,
  setupApplicationTest,
  theMap as map,
} from 'forkcast/tests/helpers';
import { parseView } from 'forkcast/utils/view';

module('Acceptance | map view', function (hooks) {
  setupApplicationTest(hooks);

  /** The map's view the URL holds, as [zoom, lat, lon]; undefined for the
   * default (Europe). */
  function view() {
    const raw = new URLSearchParams(currentURL().split('?')[1]).get('view');
    return raw === null ? undefined : parseView(raw);
  }

  /** Move the map as a rider would: a drag or a zoom ends the same way. */
  async function moveTo(zoom: number, lat: number, lon: number) {
    map().setView([lat, lon], zoom, { animate: false });
    await settled();
  }

  test('with no view in the link, the map opens on Europe', async function (assert) {
    await visit('/?kmPerDay=90');
    assert.strictEqual(map().getZoom(), 4);
    assert.true(isCentredOn(50, 10), 'centred on Europe');
    assert.strictEqual(view(), undefined, 'the default, so not in the link');
  });

  test('a link’s view is where the map opens, exactly', async function (assert) {
    await visit('/?view=9.5~46.5~8');
    assert.strictEqual(map().getZoom(), 9.5);
    assert.true(isCentredOn(46.5, 8), 'centred');
    assert.deepEqual(view(), [9.5, 46.5, 8], 'the link as it was');
  });

  test('moving the map puts its view in the link, and leaves the rest', async function (assert) {
    await visit('/?kmPerDay=90');
    await moveTo(9, 47.37, 8.54);
    assert.deepEqual(view(), [9, 47.37, 8.54]);
    assert.true(currentURL().includes('kmPerDay=90'), currentURL());

    await moveTo(7, 40.42, -3.7);
    assert.deepEqual(view(), [7, 40.42, -3.7], 'and again');
  });

  test('reopening the link puts the map back where it was', async function (assert) {
    await visit('/?kmPerDay=90');
    await moveTo(9.5, 47.37, 8.54);
    const url = currentURL();

    await visit('/help');
    await visit(url);
    assert.strictEqual(map().getZoom(), 9.5);
    assert.true(isCentredOn(47.37, 8.54), 'centred');
    assert.strictEqual(currentURL(), url, 'the link unchanged');
  });

  test('a link’s view changing moves the map there', async function (assert) {
    await visit('/?view=9~46.5~8');
    await visit('/?view=6~40~-3');
    assert.strictEqual(map().getZoom(), 6);
    assert.true(isCentredOn(40, -3), 'centred');
  });
});
