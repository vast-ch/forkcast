import Component from '@glimmer/component';
import {
  compassPoint,
  windFrom,
  windSteadiness,
  windToward,
  STEADY,
} from 'forkcast/utils/climate';
import type { TripDay } from 'forkcast/utils/itinerary';
import { isMissing } from 'forkcast/utils/helpers';
import { css } from 'forkcast/utils/format';
import { pushColor } from 'forkcast/utils/layers';

const PUSH_WORDS = {
  against: 'a headwind',
  behind: 'a tailwind',
  side: 'a crosswind',
  varied: 'from a different side every day',
} as const;

/**
 * A riding day's wind as a picture: a rider seen
 * from above heading the day's way and a segment of the rim lit on the side
 * the wind comes from: behind the rider a tailwind, in front a headwind. The
 * words are its title and what a screen reader reads.
 */
export default class RideWind extends Component<{
  Args: { day: TripDay };
  Element: HTMLSpanElement;
}> {
  get kmh() {
    const s = this.args.day.weather.windSpeed;
    return isMissing(s) ? '–' : `${Math.round(s * 3.6)} km/h`;
  }

  get hasRide() {
    return !Number.isNaN(this.args.day.bearing);
  }

  get rideTurn() {
    return `rotate(${this.args.day.bearing} 16 16)`;
  }

  /** A steady enough wind to point at (see windSteadiness). */
  get isSteady() {
    return windSteadiness(this.args.day.weather) >= STEADY;
  }

  /** Green from behind, red against, grey across (see pushColor). */
  get windColor() {
    const { windU, windV } = this.args.day.weather;
    return css(
      'stroke: ',
      pushColor(this.args.day.bearing, windToward(windU, windV)),
    );
  }

  get windTurn() {
    const { windU, windV } = this.args.day.weather;
    return `rotate(${windToward(windU, windV)} 16 16)`;
  }

  get push() {
    return this.args.day.windPush;
  }

  get label() {
    const { day } = this.args;
    if (isMissing(day.weather.windSpeed)) return 'No wind data';
    const parts = [`Wind ${this.kmh}`];
    if (this.isSteady)
      parts.push(`from ${windFrom(day.weather.windU, day.weather.windV)}`);
    if (this.hasRide) parts.push(`riding ${compassPoint(day.bearing)}`);
    const push = this.push && PUSH_WORDS[this.push];
    return push ? `${parts.join(', ')}: ${push}` : parts.join(', ');
  }

  <template>
    <span
      class="wt-ride-wind inline-flex items-center align-middle"
      title={{this.label}}
      ...attributes
    >
      {{#if this.push}}
        {{! A bicycle seen from above, heading the day's way, and over it
            the way the wind blows. }}
        <svg
          class="wt-ride-way -my-2 size-9 flex-none overflow-visible"
          viewBox="0 0 32 32"
          aria-hidden="true"
        >
          {{#if this.hasRide}}
            <g class="wt-bike" transform={{this.rideTurn}}>
              {{! A rider on a bicycle, from above, in the middle of the dial
                  (drawn on 24 units, heading up before it's turned): dark
                  tyres, a navy frame, the handlebar, arms, a pink jersey
                  and a white helmet. }}
              <g transform="translate(16 16) scale(0.85) translate(-12 -12)">
                <path d="M12 8V17" class="stroke-wt-rain" stroke-width="1.6" />
                <rect
                  x="10.5"
                  y="2.8"
                  width="3"
                  height="7"
                  rx="1.5"
                  class="fill-wt-ink"
                />
                <rect
                  x="10.5"
                  y="15"
                  width="3"
                  height="7"
                  rx="1.5"
                  class="fill-wt-ink"
                />
                <path
                  d="M6.8 8.6Q12 7 17.2 8.6"
                  fill="none"
                  class="stroke-wt-muted"
                  stroke-width="1.8"
                  stroke-linecap="round"
                />
                <path
                  d="M8.4 13L7.2 8.9M15.6 13L16.8 8.9"
                  fill="none"
                  class="stroke-wt-skin"
                  stroke-width="1.5"
                  stroke-linecap="round"
                />
                <ellipse
                  cx="12"
                  cy="13.6"
                  rx="4.4"
                  ry="2.3"
                  class="fill-wt-jersey"
                />
                <circle
                  cx="12"
                  cy="11.2"
                  r="1.9"
                  class="fill-white stroke-wt-ink"
                  stroke-width="0.7"
                />
              </g>
            </g>
          {{/if}}
          {{#if this.isSteady}}
            {{! A segment of the rim on the side the wind comes from (the
                south before it's turned the way the wind blows). }}
            <g
              class="wt-wind-way fill-none"
              style={{this.windColor}}
              transform={{this.windTurn}}
              stroke-width="2.6"
              stroke-linecap="round"
            >
              <path d="M12.41 25.87A10.5 10.5 0 0 0 19.59 25.87" />
            </g>
          {{/if}}
        </svg>
      {{/if}}
      <span class="sr-only">{{this.label}}</span>
    </span>
  </template>
}
