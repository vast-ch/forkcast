<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/logo-dark.svg">
    <img src="docs/screenshots/logo-light.svg" alt="" width="140">
  </picture>
</p>

# Forkcast

What the weather usually does along your bike route, day by day.

A bikepacking weather planner built on climate records rather than forecasts, so you can plan a trip months ahead.

**Live at [forkcast.vast.earth](https://forkcast.vast.earth).** What changed in each release: [CHANGELOG.md](CHANGELOG.md), also shown in the app at [/changelog](https://forkcast.vast.earth/changelog).

- **The map:** 15 years of climate records for any week of the year: average highs or lows as colour, rain on top: rainy days a week (over 1, 5 or 10mm) as emoji, or mm as dots. It opens on Europe and covers the whole world: click any 10° square to load its climate. Drawn on the graphics card, it pans and zooms smoothly even with a long route, rain and wind showing.
- **Routes:** all 17 EuroVelo routes and four demo routes, Interlaken – Málaga, Milan – Athens, Milan – Palermo and Alaska – Patagonia, are built in. You can also draw your own or import a GPX, and export any route as GPX.
- **The trip:** set a start date, km per day, average speed and a pattern of riding and rest days (e.g. ride 5, rest 2, repeat).
- **Each day:** the expected high, low and chance of rain where you'll be on that date, plus climbing, riding time and hours of daylight. A 🔦 marks days with more riding than daylight.
- **In sync:** the day chart and the map's week move together.

The in-app help page (`/help`) explains where the numbers come from and how far to trust them.

How the app works and why it is built this way: [docs/how-it-works.md](docs/how-it-works.md). How the data is made: [data/README.md](data/README.md).

## Screenshots

The same plan throughout: Interlaken – Málaga in early November. Retake them with `docs/screenshots/take.sh`.

### Everything

Temperature as colour, rain as dots, and the trip day by day.

![The planner with temperature as colour and rain as dots on the map, the trip settings and summary on the left, and the day chart below](docs/screenshots/everything.jpg)

### Temperature view

Rain switched off: only the highs (or lows) as colour.

![The same plan with only the temperature colours on the map](docs/screenshots/temperature.jpg)

### Rain view

Temperature switched off: only the rain dots.

![The same plan with only the rain dots on the map](docs/screenshots/rain.jpg)

### On a phone

The map and the day chart; settings and the trip summary are in a drawer.

<img src="docs/screenshots/phone.jpg" alt="The planner on a phone: the map with the route, the selected day's weather and the day chart below" width="320">

## Run it

Everything runs in Docker (OrbStack domains in this setup).

```sh
docker compose up ui                                # dev server, hot reload: https://ui.forkcast.orb.local
docker compose --profile prod up --build web        # production nginx image: https://web.forkcast.orb.local
docker compose --profile tools run --rm data        # data pipeline: download what's missing, build what's stale
docker compose --profile tools run --rm data build --fresh  # rebuild every output from the downloads
docker compose --profile tools run --rm data all --fresh    # download everything again too (ERA5-Land: hours, CDS key needed)
docker compose --profile tools run --rm data status # see data/README.md for the steps
./check.sh                                          # lint and test web and data (--fix to auto-fix first)
# web tests live in the browser while developing: https://ui.forkcast.orb.local/tests
```

### Static build

```sh
docker compose exec ui pnpm build                   # writes web/dist
```

`web/dist` is the whole site, data included (about 134 MB; a visitor downloads only the 10° squares of climate their route crosses or they click, about 30 kB each): upload it to any static host.

- **Serve it from the domain root.** Asset URLs are absolute (`/assets/…`); a sub-path such as `example.com/forkcast/` needs `rootURL` in `web/config/environment.js` and Vite's `base` changed to match.
- **Deep links work without rewrite rules:** the build writes `help/index.html`, one `help/<section>/index.html` per help tab (`web/app/help-sections.json`) and a `404.html` fallback, all copies of `index.html`. Settings live in the query string, so the planner's links are all `/`.
- **Caching:** everything under `/assets/` has a content hash in its name and can be cached for a year (`immutable`); the HTML pages should be `no-cache`. `web/nginx.conf` does exactly that.
- **Privacy headers:** a content security policy that only allows the site's own files, `Referrer-Policy: no-referrer` and no ad topics. `web/public/_headers` sets them on Netlify (it ends up in `web/dist`), `web/security-headers.conf` in the nginx image; on another host, set the same headers.

## Layout

| Path | What |
|---|---|
| `web/` | The app: Ember 7.3 (`.gts`, TypeScript), Vite + Embroider, MapLibre GL, Tailwind 4, Frontile. pnpm. |
| `data/` | Python (uv) builders for the data files the app loads. |
| `data/out/` | Built data, committed: `climate/<climate>.json` (a climate's header) and `climate/<climate>/` (its seasonal curves as byte grids: one file per 10° tile with land), for the 2011–2025 climate (`last15`) and the others (last 10 and 5 years, 2025 alone, El Niño, La Niña); the world's `countries.json` (TopoJSON), `places.json`, `water.json` and `cyclenet.json`; `routes/index.json` and one `routes/<id>.json` per route. Mounted at `/data-out` in the dev container; the app imports the files as assets, so production builds give them content-hashed names. |
| `data/cache/` | Downloads (the OpenStreetMap planet, terrain heights, climate data) and BRouter responses (git-ignored). |
| `compose.yaml` | `ui` (dev), `web` (prod, profile `prod`), `data` (builder, profile `tools`). |

## Data

How the data is downloaded and built, and how the pipeline decides what to redo, is in [data/README.md](data/README.md).

- **Climate:** [ERA5-Land](https://cds.climate.copernicus.eu/datasets/reanalysis-era5-land) (Copernicus Climate Change Service), 2011–2025, on a 0.25° grid (about 25 km): rain from the daily totals (rainy days over 1, 5 and 10 mm are counted), highs and lows from the average day's temperature curve calibrated against [CRU TS 4.10](https://crudata.uea.ac.uk/cru/data/hrg/) station-based daily extremes. The El Niño and La Niña climates add how those events shifted the weather over 1981–2025, from ERA5-Land and NOAA's [Oceanic Niño Index](https://www.cpc.ncep.noaa.gov/products/analysis_monitoring/ensostuff/ONI_v5.php).
- **EuroVelo routes:** from © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors' route relations (ODbL), cut out of the planet file with osmium. Alternatives and variants are left out and spurs resolved by taking the shortest path between the route's official ends; holes over the sea count as ferries. Heights from the [Copernicus DEM GLO-90](https://dataspace.copernicus.eu/explore-data/data-collections/copernicus-contributing-missions/collections-description/COP-DEM) (© DLR e.V. / Airbus, provided under COPERNICUS by the EU and ESA).
- **Demo routes:** Interlaken → Rhône valley → Montpellier, then EuroVelo 8 down Spain's east coast to Málaga; Milan → EuroVelo 8 → Athens; Milan → EuroVelo 5 → Rome → EuroVelo 7 → Messina → Palermo. Alaska – Patagonia: Deadhorse to Ushuaia past the foot of each mainland country's highest mountain, after [Tobias Renggli's “Across All Borders”](https://www.tobiasrenggli.com/amerika-en) (as far as Panama, a qualified guess at the way he has already ridden, as of 3 December 2026; beyond, what the rest could look like). Off EuroVelo, routed town to town with [BRouter](https://brouter.de) (trekking profile).
- **Cycle routes for drawing:** international bicycle routes from © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors, from the same planet file; the derived file is under the [ODbL](https://opendatacommons.org/licenses/odbl/1-0/).
- **Borders, cities, rivers and lakes:** Natural Earth (public domain). The relief shading is drawn from the climate data's terrain height.
- **Daylight:** calculated from the sun's position for each day's start and end; no data needed.

These are climate normals, not forecasts: they say what is typical, not what a given year will bring.

## Static site

There is no backend. It runs at https://forkcast.vast.earth, deployed on Netlify, which builds `web/` from this repository (`netlify.toml`; the built site isn't committed); the production image is the same app served by nginx:

- Everything under `/assets/` (code and data) has a content hash in its name and is served with `Cache-Control: public, max-age=31536000, immutable`; `index.html` is `no-cache`, so new releases are picked up.
- Every setting lives in the URL query string; values at their defaults are left out. Your own routes are kept whole in the browser's localStorage, never on a server; the URL names one by its UUID. The map's view is in the URL too (zoom, latitude and longitude), written whenever the map moves; picking routes or double-clicking a day sets it to show them. The last plan is kept in localStorage, so opening the site without a link picks up where you left off.
