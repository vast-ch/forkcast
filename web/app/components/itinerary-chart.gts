import Component from '@glimmer/component';
import { service } from '@ember/service';
import { on } from '@ember/modifier';
import { fn } from '@ember/helper';
import { modifier } from 'ember-modifier';
import type PlannerService from 'forkcast/services/planner';
import type { ChartSize, Ride } from 'forkcast/services/planner';
import type { Trip, TripDay } from 'forkcast/utils/itinerary';
import { tempSwatch, usualRange } from 'forkcast/utils/climate';
import { rainEmojiTier } from 'forkcast/utils/layers';
import RideWind from 'forkcast/components/ride-wind';
import TempPill from 'forkcast/components/temp-pill';
import ArrowsDownUp from 'ember-phosphor-icons/components/ph-arrows-down-up';
import ArrowsInSimple from 'ember-phosphor-icons/components/ph-arrows-in-simple';
import ArrowsOutSimple from 'ember-phosphor-icons/components/ph-arrows-out-simple';
import { SegmentedControl } from 'frontile/buttons';
import { SimpleTable } from 'frontile/collections';
import {
  css,
  fmtDate,
  fmtDaylight,
  fmtDayTitle,
  fmtRideWind,
  fmtMm,
  fmtMonth,
  fmtPct,
  fmtTemp,
  fmtUsual,
  fmtUsualTitle,
} from 'forkcast/utils/format';
import { focusRing, title as titleClass } from 'forkcast/utils/classes';

const COL = 18; // px per day
const NUM_Y = 10; // baseline of the day numbers
const HEAD = 16; // the row of day numbers, over every route's band
const LEFT = 42; // room for the axis labels (-10°C)

/**
 * Where one route's rows lie, the same for every route, one under the other:
 * its 🔦 row, its rain emoji row, then its temperature band. All of them on
 * one temperature scale, so their bars compare. The day's rain shows as the
 * map's emoji: its chance is in the table above the chart.
 */
interface Band {
  top: number;
  /** Baseline of the 🔦 row */
  lightsY: number;
  /** Baseline of the rain emoji row */
  emojiY: number;
  tempTop: number;
  tempH: number;
  bottom: number;
  /** Degrees between the temperature lines */
  step: number;
}

/** Route `i`'s band, the bars `scale` times their usual height. */
const band = (i: number, scale: number): Band => {
  const tempH = 80 * scale;
  const height = 34 + tempH + 6;
  const top = HEAD + i * height;
  return {
    top,
    lightsY: top + 11,
    emojiY: top + 25,
    tempTop: top + 34,
    tempH,
    bottom: top + height,
    // Lines every 5° once there's room for them.
    step: tempH >= 150 ? 5 : 10,
  };
};

/** How much taller the bars are drawn when the chart is big. */
const BIG = 2.5;

// Columns: 0 is the "before the trip" parking column, 1 … N are the days
// (day n in column n), N + 1 is "after the trip".

/** Left edge of column `c`. */
const colX = (c: number) => LEFT + c * COL;

/** Day numbers past 99 are too wide for a column each: from day 100 on,
 * only every fifth is written, and the selected day. */
const isNumbered = (n: number, selected: number | undefined) =>
  n < 100 || n % 5 === 0 || n === selected;

/** SVG transform that turns text at (x, y) to read upwards. */
const upright = (x: number, y: number) => `rotate(-90 ${x} ${y})`;

/** Keeps the selected column in view however it was picked (chart, map, week slider). */
const scrollToColumn = modifier<{
  Element: HTMLElement;
  Args: { Positional: [number | undefined] };
}>((el, [c]) => {
  if (c === undefined) return;
  const x = colX(c);
  if (x < el.scrollLeft + LEFT) el.scrollLeft = x - LEFT;
  else if (x + COL > el.scrollLeft + el.clientWidth)
    el.scrollLeft = x + COL - el.clientWidth + 8;
});

/** The day a key moves to from day `now` (1-based) of `last`. */
const KEY_STEPS: Record<string, (now: number, last: number) => number> = {
  ArrowRight: (now) => now + 1,
  ArrowUp: (now) => now + 1,
  ArrowLeft: (now) => now - 1,
  ArrowDown: (now) => now - 1,
  Home: () => 1,
  End: (_, last) => last,
};

/** A day's column: what picks it, across every route's band. */
interface Column {
  day: TripDay;
  x: number;
  isHighlighted: boolean;
  /** Its day number, written over it; none for most days past 100 */
  label?: number;
  /** The column is today's date (a trip that has started). */
  isToday: boolean;
  /** Set on the first day of a month after the trip's first: its name, for the line before it */
  monthStart?: string;
}

interface Bar {
  day: TripDay;
  x: number;
  barX: number;
  /** The bar's middle, where the usual-range line runs */
  midX: number;
  yHigh: number;
  barH: number;
  /** The thin line through the bar: from the usual highest high to the usual lowest low (8 in 10), if known */
  usualY?: number;
  usualEnd?: number;
  color: string;
  /** The map's rain emoji for the day's rainy days a week, if any */
  rainEmoji?: string;
  isHighlighted: boolean;
}

/** One route's band: its bars, its scale's lines and where it ends. */
interface Row {
  key: string;
  label: string;
  color: string;
  band: Band;
  bars: Bar[];
  gridLines: { label: string; y: number; isZero: boolean }[];
}

/** A day's usual extremes, 8 days in 10: the warmest high and coldest low (NaN if unknown). */
function usual(day: TripDay): [number, number] {
  return [
    usualRange(day.weather.high, day.weather.highSpread)[1],
    usualRange(day.nightLow, day.nightLowSpread)[0],
  ];
}

/** What a route does on a day, beyond what's the same on every route (the
 * km per day, and so the riding time): its climbing, a rest day, or 🏁 once
 * it has arrived. */
function riding(d: TripDay | undefined): string {
  if (!d) return '🏁';
  if (d.isRest) return 'Rest day';
  return d.climb !== null ? `${Math.round(d.climb)}m` : '–';
}

export default class ItineraryChart extends Component<{
  Args: { rows: { ride: Ride; trip: Trip }[] };
  Element: HTMLDivElement;
}> {
  @service declare planner: PlannerService;

  /** The selected day's table: Frontile's, sitting on the panel, its rows
   * close together and all the same height, values to the right. */
  dayClasses = {
    wrapper: 'rounded-none bg-transparent',
    thead: 'bg-transparent',
  };
  dayColumn =
    'h-auto px-2 py-1 text-right align-bottom leading-tight font-normal text-wt-muted';
  dayCell = 'px-2 py-0.5 text-right whitespace-nowrap text-wt-ink';
  routeColumn =
    'h-auto px-2 py-1 text-left align-bottom leading-tight font-normal text-wt-muted';
  routeCell = 'px-2 py-0.5 text-left whitespace-nowrap text-wt-ink';

  /** The days of the longest trip: any route's day n is in column n. */
  get days(): TripDay[] {
    let days: TripDay[] = [];
    for (const { trip } of this.args.rows)
      if (trip.days.length > days.length) days = trip.days;
    return days;
  }

  /** One temperature scale for every route, so their bars compare. */
  get range(): [number, number] {
    let lo = Infinity;
    let hi = -Infinity;
    // Each value on its own: a day can have its high but not its night's low
    // (a stop in a square still loading, or over the sea), and one NaN in
    // Math.min would turn the whole range into NaN.
    const take = (t: number, side: 'lo' | 'hi') => {
      if (Number.isNaN(t)) return;
      if (side === 'lo') lo = Math.min(lo, t);
      else hi = Math.max(hi, t);
    };
    for (const { trip } of this.args.rows) {
      for (const d of trip.days) {
        if (Number.isNaN(d.weather.high)) continue;
        const [warm, cold] = usual(d);
        take(d.weather.low, 'lo');
        take(d.nightLow, 'lo');
        take(cold, 'lo');
        take(d.weather.high, 'hi');
        take(warm, 'hi');
      }
    }
    if (!Number.isFinite(lo)) return [0, 20];
    return [Math.floor(lo / 5) * 5, Math.ceil(hi / 5) * 5];
  }

  y = (band: Band, t: number) => {
    const [lo, hi] = this.range;
    return band.tempTop + ((hi - t) / (hi - lo || 1)) * band.tempH;
  };

  get bands(): Band[] {
    const scale = this.planner.chartSize === 'big' ? BIG : 1;
    return this.args.rows.map((_, i) => band(i, scale));
  }

  get width() {
    return colX(this.days.length + 2) + 8;
  }

  /** The selected column: a day, or a parking column when the map's week is
   * outside the trip. */
  get column(): number | undefined {
    const off = this.planner.offTrip;
    if (off) return off === 'before' ? 0 : this.days.length + 1;
    return this.planner.highlightedDay || undefined;
  }

  /** The parking columns at both ends, for a week before or after the trip. */
  get parking() {
    const y = this.height / 2;
    return (['before', 'after'] as const).map((side) => {
      const x = colX(side === 'before' ? 0 : this.days.length + 1);
      const cx = x + COL / 2;
      return {
        x,
        cx,
        y,
        label: side === 'before' ? 'Before' : 'After',
        transform: upright(cx, y),
        isActive: this.planner.offTrip === side,
      };
    });
  }

  /** Shown above the chart when the map's week is outside the trip. */
  get offTripNote() {
    const off = this.planner.offTrip;
    if (!off) return '';
    const first = fmtDate(this.days[0]!.date);
    const last = fmtDate(this.days[this.days.length - 1]!.date);
    return off === 'before'
      ? `Before the trip, which starts on ${first}`
      : `After the trip, which ends on ${last}`;
  }

  get height() {
    return this.bands[this.bands.length - 1]!.bottom;
  }

  /** Month names start at the foot of the first temperature band and read upwards. */
  get months() {
    const band = this.bands[0]!;
    const y = band.tempTop + band.tempH;
    return this.columns
      .filter((c) => c.monthStart)
      .map((c) => ({
        name: c.monthStart,
        x: c.x,
        y,
        transform: upright(c.x, y),
      }));
  }

  get columns(): Column[] {
    const today = new Date().toDateString();
    return this.days.map((day, i) => {
      const prev = this.days[i - 1];
      return {
        day,
        x: colX(day.n),
        isHighlighted: this.planner.highlightedDay === day.n,
        label: isNumbered(day.n, this.planner.highlightedDay)
          ? day.n
          : undefined,
        isToday: day.date.toDateString() === today,
        monthStart:
          prev !== undefined && prev.date.getMonth() !== day.date.getMonth()
            ? fmtMonth(day.date)
            : undefined,
      };
    });
  }

  /** Horizontal lines with their axis labels, every `band.step` degrees. */
  gridLines(band: Band) {
    const [lo, hi] = this.range;
    const out = [];
    for (
      let t = Math.ceil(lo / band.step) * band.step;
      t <= hi;
      t += band.step
    ) {
      out.push({ label: `${t}°C`, y: this.y(band, t), isZero: t === 0 });
    }
    return out;
  }

  get rows(): Row[] {
    return this.args.rows.map(({ ride, trip }, i) => {
      const band = this.bands[i]!;
      return {
        key: ride.key,
        label: ride.label,
        color: ride.color,
        band,
        gridLines: this.gridLines(band),
        bars: trip.days.map((day) => this.bar(band, day)),
      };
    });
  }

  bar(band: Band, day: TripDay): Bar {
    const noData = Number.isNaN(day.weather.high);
    const high = noData ? 0 : day.weather.high;
    // The night's low can be missing where the day's isn't (see range).
    const low = noData
      ? 0
      : Number.isNaN(day.nightLow)
        ? day.weather.low
        : Math.min(day.weather.low, day.nightLow);
    const [warm, cold] = usual(day);
    const range =
      noData || Number.isNaN(warm) || Number.isNaN(cold)
        ? {}
        : { usualY: this.y(band, warm), usualEnd: this.y(band, cold) };
    // The day's chance as rainy days a week, so it reads like the map.
    const tier = noData
      ? undefined
      : rainEmojiTier(day.weather.rainChance * 7, this.planner.rainThreshold);
    return {
      ...range,
      day,
      x: colX(day.n),
      barX: colX(day.n) + 3,
      midX: colX(day.n) + 3 + this.barW / 2,
      yHigh: this.y(band, high),
      barH: Math.max(2, this.y(band, low) - this.y(band, high)),
      color: tempSwatch(day.weather.high, 'var(--color-wt-muted)'),
      rainEmoji: tier?.emoji,
      isHighlighted: this.planner.highlightedDay === day.n,
    };
  }

  /** The selected day, of the longest trip (the same date on every route). */
  get selectedDay() {
    const n = this.planner.highlightedDay;
    return this.days.find((d) => d.n === n);
  }

  get detailTitle() {
    return this.selectedDay ? fmtDayTitle(this.selectedDay) : '';
  }

  /** The selected day on each route, a row each, in the chart's order. */
  get comparison() {
    const n = this.planner.highlightedDay;
    if (!this.selectedDay) return [];
    return this.args.rows.map(({ ride, trip }) => {
      const day = trip.days.find((d) => d.n === n);
      return {
        key: ride.key,
        label: ride.label,
        name: ride.name,
        isReversed: ride.isReversed,
        swatch: css('background: ', ride.color),
        riding: riding(day),
        day,
      };
    });
  }

  get todayHeight() {
    return this.height - 1.5;
  }

  select = (day: TripDay) => this.planner.highlightDay(day);

  /** A double click on a column: the map zooms to that day's stretch of the
   * route whose band was clicked (the first, above the bands). */
  zoom = (day: TripDay, event: MouseEvent) => {
    const svg = (event.currentTarget as SVGElement).ownerSVGElement;
    if (!svg) return;
    // In the chart's own units, whatever scale it's drawn at.
    const toChart = svg.getScreenCTM()?.inverse();
    if (!toChart) return;
    const { y } = new DOMPoint(event.clientX, event.clientY).matrixTransform(
      toChart,
    );
    const i = Math.max(
      0,
      this.bands.findLastIndex((b) => y >= b.top),
    );
    const row = this.args.rows[i];
    const own = row?.trip.days[day.n - 1];
    if (row?.ride.route && own) this.planner.zoomToDay(row.ride.route, own);
  };

  /** A column's background: the selected day, else a rest day's shading, else
   * a tint on hover. */
  hitClass = (c: Column) =>
    c.isHighlighted
      ? 'fill-wt-pick-wash'
      : c.day.isRest
        ? 'fill-wt-ink/4'
        : 'fill-transparent group-hover:fill-wt-accent/8';

  /** What a screen reader says for the selected day. */
  get valueText() {
    if (this.offTripNote)
      return `${this.planner.weekSlot.label}: ${this.offTripNote}`;
    if (!this.comparison.length) return 'No day selected';
    const each = this.comparison.map(({ label, riding, day }) => {
      if (!day) return `${label}: arrived`;
      const w = day.weather;
      return `${label}: ${day.isRest ? riding : `climbing ${riding}`}, low ${fmtTemp(day.nightLow)} ${fmtUsual(day.nightLow, day.nightLowSpread)}, high ${fmtTemp(w.high)} ${fmtUsual(w.high, w.highSpread)}, rainy day chance ${fmtPct(w.rainChance)}, ${fmtMm(w.wetDayMm)} when it rains${day.isRest ? '' : `, wind ${fmtRideWind(w.windSpeed, day.windPush)}`}, daylight ${fmtDaylight(day.daylight)}`;
    });
    return `${this.detailTitle}; ${each.join('; ')}`;
  }

  /** Arrow keys step through the days (Home and End jump to the ends). */
  onKey = (e: KeyboardEvent) => {
    const days = this.days;
    const step = KEY_STEPS[e.key];
    if (!step) return;
    e.preventDefault();
    // From a parking column, the first step goes to the nearest day.
    const n = step(this.column ?? 0, days.length);
    const day = days[Math.min(days.length, Math.max(1, n)) - 1];
    if (day) this.planner.highlightDay(day);
  };

  half = COL / 2;
  barW = COL - 6;
  colW = COL;
  left = LEFT;
  numY = NUM_Y;
  /** Right edge of the axis labels. */
  axisX = LEFT - 6;
  setChartSize = (size: ChartSize) => {
    this.planner.chartSize = size;
  };

  /** A route's colour stripe down its band. */
  stripeY = (b: Band) => b.top + 4;
  stripeHeight = (b: Band) => b.tempTop + b.tempH - b.top - 4;

  <template>
    <div class="flex min-h-0 flex-col gap-2" ...attributes>
      {{! The day (or the week off the trip) on the left, the chart's size
          buttons on the right of the same line; the day's table under them,
          the panel's whole width. }}
      <div class="flex min-h-8 items-center justify-between gap-3">
        <p class="{{titleClass}} min-w-0" aria-hidden="true">{{#if
            this.comparison.length
          }}{{this.detailTitle}}{{else if
            this.offTripNote
          }}{{this.planner.weekSlot.label}}{{/if}}</p>
        {{! The chart's height: the bars as they are, or `BIG` times as tall (the
          panel grows, the map gives way). }}
        <SegmentedControl
          @value={{this.planner.chartSize}}
          @onChange={{this.setChartSize}}
          @size="sm"
          class="wt-chart-size flex-none"
          aria-label="Chart size"
          as |Ctl|
        >
          <Ctl.Item @value="small" title="Small chart"><ArrowsInSimple
              class="size-4"
              aria-hidden="true"
            /><span class="sr-only">Small</span></Ctl.Item>
          <Ctl.Item @value="big" title="Big chart"><ArrowsOutSimple
              class="size-4"
              aria-hidden="true"
            /><span class="sr-only">Big</span></Ctl.Item>
        </SegmentedControl>
      </div>
      {{#if this.comparison.length}}
        {{! The selected day on each route, a row each, in the chart's order. }}
        {{! Fixed widths, each wide enough for its column's longest value,
            so the columns stay put from day to day; the route takes the
            rest. }}
        <SimpleTable
          class="wt-compare min-w-[48rem] text-[0.8rem] tabular-nums"
          aria-hidden="true"
          @size="sm"
          @layout="fixed"
          @classes={{this.dayClasses}}
          as |t|
        >
          <t.Header>
            <t.Column @class={{this.routeColumn}}>Route</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[4.5rem]">Climbing</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[4.5rem]">Low</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[4.5rem]">High</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[4.5rem]">Rainy day</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[4rem]">Rain</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[4.5rem]">Wind</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[5rem]">Directions</t.Column>
            <t.Column @class="{{this.dayColumn}} w-[8.5rem]">Daylight</t.Column>
          </t.Header>
          <t.Body>
            {{#each this.comparison key="key" as |c|}}
              <t.Row @class="h-8">
                <t.Cell @class={{this.routeCell}}>
                  <span class="flex items-center gap-1.5"><span
                      class="h-3 w-[0.35rem] flex-none rounded-xs"
                      style={{c.swatch}}
                    ></span><span class="truncate">{{c.name}}{{#if
                        c.isReversed
                      }}
                        <ArrowsDownUp
                          class="inline size-3.5 align-[-0.15em]"
                          aria-hidden="true"
                        /><span class="sr-only">
                          (other way)</span>{{/if}}</span></span>
                </t.Cell>
                <t.Cell @class={{this.dayCell}}>{{c.riding}}</t.Cell>
                {{#if c.day}}
                  <t.Cell
                    @class={{this.dayCell}}
                    title={{fmtUsualTitle c.day.nightLow c.day.nightLowSpread}}
                  ><TempPill @t={{c.day.nightLow}} /></t.Cell>
                  <t.Cell
                    @class={{this.dayCell}}
                    title={{fmtUsualTitle
                      c.day.weather.high
                      c.day.weather.highSpread
                    }}
                  ><TempPill @t={{c.day.weather.high}} /></t.Cell>
                  <t.Cell @class={{this.dayCell}}>{{fmtPct
                      c.day.weather.rainChance
                    }}</t.Cell>
                  <t.Cell @class={{this.dayCell}}>{{fmtMm
                      c.day.weather.wetDayMm
                    }}</t.Cell>
                  <t.Cell @class={{this.dayCell}}>{{#if
                      c.day.isRest
                    }}–{{else}}{{fmtRideWind
                        c.day.weather.windSpeed
                      }}{{/if}}</t.Cell>
                  <t.Cell @class={{this.dayCell}}>{{#unless
                      c.day.isRest
                    }}<RideWind @day={{c.day}} />{{/unless}}</t.Cell>
                  <t.Cell @class={{this.dayCell}}>{{fmtDaylight
                      c.day.daylight
                    }}</t.Cell>
                {{else}}
                  <t.Cell /><t.Cell /><t.Cell /><t.Cell /><t.Cell /><t.Cell
                  /><t.Cell />
                {{/if}}
              </t.Row>
            {{/each}}
          </t.Body>
        </SimpleTable>
      {{else if this.offTripNote}}
        <p
          class="text-xs text-wt-muted"
          aria-hidden="true"
        >{{this.offTripNote}}</p>
      {{/if}}
      {{! The chart is the way to pick a day: click a column, or focus it and
          step through the days with the arrow keys. A band per route under one
          row of day numbers, scrolling together. }}
      {{! A slider's content is presentational by definition; the drawing is
          aria-hidden and the selected day is read out as the value. }}
      {{! template-lint-disable require-presentational-children }}
      <div
        class="flex overflow-x-auto overflow-y-hidden [scrollbar-width:thin]
          {{focusRing}}"
        role="slider"
        tabindex="0"
        aria-label="Day of the trip (temperatures and rain for each day)"
        aria-valuemin="1"
        aria-valuemax={{this.days.length}}
        aria-valuenow={{if
          this.planner.highlightedDay
          this.planner.highlightedDay
        }}
        aria-valuetext={{this.valueText}}
        {{on "keydown" this.onKey}}
        {{scrollToColumn this.column}}
      >
        {{! The temperature scale and each route's colour stay at the left
            edge while the days scroll under them. }}
        <svg
          width={{this.left}}
          height={{this.height}}
          aria-hidden="true"
          class="sticky left-0 z-10 flex-none bg-wt-paper fill-wt-muted font-data text-[10px]"
        >
          {{#each this.rows as |r|}}
            {{#each r.gridLines as |g|}}
              <text
                x={{this.axisX}}
                y={{g.y}}
                dy="3.5"
                text-anchor="end"
              >{{g.label}}</text>
            {{/each}}
            {{! The route's colour down the left edge, as on the map. }}
            <rect
              class="wt-band"
              x="0"
              y={{this.stripeY r.band}}
              width="4"
              height={{this.stripeHeight r.band}}
              rx="2"
              style={{css "fill: " r.color}}
            />
          {{/each}}
        </svg>
        {{! The days, drawn from the same left edge, under the scale. }}
        <svg
          width={{this.width}}
          height={{this.height}}
          aria-hidden="true"
          class="flex-none fill-wt-muted font-data text-[9px]"
          style={{css "margin-left: -" this.left "px"}}
        >
          {{! Its labels are small and muted, in the data font, unless they say
              otherwise. }}
          {{#each this.rows as |r|}}
            {{#each r.gridLines as |g|}}
              <line
                x1={{this.left}}
                x2={{this.width}}
                y1={{g.y}}
                y2={{g.y}}
                class={{if
                  g.isZero
                  "stroke-wt-rule [stroke-dasharray:3_3]"
                  "stroke-wt-line"
                }}
              />
            {{/each}}
          {{/each}}
          {{! The parking columns at both ends: where the map's week is when it
              lies before or after the trip. }}
          {{#each this.parking as |p|}}
            <g>
              <rect
                x={{p.x}}
                y="0"
                width={{this.colW}}
                height={{this.height}}
                class="[stroke-dasharray:3_3]
                  {{if
                    p.isActive
                    'fill-wt-pick-wash stroke-wt-pick'
                    'fill-transparent stroke-wt-line'
                  }}"
              />
              <text
                x={{p.cx}}
                y={{p.y}}
                transform={{p.transform}}
                text-anchor="middle"
                dominant-baseline="central"
                class={{if p.isActive "fill-wt-pick font-semibold"}}
              >{{p.label}}</text>
            </g>
          {{/each}}
          {{#each this.columns key="x" as |c|}}
            {{! Clicking a column picks its day on every route; keyboards use
                the slider above. }}
            {{! template-lint-disable no-invalid-interactive }}
            <g
              class="group cursor-pointer select-none"
              aria-hidden="true"
              {{on "click" (fn this.select c.day)}}
              {{on "dblclick" (fn this.zoom c.day)}}
            >
              <rect
                x={{c.x}}
                y="0"
                width={{this.colW}}
                height={{this.height}}
                class={{this.hitClass c}}
              />
              {{! Today, outlined in the blue of the date picker's Today
                  button. }}
              {{#if c.isToday}}
                <rect
                  x={{c.x}}
                  y="0.75"
                  width={{this.colW}}
                  height={{this.todayHeight}}
                  rx="3"
                  class="wt-today fill-none stroke-primary"
                  stroke-width="1.5"
                >
                  <title>Today</title>
                </rect>
              {{/if}}
              {{#if c.monthStart}}
                <line
                  x1={{c.x}}
                  x2={{c.x}}
                  y1="4"
                  y2={{this.height}}
                  class="stroke-wt-rule"
                />
              {{/if}}
              <text
                x={{c.x}}
                dx={{this.half}}
                y={{this.numY}}
                text-anchor="middle"
                class={{if c.isHighlighted "fill-wt-pick font-semibold"}}
              >{{c.label}}</text>
            </g>
          {{/each}}
          {{! Each route's bars over the columns; clicks go through to them. }}
          {{#each this.rows key="key" as |r|}}
            <g class="pointer-events-none">
              {{#each r.bars as |b|}}
                {{#if b.day.needsLights}}
                  <text
                    x={{b.x}}
                    dx={{this.half}}
                    y={{r.band.lightsY}}
                    text-anchor="middle"
                    class="text-[10px]"
                  >🔦</text>
                {{/if}}
                {{! In the body font: the data font's fallback draws ☔ as a
                    plain glyph. }}
                {{#if b.rainEmoji}}
                  <text
                    x={{b.x}}
                    dx={{this.half}}
                    y={{r.band.emojiY}}
                    text-anchor="middle"
                    class="wt-rain-emoji font-body text-[11px]"
                  >{{b.rainEmoji}}</text>
                {{/if}}
                {{#if b.usualEnd}}
                  <line
                    x1={{b.midX}}
                    x2={{b.midX}}
                    y1={{b.usualY}}
                    y2={{b.usualEnd}}
                    class="stroke-wt-muted stroke-1"
                  />
                {{/if}}
                <rect
                  x={{b.barX}}
                  y={{b.yHigh}}
                  width={{this.barW}}
                  height={{b.barH}}
                  class={{if
                    b.isHighlighted
                    "stroke-wt-pick stroke-2"
                    "stroke-black/18 stroke-[0.5]"
                  }}
                  style={{css "fill: " b.color}}
                  rx="2"
                />
              {{/each}}
            </g>
          {{/each}}
          {{! On top of every column, so the next day's bar can't cover them;
              the halo keeps them readable over the bars. }}
          {{#each this.months as |m|}}
            <text
              x={{m.x}}
              y={{m.y}}
              transform={{m.transform}}
              dominant-baseline="central"
              class="pointer-events-none stroke-wt-paper stroke-[3px] [paint-order:stroke]"
            >{{m.name}}</text>
          {{/each}}
        </svg>
      </div>
    </div>
  </template>
}
