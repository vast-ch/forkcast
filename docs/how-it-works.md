# How Forkcast works, and why

Forkcast shows what the weather usually does along a bike route, day by day.
This document explains how the app is put together and the reasons behind the
main decisions. How the data is downloaded and built is in
[data/README.md](../data/README.md).

## A static site, no backend

The app is a single-page Ember app served as static files (nginx in the `web`
image). All the work happens in the browser:

- the data is prebuilt by the pipeline in `data/` and shipped as files;
- the climate is looked up and the trip is planned in JavaScript;
- nothing is stored on a server.

**Why:** there is nothing to run, scale or secure, hosting can be any static
host or CDN, and the app keeps working offline once loaded. The price is that
everything a user might look at has to be downloaded, which is why the data is
split into 10° tiles and kept compact.

## No third parties

Every file the app uses comes from its own origin: the code, the data and the
fonts (bundled from Fontsource packages in `web/app/app.ts` rather than loaded
from Google Fonts). There are no analytics, cookies or ads. The hosting
headers enforce it (`web/security-headers.conf` for nginx, `web/public/_headers`
for Netlify; keep the two in step):

- **Content Security Policy:** scripts, styles, images, fonts and requests only
  from `'self'` (plus `data:` images for the map's zoom buttons, drawn as SVG in
  MapLibre's stylesheet, `blob:` for the GPX export, and inline styles, which
  the map and Ember's style bindings use). The climate layers are handed to the
  map as canvases, not `data:` URLs: MapLibre fetches image URLs, and
  `connect-src 'self'` would block them.
  Vite is told not to inline the data files as `data:` URLs
  (`build.assetsInlineLimit` in `web/vite.config.mjs`), since the policy only
  allows fetching from the site.
- **Referrer-Policy: no-referrer** (also a `<meta>` in `index.html`, for hosts
  without headers): the plan is in the URL, and a linked site would otherwise
  receive it.
- **Permissions-Policy: browsing-topics=()**: no interest-based ad topics from
  visits here.

**Why:** a trip plan says where someone will be and when. It should not reach
anyone the rider didn't send it to.

## What gets downloaded, and when

1. **On start:** the code, `routes/index.json` (the preset routes, under 1 kB gzipped), `routes/overview.json` (every preset route simplified to ~1 km, 64 kB), `countries.json` (the world's borders as TopoJSON, 231 kB) and the climate's header (`climate/<climate>.json`: its encoding and which tiles exist, 2 kB). Nothing world-wide: the map stays uncoloured until a square loads. The app opens straight on the planner, on Europe; there is no separate start page.
2. **Along the route, and on a click:** the climate comes in 0.25° tiles (`climate/<climate>/<lat>_<lon>.bin`, 10° squares, 25–40 kB gzipped each, only where there is land). The tiles the route crosses load with it (`want('route', …)`); until they're in, its days have no weather. Every other tile is outlined on the map (the `squares` pane), and a click on one loads it (`AtlasService.pick`); the clicked squares are kept in localStorage (`squares`), so the next visit loads them again. The map draws whichever tiles are loaded, at any zoom. Picking another climate (last 10, 5 or 1 years, El Niño, La Niña) loads the same tiles of it.

A tile holds 41 × 41 cells: its edges' cells are also in its neighbours, so any point in it is interpolated from that tile alone, without seams. `TiledClimate` in `web/app/utils/climate.ts` answers each point from its tile if loaded, else NaN (unknown); the map draws each tile's own square, and rain emoji and dots are grouped on the worldwide grid so the patterns line up across tiles.

**Why tiles, not continents, and why on a click:** a rider downloads only what they ride through and the squares they ask for, not a continent and not a coarse copy of the world. The route needs nothing picked first. Asking for tiles does tell the static host which 10° squares were looked at; the help's privacy section says so.
3. **When a route is picked:** that route's full track (`routes/<id>.json`). Every other preset route is drawn dashed from `routes/overview.json` (all routes simplified to ~1 km, 64 kB gzipped, loaded at start), so the map shows what is available without downloading each track; clicking a dashed route selects it.

Every data file is imported through `web/app/utils/assets.ts`, so the
production build gives it a content-hashed name (`climate-BRovctLk.bin`). nginx
serves everything under `/assets/` with `Cache-Control: max-age=31536000,
immutable` and `index.html` with `no-cache`.

**Why:** a changed file gets a new name, so browsers can keep files for a year without ever showing stale data, and a new release is picked up as soon as the page itself reloads. The list of every hashed name is part of the code: about 1,600 files, 19 kB gzipped.

## Settings live in the URL

Every setting (climate, month, layers, rainy-day threshold, routes and their directions, start date, km per day, average speed, ride/rest pattern, highlighted day) is a query parameter of the app's single planner route (`/`), with one name everywhere: the URL parameter, the controller field and the planner property are the same (`kmPerDay`, `cities`, `highlightedDay`…), and so are their values. `web/app/controllers/index.ts` declares them with
their defaults (`web/app/utils/settings.ts`); Ember writes a parameter to the
URL only while it differs from its default. Your own drawn or imported routes are not in the URL: they're kept whole in the browser's localStorage (`web/app/services/my-routes.ts`; everything stored is a `@stored` property, `web/app/utils/stored.ts`, polyline-encoded with elevation, plus a drawn route's clicks so it can be drawn further), and `routeIds` holds one's random UUID. A link to a UUID this browser doesn't have shows a warning instead (`Ride.isMissing`). Where the map is, is the `view` setting (zoom~lat~lon, as OpenStreetMap's links have it; `web/app/utils/view.ts`), and nothing else positions the map. Data down: the map goes where it says, jumping rather than gliding, so it is always exactly there and nothing in between needs reporting. Actions up: when the rider drags or zooms, the map reports where it came to rest (`onMove`) and that becomes the setting. Picking, adding or removing a route (`PlannerService.#pick`, from the overview's lines or your saved track) and double-clicking a day in the chart (`zoomToDay`) just set the view that shows them, working out the zoom from the map's size, which the map reports too; turning a route round leaves it. A centre and zoom rather than an extent so a view read back is the view written: Leaflet keeps its position in whole pixels, so the map compares to the pixel (`isAt`), not the last decimals. Without one it opens on Europe (the default, so not in the address). A link or a reload therefore opens the map exactly where it was. Where you left off is kept in localStorage too (`web/app/services/last-visit.ts`): the whole query string after every settings change (so a new setting needs nothing extra); opening the planner with no query parameters at all restores it (`IndexRoute.redirect`), and a link with any setting in it is taken as it is and becomes the new last visit. The map's time of year is a quarter-month (`week`, 0–47, see `web/app/utils/weeks.ts`), defaulting to the current one, and the trip starts today unless the link says otherwise (a link without a start date plans from the day it is opened); the start date's calendar colours each day by the temperature at the route's first point on that date (`PlannerService.startTempOn`, the map's high or low), through `TempCalendar`, Frontile's `Calendar` with a `<:day>` block, which the help's demo shares; quarter-months keep the familiar month grid and line up with the monthly data. In the sidebar it is a range slider with 48 steps (Frontile's `Input` with `@type="range"`, so it gets the same label and accessibility wiring as the other fields; its text-field classes are overridden and the track and thumb are styled through their pseudo-elements, `web/app/components/range-input.gts`). The chosen week is named above the thumb, a tick marks the start of each month and the months are labelled under the track; the arrow keys step a week. Moving it also moves the day chart: the selected day stays if it is in that week, otherwise the trip's first day in it is picked (`PlannerService.selectWeek`). A week the trip does not reach parks in a Before or After column at the ends of the day chart, by whichever end of the trip is nearer in the year (`PlannerService.offTrip`). The other way round, picking a day shows its week.

**Why:** a bookmark or a shared link reopens exactly the same plan, reloads
lose nothing, and there is no account or storage to manage. Defaults are left
out so links stay short. The rule behind this is privacy, not the address bar
as such: nothing about a plan ever reaches a server (there is none, only
static files). The URL is the natural home for a plan you want to share;
browser storage is fine for anything that can't or shouldn't go there, as
long as it stays on the device.

## The help, and Nerd mode

The help (`/help/<tab>`) is written for riders: what things mean, in words.
A **Nerd mode** switch at its top (`?nerd=true`, on the help route's own
controller, so every tab keeps it and the planner's settings don't carry it)
swaps a tab for its full version: how each number is made, with the
parameters, and how well it holds up. Those precision statements come only
from measurements (`build verify`, see data/README.md), loaded from
`data/out/verify/latest.json` when a nerd page needs them
(`web/app/utils/verify.ts`, `components/help/measured.gts`), never typed into
the page; each table says when and with which code it was measured. Each
tab's nerd version is a component in `web/app/components/help/nerd/`; a
measurement the page asks for but the data lacks shows as “not measured”,
which the help's tests catch. The plan is in issue #20.

## Phones

Below 900 px wide (`web/app/services/media.ts`) the planner switches layout
instead of squeezing the sidebar: a slim bar (logo, help, Settings),
the map, then the day chart. Everything else (routes, trip, stats, map
settings) lives in a Frontile Drawer opened from the bar; it is the same `SidePanel` component rendering only its settings part. Tapping the route
selects a day: touch screens have no hover, so the map works out what is under
the tap before handling it. Drawing a route closes the drawer and shows a
floating toolbar on the map (points, Undo, Save, Cancel).

On every screen the map's attribution is one short line, "© OpenStreetMap ·
EuroVelo · Credits": the notices the route data's licences (ODbL) want next to
the map, and a link to the help page's sources, where every credit and licence
is written out in full. A longer line covered the map, on phones most of all.

**Why:** on a phone the map and the day-by-day weather are what you look at;
the settings are changed now and then. The map's own z-indexes are contained
(`isolation: isolate` on the map's section) so the drawer and the bar stay on
top.

## The day chart

Under the map, one column per day, the day numbers on top, then a band for each picked route (`ItineraryChart`, given `planner.planned`), the same for one route as for three, so nothing in the chart depends on how many there are: a 🔦 row when the riding outlasts the daylight, then the map's rain emoji for the day (its chance of a rainy day × 7 as rainy days a week, through the same `rainEmojiTier` as the map and its legend, so an emoji means the same in both places), a bar from the low to the high, coloured by the high. The chance of a rainy day is only in the selected day's figures above the chart: drawn as bars under the temperatures it was too small to read. Rest days are shaded columns, with the weather at the rest stop, and a line, labelled with the month's name along it, marks the start of each month; each band has its route's colour down the left edge, and all share one scroller and one temperature scale (lines every 10°, every 5° once the bars are tall enough); a shorter trip's band just ends. Above the chart, the selected day's title and a table with a row per route: climbing (or a rest day, or 🏁 once that trip is over), low and high (their usual ranges on hover), rainy day chance, rain when it rains, wind speed, the wind's direction against the ride (`RideWind`, below) and daylight. It is Frontile's `SimpleTable` with a fixed layout: every column but the route's has a set width, wide enough for its longest value, so the columns don't move from day to day; values are right-aligned and every row is the same height, with or without the temperature pills. Distance and riding time are left out: they're the trip settings, the same on every route. It is the one place to pick a day (there is no separate day list): click a column, or focus the chart and step through the days with the arrow keys (Home and End jump to the ends). For screen readers the chart is a slider whose value is the selected day with each route's figures; the drawing itself is hidden from them.

**Why:** a list of days repeated what the chart shows, and on a phone it was a long scroll. The selected day's figures sit above the chart.

The chart sets its own height and the panel follows it (the map takes what's left), rather than the panel being given a height the chart squeezes into: the bars stay one size whatever the window. Two buttons at the end of the day's title line pick small or big (`planner.chartSize`, `BIG` times taller bars); it's a choice for this screen, not the plan, so it's kept in localStorage (`@stored('chart-size')`) instead of the URL.

## Comparing routes

Up to three routes (`MAX_ROUTES`) can be picked at once. They are one setting, `routeIds`: the ids in order joined by `~`, each with a `!` in front when ridden the other way (`interlaken-malaga~ev15~!ev6`; '' is the first preset alone). Direction is per route, so there is no separate direction setting; the same route can be selected both ways. `PlannerService.rides` reads the list (unknown ids and repeats dropped, a link to an unsaved own route kept so it can say so) into `Ride`s, each with its own cached route and trip; `planner.route` and `planner.trip` are the first one's, which the start calendar and editing follow. `planner.trips` asks for the climate tiles along all of them.

The comparison works because every trip is planned with the same settings: `planTrip` gives day `n` the date `start + n − 1` and decides rest days by the ride/rest pattern alone, so day `n` is the same date, and the same kind of day, on every route. One `highlightedDay` lines them all up; only their lengths differ (`planner.days` is the longest trip's). Changing, turning or dropping the first route clears the selected day, since its day numbers change; doing any of that to another route keeps it. A click on a column always picks its day (clicking the picked one again keeps it). A double click zooms the map to that day's stretch of the route whose band was clicked (`ItineraryChart.zoom` finds the band from the click's height, through the SVG's screen transform so any scale works; `PlannerService.zoomToDay` hands the stretch to the map, which pads it to about a thirteenth of the view, no closer than zoom 10 for a rest day's single point). The columns are keyed by position, so a click's re-render keeps their elements and the browser still sees the second click as a double click. On a trip under way, today's column is outlined in Frontile's primary blue (`stroke-primary`, as the date picker's Today button). The temperature scale is taken from every value that's known, each on its own, so a day whose night stop is still loading doesn't knock the scale back to its 0–20°C fallback.

In the sidebar every picked route is a row: a native select in its colour to swap it (`planner.changeRoute`, in its place), its ⇅ (`toggleReversed(index)`) and a × (`removeRide`), disabled on the last route, since there's always one; under them an empty "Add a route…" select adds one as soon as it's picked and goes back to empty (`compareRoute`; a route already there comes the other way, and the select is gone at three). Clicking a route on the map replaces the first (`selectRoute`). Wherever a route is named for reading (the stats' column heads, the chart's table, the hover card) a route ridden the other way gets the ⇅ icon after its name rather than words, with "(other way)" for screen readers; aria labels use `Ride.label`, which spells it out.

On the map each picked route is drawn in its place's colour (`ROUTE_COLORS`: the first picked is always the first colour, alone or not, so a colour means the same place in the list everywhere), each with its own start, night stops, date tags and the selected day's stretch. The view fits all of them. Hovering finds the nearest point on any of them. The day chart has a band per route (see "The day chart"), and the sidebar's Stats table (Frontile's `SimpleTable`) a column per route, headed by the route's colour bar and name. The hover card names the route it's over.

A single route is simply a list of one: there's no separate one-route layout anywhere, so nothing changes look or behaviour as routes are added or dropped.

**Why:** separate charts would scroll on their own and lose the alignment, and separate scales would make the same bar mean different temperatures. Colouring by place keeps any two routes apart (two of your own would otherwise share a colour), and always starting with the same colour means the first route looks the same whether it's alone or not. The colours are blue, orange and green from the Okabe–Ito set, which stay apart for colour-blind eyes too.

## The map

- **MapLibre GL** (WebGL) with our own basemap: country outlines from Natural
  Earth drawn as vectors. No tile server, glyph or sprite files, so no
  third-party requests and no keys: names, dates and emoji are drawn on a
  canvas in the page's own fonts when the map first needs them. It replaced
  Leaflet, which drew every stop, dot and arrow as its own element and slowed
  down on long routes with rain and wind on; MapLibre draws them all on the
  GPU. Its zoom is MapLibre's (a world 512 pixels wide at zoom 0), one less
  than Leaflet's for the same view.
- **Temperature layer:** the climate grid is regular in latitude, the map
  (Web Mercator) is not, so the layer is rendered into a canvas row by row in
  Mercator coordinates rather than stretching an image; otherwise it would
  drift off the coastlines towards the poles.
- **Rain layer:** by default rainy days a week as emoji (`rainMarks` in
  `web/app/utils/layers.ts`): fewer than one shows nothing, then 🌦️, 🌧️
  and ☔, each a little bigger, at steps that depend on the rainy-day
  threshold (`EMOJI_STEPS`): 1–2–3 a week for 1 mm, 1–1½–2 for 5 mm, 1–1½
  for 10 mm. Fixed steps of 1–2–4 left 5 mm (the default) with a ☔ nowhere
  in Europe in any month and 🌧️ on 4% of land. With these, ☔ covers about
  26% of land at 1 mm (any rain is common), 4% at 5 mm, and 🌧️ 1% at 10 mm
  (heavy-rain days are rare, so that map stays mostly clear). The dots it replaced as the
  default sized every cell, so the whole map was speckled and a new rider had
  to read area as amount; tiers that start at one rainy day leave dry regions
  empty and say "wet week" at a glance. The emoji are text drawn into canvas
  tiles (an `L.GridLayer`), so thousands stay cheap and keep their pixel size
  at every zoom. "A week" is 7 days at the rate of the quarter-month shown
  (the climate is a smooth seasonal curve, sampled at the slot's middle).
  The other option, mm, is one dot per grid cell, its area proportional to
  the rain at that time of year (the legend gives it for the week shown),
  drawn as metre-sized circles on a canvas. Either way, when zoomed out,
  neighbouring cells are merged into one so they stay readable instead of
  turning into a striped pattern.
- **City names** are a choice rather than a toggle (URL setting `cities`:
  `top10`, the default, `big` or `off`): the 10 biggest towns per country, or every town over 500,000. A
  region-wide top 10 would leave most countries blank, and a fixed size
  limit alone either floods the map or empties small countries, so both are
  offered. `places.json` carries each town's population and its rank in its
  country, ranked over the whole world. Zoom has one breakpoint, the same
  for every setting: below zoom 5 (a few countries or more in view) only capitals keep
  their names; closer in, the chosen set shows (`isPlaceShown` in
  `web/app/utils/layers.ts`). Capitals show with every setting but off, even
  under 500,000 (Bern), so none disappears as you zoom in. There are no
  mountain-range names: they cluttered the map without helping plan a ride,
  and the relief shading shows where the mountains are.
- **Map details,** each a toggle (Frontile `ButtonGroup` of `ToggleButton`s)
  and a URL setting (`borders`, `relief`, `water`, `routes`):
  - **Routes** shows or hides the dashed preset routes other than the
    selected one (already loaded at start, from `routes/overview.json`).
  - **Borders** only shows or hides the country outlines; the country file
    always loads, because it also draws the land.
  - **Water** (rivers, lakes), like the city names, comes in a world file (`water.json`, `places.json`,
    190 and 76 kB gzipped) that `AtlasService.loadDetail` fetches the first
    time the layer is on, never while it's off.
  - **Relief** is hillshading from NOAA's ETOPO 2022 terrain at 0.05° (about
    5.5 km), finer than the climate cells' 25 km mean heights: a relief tile (80 kB)
    per climate tile, `out/relief/<lat>_<lon>.bin`, that `AtlasService.loadRelief`
    fetches only while the layer is on and only for squares whose climate tile
    is loaded, so the host sees no square it didn't already
    (`reliefRaster` in `web/app/utils/layers.ts`). Lit from the north-west,
    slopes exaggerated ×6, drawn in greys that the pane multiplies onto the
    colours below, so it only darkens; on land only, as the climate tile has it.
- **Night stops** (the `stops` layer in `wheel-map.gts`, on every picked
  route): a circle where each riding day ends, filled with the day's high
  (`tempSwatch`, the map's scale; grey without climate), or a triangle (an SVG
  `divIcon`) where a rest day follows; a black dot for the start. All one size
  (`STOP_RADIUS`) with the same ink edge and white halo, so nothing but shape
  and fill carries meaning. The selected day is drawn like the rest, only
  purple (`ROUTE_ACCENT`): its stop's edge, and its stretch of each route at
  the route's own width (`ROUTE_WEIGHT`). A rest day has no stretch; its
  triangle turns purple, as does the stop of the riding day that ends there
  (every rest day in a row picks the same triangle). Clicking a stop picks
  its day.
- **Dates on the route** (URL setting `dates`: `months`, the default,
  `weeks` or `off`): a tag over the night stop of the 1st of each month
  ("Nov") or of the first day of each week of the trip ("Week 2");
  `milestones` in `web/app/utils/itinerary.ts`. The tag marks where the
  rider is at that moment, so a rest day on the 1st isn't moved to the next
  day ridden: it sits on the stop where the rider rests. The trip's start has
  no tag of its own unless it falls on a 1st. Only where a period begins, not
  every stop, so a long trip stays readable at any zoom.
  They're in the labels pane, above the stops, and never take the pointer, so
  a stop's own tooltip and click still work.
- **The legend** is a button: a click folds it into a small chip (a bit of the
  colour scale and a rain emoji or dot) and back. Whether it is folded isn't remembered:
  the URL holds the plan, and nothing else is stored.
- The map shows **cell averages**; the altitude correction only applies to
  route points (see below), because only they have a known height.

## Climate at a point and a date

`web/app/utils/climate.ts`:

- **Which climate:** the `climate` setting (in the URL like every other)
  picks the grids: the 2011–2025 average, the last 10 or 5 years, 2025 alone,
  El Niño or La Niña. They share one format, so everything below works the same on each.
  `app/services/atlas.ts` loads each tile of each climate once and keeps it,
  so switching back is instant. Every one but 2025 alone has its highs and
  lows brought forward to 2026 for the warming, at pack time, so the app
  needs nothing for it. How they're made: `data/README.md`, "Climate
  variants" and "The warming".
- **Between grid cells:** bilinear interpolation of the four surrounding cell
  centres. A point near the coast uses only land cells; just off the coast it
  falls back to the nearest land cell.
- **Through the year:** every cell's twelve monthly values are turned into a
  smooth seasonal curve: the yearly mean plus three harmonics (12-, 6- and
  4-month waves), 7 numbers per value instead of 12 (3 for how far days
  stray: the mean and the yearly wave). The data build does the
  fit and publishes the 7 numbers (`data/forkcast_data/pack.py`; precision
  and size in data/README.md), so the app only evaluates the curves. Rain is fitted as mm per day and rainy days as the share of days, so
  months of different lengths compare fairly; results are clamped to
  0 … 1 / ≥ 0. A monthly average flattens each wave a little compared with
  its value at mid-month (by sin(πk/12)/(πk/12) for the k-th wave), so the
  fitted waves are scaled back up by that factor; otherwise peaks would come
  out too mild. Any day of the year then has its own value (`ClimateGrid.at`).
  The previous version blended linearly between mid-month values, which left
  kinks every month in the trip and whole-month steps on the map.
- **Why curves and not weekly tables:** 52 weekly layers would make every
  download about four times bigger, and the temperatures would not be more
  real for it: the only fast temperature source is monthly (see
  data/README.md). The curves cost nothing to download and make every value
  continuous.
- **The trade-off:** the curve cannot change faster than its shortest wave
  (4 months), so sharp seasonal edges are softened; a monsoon that starts
  within two weeks appears to start over about a month. Curves fitted to the
  daily ERA5-Land rain with more harmonics look sharper, but measured on
  years left out of the fit they predict worse, not better (data/README.md,
  "Seasonal curves, packed at build").
- **Altitude:** when a point's height is known, the high is shifted by the month's lapse rate (4.4–6.8 °C per 1,000 m, smaller in winter) for the difference between the point and the cell's mean height, and the low by 3.0 °C per 1,000 m all year: at night cold air drains into valleys, and weather stations worldwide show the lows changing about half as much with height. A constant 6.5 °C/km over-warmed winter valleys; see data/README.md ("Altitude") for the measured comparison.
- **Rainy days:** read from the counted layers (≥ 1, 5, 10 mm), whose
  curves are the share of days that rainy: the chance that a day is rainy.
- **Rain when it rains:** the day's mean rain divided by the share of days with at least
  1 mm (the standard "simple daily intensity"), whatever the rainy-day
  threshold: an average spread over the dry days too can't tell a daily
  drizzle from a fortnightly downpour. Left out where fewer than one day in
  50 has rain.

## Planning the trip

`web/app/utils/itinerary.ts`:

- The route is cut into equal stretches of the daily distance; ride and rest
  days follow the repeating pattern (ride N, rest M). A trip never ends on a
  rest day.
- **A day's high and rain** are taken at the middle of its stretch: that is
  where you spend most of the riding hours. **The low** is taken at the end of
  the stretch, where you sleep, because that is the low you feel.
- **Climbing** sums every ascent along the stretch from the track's elevation.
- **Daylight** (`web/app/utils/sun.ts`) is sunrise at the start of the stretch to sunset at its end, from the sunrise equation NOAA's solar calculator uses (within a minute or two). Both are absolute times, so the difference needs no time zones, which is why the app shows the duration rather than clock times: those would need each place's time zone (Spain, for one, keeps Central European time west of Greenwich). Midnight sun counts as 24 h, polar night as none.
- **Usual ranges:** each day's high and low come with how far single days
  stray from them there and then (`highSpread`, `lowSpread`: a standard
  deviation, measured on NOAA CPC's station data; data/README.md, "How far
  single days stray"). The usual range is where 8 days in 10 fall, mean ± 1.28
  spreads (`usualRange`); the day chart draws it as a thin line through each
  bar, from the usual warmest high to the usual coldest low. The day's table
  keeps it to a tooltip on the low and the high (`fmtUsualTitle`), so the
  pills line up; the map's hover card writes it in brackets (`fmtUsual`).
- **Lowest low, likely** and **highest high, likely** (`likelyExtreme`):
  the value the trip's lowest low (highest high on a riding day) is as likely
  to beat as not, each low (high) normal with its mean and spread. Lows are
  not independent tries, since cold comes in spells: counted as one try per 2
  lows and per 2.5 highs (`EXTREME_SPELL`), chosen on CPC's 2011–2025 days.
  How often real trips beat it, with spells and with every day counted, is
  measured by `build verify` (data/README.md, "Measuring the data") and
  shown in the help's Nerd mode. The first measurement found lows beaten in
  fewer trips than half, because our lows run colder than CPC's stations.
- **Wind** is the windiest riding hour's (data/README.md, "Wind"), at the
  middle of the stretch like the high: its speed (`windSpeed`) is what the
  day shows, its mean vector (`windU`, `windV`) which way it pushes. The
  headwind (`headwindBetween`) is that vector against the straight line from
  the day's start to its night stop, divided by the distance ridden: with one
  wind for the whole day this is exact, however the road winds. `windPush`
  turns it into words (`fmtRideWind`): a headwind or tailwind when over 40%
  of the speed pushes along the ride, else a crosswind, or none
  when the mean vector is under 40% of the speed (`windSteadiness`, `STEADY`:
  the wind turns from day to day, so there's no side to name). The day's
  table shows the speed alone and the direction as a picture (`RideWind`,
  in `ride-wind.gts`): a rider seen from above, turned to the day's heading
  (`bearing`, from `bearingBetween`, the same straight line from start to
  night stop), and a short arc on the side the wind comes from, none when
  it's unsteady. The arc's colour (`pushColor` in `layers.ts`) follows the
  angle alone, not the 40% words: the cosine of the angle between the wind
  and the ride blends grey (across) toward green (straight behind) or red
  (straight against), so a wind from behind that the words call a crosswind,
  being unsteady, still shows green. The words are the picture's tooltip and
  what a screen reader reads. The trip's
  speed and headwind are the riding days' averages by distance: a headwind or
  tailwind by the same 40%, else just the speed (`fmtTripWind`). The map's
  Wind switch draws arrows (`WindLayer` in `wheel-map.gts`), one
  per ~44 px, all the same length, coloured by speed (`windColor`,
  `WIND_STOPS` in `layers.ts`: white at 10 km/h to purple from 25, since
  the windiest hour averaged over a month's days rarely tops it), and none
  where it's calm (under `CALM_KMH`, 10 km/h) or unsteady. Arrows built from 5 km/h
  pieces were tried and kept on the `wip/wind-arrow-pieces` branch.
- **Lowest average low** is the lowest of the days' mean lows, and its
  date: when the cold is likeliest, while the likely lowest low says how
  cold.
- **Rainy riding days** is the sum of the daily chances: an expected number,
  not a forecast. Its range (`rainyDaysRange`) is where 8 trips out of 10
  fall: the count taken as beta-binomial, with the spread widened from what
  independent days would give, because rain comes in spells. How much wider
  was measured on the daily ERA5-Land rain, 2011–2025: across land, the
  number of rainy days in a week to two months varies from year to year
  about 2× as much (variance) as independent days would at 1 mm, 1.6× at
  5 mm and 1.5× at 10 mm (medians; the middle half of places 1.4–2.7× at
  1 mm). That is for one place; a trip moves on, but at a day's ride it
  stays within the same weather systems.

## Routes

- **EuroVelo:** built from OpenStreetMap's route relations, leaving out
  members marked as alternatives or variants. What is left still has spurs
  and both banks of some rivers; riding all of it would stretch the route, so
  the ways form a network and the route is the shortest path between its
  official ends. Heights come from the Copernicus terrain model. Holes between stages are
  bridged: over the sea as ferries (travel time, not riding distance), over
  land as unmapped stretches (counted).
- **Demo routes:** lists of towns (`anchors.py`) routed with BRouter's touring
  profile, so distances and climbing are real; boat legs are straight lines.
  Alaska – Patagonia is the long one, the only one outside Europe: BRouter has
  no heights north of 60°N, so its Alaskan and Yukon climbing is missing.
- **Your own routes:** drawn or imported from GPX, as many as you like, each
  with a name; drawn routes have no elevation.
  While drawing, the clicks are a sketch (`PlannerService.sketch`). With "Follow
  cycle routes" on (the default, `snapToRoutes`) the route is the cycle-network
  line for it (`CycleNet.match` in `web/app/utils/cyclenet.ts`): each click is
  snapped onto the nearest network line within 25 km (a grid of segments),
  and consecutive clicks are joined by the shortest way along the network (A*
  on distance); more clicks steer it. A click with no line near stays put, and
  a join that isn't connected or would be a detour (over 3× the straight
  distance) is straight. Off, the clicks are joined with straight lines. The map
  shows the sketch dashed under the result; Undo removes the last click. The
  network is `out/cyclenet.json` (OpenStreetMap international bicycle routes,
  the whole world, see data/README.md), fetched only when drawing with
  snapping on and shown faintly meanwhile; where there is no network, the
  clicks get straight lines.

## Where things are

| Path | What |
|---|---|
| `web/app/routes/`, `web/app/templates/` | `index` (the planner, at `/`), `help`, `changelog` (CHANGELOG.md rendered with `marked`, which loads only on that page) |
| `web/app/services/atlas.ts` | loads the route list, borders, climate tiles and route tracks |
| `web/app/services/planner.ts` | all planner state, read from and written to the URL |
| `web/app/components/wheel-map.gts` | the map (MapLibre GL); its style in `web/app/utils/map-style.ts`, its pictures in `map-images.ts` |
| `web/app/utils/` | climate sampling, trip planning, route geometry, map layers |
| `web/app/controllers/help.ts`, `web/app/utils/verify.ts` | the help's Nerd mode (`?nerd=true`) and the measurements it shows |
| `data/forkcast_data/` | the data pipeline ([data/README.md](../data/README.md)) |

## Known limits

- Climate normals describe a typical year; any given week can differ a lot.
- 0.25° cells (≈ 25 km) still blur narrow coasts; the altitude correction
  helps route points in mountains but not, for example, a seafront town whose
  cell includes hills at the same height.
- Winter in Alpine valleys reads 2–3 °C too mild, lows more (cold-air pooling, fog).
- The demo route and EuroVelo tracks are simplified (≈ 30–40 m tolerance),
  which slightly understates climbing.
