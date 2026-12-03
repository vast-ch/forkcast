import { LAST_WEEK, weekOfDate } from './weeks';
import {
  CLIMATES,
  RAIN_THRESHOLDS,
  type ClimateId,
  type RainThreshold,
} from './climate';
import type { Milestones } from './itinerary';
import type {
  CityLimit,
  RainMetric,
  TempMetric,
} from 'forkcast/services/planner';

// Every setting lives in the URL query string, so a bookmark or reload restores
// it. Ember leaves a parameter out of the URL while it has its default value.

/** A date (today by default) as an ISO date, yyyy-mm-dd, in local time. */
export function isoDate(date = new Date()): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`;
}

export const DEFAULTS = {
  /** Which climate: the average of the last 15, 10 or 5 years, or an El Niño or La Niña year */
  climate: 'last15' as ClimateId,
  /** Quarter-month shown on the map, 0–47 (see utils/weeks.ts); the current one by default */
  week: weekOfDate(new Date()),
  /** Temperature shown: high or low */
  tempMetric: 'high' as TempMetric,
  /** Show the temperature colours */
  showTemp: true,
  /** Show the rain */
  showRain: true,
  /** Show the prevailing wind as arrows */
  showWind: false,
  /** Map details: country outlines, relief shading, rivers and lakes, the other routes */
  borders: true,
  relief: true,
  water: true,
  routes: true,
  /** City names: the 10 biggest per country, every town over 500,000, or none */
  cities: 'top10' as CityLimit,
  /** Dates over the night stops: where each month or week of the trip begins, or none */
  dates: 'months' as Milestones,
  /** Rain on the map: rainy days as emoji, or mm as dots */
  rainMetric: 'days' as RainMetric,
  /** mm of rain from which a day counts as rainy */
  rainThreshold: 5 as RainThreshold,
  /**
   * The selected routes, up to 3 to compare, separated by `~`: each a preset's
   * id or one of your routes' UUID, with a `!` before it when ridden the other
   * way (`ev15~!ev6`); '' means the default (the first preset). See `rideList`.
   */
  routeIds: '',
  /**
   * Where the map opens: the picked routes' extent, south~west~north~east in
   * degrees, written whenever the routes picked change (and only then, not
   * on every pan); '' means Europe.
   */
  view: '',
  /** First day of the trip; today by default */
  start: isoDate(),
  kmPerDay: 80,
  /** Average riding speed, km/h, for each day's time in the saddle */
  speed: 21,
  rideDays: 5,
  restDays: 1,
  /** Highlighted trip day, 0 for none */
  highlightedDay: 0,
};

export type SettingKey = keyof typeof DEFAULTS;

/** Allowed values of the numeric trip settings, for the URL and the inputs alike. */
export const LIMITS = {
  kmPerDay: { min: 5, max: 400, step: 5, isInteger: false },
  speed: { min: 5, max: 50, step: 0.5, isInteger: false },
  rideDays: { min: 1, max: 60, step: 1, isInteger: true },
  restDays: { min: 0, max: 30, step: 1, isInteger: true },
} as const;
export type LimitedKey = keyof typeof LIMITS;

export function inLimits(key: LimitedKey, v: number): boolean {
  const l = LIMITS[key];
  return (
    Number.isFinite(v) &&
    v >= l.min &&
    v <= l.max &&
    (!l.isInteger || Number.isInteger(v))
  );
}

/** The `view` setting's extent as [south, west, north, east], or undefined if it isn't one. */
export function parseView(
  v: string,
): [number, number, number, number] | undefined {
  const parts = v.split('~').map(Number);
  if (parts.length !== 4 || parts.some((x) => !Number.isFinite(x)))
    return undefined;
  const [s, w, n, e] = parts as [number, number, number, number];
  const fits =
    Math.abs(s) <= 90 &&
    Math.abs(n) <= 90 &&
    s <= n &&
    Math.abs(w) <= 180 &&
    Math.abs(e) <= 180 &&
    w <= e;
  return fits ? [s, w, n, e] : undefined;
}

/** A date as the date input and the URL hold it: yyyy-mm-dd. */
export const isIsoDate = (v: string): boolean => /^\d{4}-\d{2}-\d{2}$/.test(v);
export const SETTING_KEYS = Object.keys(DEFAULTS) as SettingKey[];

// What the URL holds is checked when read: anything a parser rejects
// (undefined) reads as the setting's default.

type Parse<T> = (v: unknown) => T | undefined;
const oneOf =
  <T>(values: readonly T[]): Parse<T> =>
  (v) =>
    values.find((x) => x === v);
const isBoolean: Parse<boolean> = (v) =>
  typeof v === 'boolean' ? v : undefined;
/** Route ids, each with an optional `!`, separated by `~` (see `routeIds`). */
const isRouteList: Parse<string> = (v) =>
  typeof v === 'string' && /^(!?[\w-]+(~!?[\w-]+)*)?$/.test(v) ? v : undefined;
const isWholeIn =
  (min: number, max: number): Parse<number> =>
  (v) =>
    Number.isInteger(v) && (v as number) >= min && (v as number) <= max
      ? (v as number)
      : undefined;
const inRange =
  (key: LimitedKey): Parse<number> =>
  (v) =>
    typeof v === 'number' && inLimits(key, v) ? v : undefined;

export const PARSE: { [K in SettingKey]: Parse<(typeof DEFAULTS)[K]> } = {
  climate: oneOf(CLIMATES),
  week: isWholeIn(0, LAST_WEEK),
  tempMetric: oneOf(['high', 'low'] as const),
  showTemp: isBoolean,
  showRain: isBoolean,
  showWind: isBoolean,
  borders: isBoolean,
  relief: isBoolean,
  water: isBoolean,
  routes: isBoolean,
  cities: oneOf(['top10', 'big', 'off'] as const),
  dates: oneOf(['months', 'weeks', 'off'] as const),
  rainMetric: oneOf(['days', 'mm'] as const),
  rainThreshold: oneOf(RAIN_THRESHOLDS),
  routeIds: isRouteList,
  view: (v) =>
    typeof v === 'string' && (v === '' || parseView(v)) ? v : undefined,
  start: (v) => (typeof v === 'string' && isIsoDate(v) ? v : undefined),
  kmPerDay: inRange('kmPerDay'),
  speed: inRange('speed'),
  rideDays: inRange('rideDays'),
  restDays: inRange('restDays'),
  highlightedDay: isWholeIn(0, Infinity),
};
