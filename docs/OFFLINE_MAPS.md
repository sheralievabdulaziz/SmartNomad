# Offline 3D maps

Hikers lose signal shortly after the trailhead, so the map has to keep working in **full airplane mode** with
the same 3D terrain they saw at home. This document explains how.

## Tile sources

| Layer | Source | Format | Stored offline |
|---|---|---|---|
| Terrain (3D + hillshade) | AWS Open Data Terrain Tiles (`elevation-tiles-prod/terrarium`) | `raster-dem`, `encoding: terrarium`, PNG | **Always** (open data) |
| Satellite | Esri World Imagery | raster JPEG | **Only if the user opts in** for a route download |
| Labels | Carto `voyager_only_labels` | raster PNG | No (online only) |

Required attribution, shown on the map at all times:

```
Terrain: Mapzen / AWS Open Data | Imagery © Esri, Maxar, Earthstar Geographics
```

plus `© OpenStreetMap contributors © CARTO` when labels are visible.

### Licensing notes (honest)

- **Terrain tiles** are open data on AWS (Mapzen terrain, sources listed in the AWS registry). Bulk caching is fine.
- **Esri World Imagery** may be displayed with attribution, but Esri's terms limit bulk downloading and offline
  storage outside Esri products. For that reason imagery is **not** cached automatically; the download screen has a
  separate opt-in, the estimate grows accordingly, and a production release would need an Esri / ArcGIS licence
  (or a permissively licensed imagery source).
- **Carto labels** are not stored offline at all; offline the map shows terrain, hillshade, route, markers and names
  from our own route data.

## Download manager

`lib/services/offline_map_manager.dart`, screen `features/offline/offline_maps_screen.dart`.

1. Bounding box of the route line + waypoints (`BBox.ofPoints`), enlarged by a **2, 3 or 5 km** buffer
   (`BBox.buffered`, metre-accurate at the route's latitude).
2. Every slippy-map tile for **zoom 11–14** in that bbox (`tilesFor`). Zoom 14 is the DEM's native maximum, and the
   map clamps its raster sources to zoom 14 when offline, so MapLibre over-zooms instead of requesting missing tiles.
3. Before downloading, the screen shows an estimate: tile count and MB (average sizes: terrain 70 KB,
   imagery 25 KB). Example: the Ala-Archa route with a 3 km buffer is a few hundred tiles.
4. Download:
   - first the JSON package from `GET /api/offline/packages/{route_id}` (route GeoJSON, elevation profile,
     water / camp / danger points, no-signal zones, weather, 7 days of sunrise / sunset, phrasebook, emergency
     numbers). If the server is unreachable, the route already on the phone is stored instead (marked partial);
   - then the tiles, with **6 parallel workers**. Each tile is written to a `.tmp` file and renamed, so an interrupted
     download never leaves a corrupt tile.
5. **Progress** in tiles, MB and %. **Pause** stops the workers after their current tile. **Resume** restarts the
   download and skips tiles already on disk. **Delete** removes the JSON package and every tile that no other
   downloaded pack still needs (routes in the same valley share tiles).
6. Pack state is stored in sqflite (`offline_packs`), so progress survives an app restart.

Tiles are stored at `<app support dir>/tiles/<source>/<z>/<x>/<y>.<ext>`.

The phrasebook is also bundled with the app (`assets/data/phrasebook.json`), and the twelve demo routes are bundled
(`assets/data/routes_seed.json`), so the app is useful even before the first download.

## Serving tiles to the WebView: loopback server

A WebView cannot read app files through `fetch` from a page served by a CDN, and `file://` pages cannot load tiles
across origins reliably on Android. We solve both with a tiny HTTP server inside the app
(`lib/services/local_tile_server.dart`):

```
WebView ──► http://127.0.0.1:<random port>/map/map.html        → assets/maplibre/map.html
             /map/maplibre-gl.js, maplibre-gl.css, bridge.js   → bundled assets (MapLibre GL JS 4.7.1, BSD-3)
             /tiles/terrain/12/2897/1520                       → tile from disk
                                                                  ├─ missing + online  → fetched upstream
                                                                  │   (terrain is saved for next time)
                                                                  └─ missing + offline → 404 (MapLibre skips it)
```

- Binds to `127.0.0.1` only, on a random free port, so other devices on the network cannot reach it.
- The page and the tiles share one origin, so there are no CORS or mixed-content problems.
- Android blocks cleartext HTTP by default; `network_security_config.xml` allows it only for `127.0.0.1`,
  `localhost` and `10.0.2.2`. iOS has `NSAllowsLocalNetworking`.
- Path traversal (`..`) is refused; unknown sources return 404.
- When connectivity changes, Dart calls `stk.setOffline(true|false)`: the style is rebuilt with offline zoom limits
  and the camera is kept.

## JavaScript bridge

`assets/maplibre/bridge.js` builds the style (satellite + terrain `raster-dem` with `setTerrain`, exaggeration 1.3,
hillshade, labels) and draws the overlays:

- route: **blue** planned part, **green** walked part (from GPS progress), **red** dangerous sections
  (±150 m around each `danger` waypoint), dashed no-signal zones;
- markers: start, finish, water 💧, camp ⛺, danger ⚠;
- user: blue dot + accuracy circle (radius in metres, draped on the terrain);
- cursor: the point selected on the elevation chart.

Markers, the GPS dot and the chart cursor are HTML markers drawn above the WebGL canvas, so 3D terrain can
never hide them. The bridge reports `ready` on the first `style.load` (not on map `load`, which only fires when
every visible tile has loaded and therefore never fires offline outside the downloaded area).

Dart → JS: `window.stk.setData / setProgress / setUser / clearUser / flyTo / showCursor / fitRoute / set3D /
resetNorth / setFollow / setOffline / resize`.
JS → Dart (`SafeTrek.postMessage`): `ready`, `webgl_unsupported`, `user_pan` (turns Follow Me off), `camera`, `error`.

## 2D fallback (no WebGL)

`bridge.js` checks for a WebGL context before creating the map. If there is none (old devices, some emulators,
software rendering), it posts `webgl_unsupported`, and the app switches to `features/map/map_2d.dart`: a
`CustomPainter` that draws the same route data (planned / walked / danger colours, markers, GPS dot with accuracy)
on a plain background, with pan and zoom. No tiles are needed, so it always works offline. The elevation chart and
off-trail warning work the same in both modes.

## Off-trail warning

`TripMonitor` projects every GPS fix onto the route line (`RouteLine.project`). More than **120 m** from the track
shows a warning banner and a local notification. In Demo Mode, *Simulate deviation* moves the simulated walker
220 m off the trail to trigger it.

## Testing it

1. Online: open a route on the Map tab and look around (terrain tiles are cached as you look).
2. Explore → route → **Download offline**: choose the buffer, optionally imagery, wait for 100 %.
3. Turn on airplane mode, kill and restart the app, open the Map tab: terrain, hillshade, route and markers still
   render in 3D; tiles outside the downloaded area are simply blank.
