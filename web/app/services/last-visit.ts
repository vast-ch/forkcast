import Service, { service } from '@ember/service';
import type RouterService from '@ember/routing/router-service';
import type Owner from '@ember/owner';
import { isText, stored } from 'forkcast/utils/stored';

/**
 * Where you left off, kept in this browser's storage: the planner's settings
 * (the map's view among them, see `view`). Opening Forkcast with nothing in
 * the address picks up from there; a link with settings in it opens what it
 * says.
 */
export default class LastVisitService extends Service {
  @service declare router: RouterService;

  /** The planner's last query string, without the `?`. Every setting is in
   * it, so none needs remembering on its own. */
  @stored('last-plan', isText) plan = '';

  constructor(owner: Owner) {
    super(owner);
    // Every settings change replaces the URL, so this sees each one.
    this.router.on('routeDidChange', () => {
      if (this.router.currentRouteName !== 'index') return;
      const url = this.router.currentURL ?? '';
      const i = url.indexOf('?');
      this.plan = i < 0 ? '' : url.slice(i + 1);
    });
  }

  /** The last visit's settings as a URL, or undefined if there are none. */
  get url(): string | undefined {
    return this.plan ? `/?${this.plan}` : undefined;
  }
}

declare module '@ember/service' {
  interface Registry {
    'last-visit': LastVisitService;
  }
}
