/* Safe Trek KG — MapLibre 3D map ⇄ Flutter bridge.
 * Flutter → JS: window.stk.* (called via WebViewController.runJavaScript)
 * JS → Flutter: SafeTrek.postMessage(JSON)  (webview_flutter JavaScriptChannel "SafeTrek")
 */
(function () {
  "use strict";

  function post(msg) {
    try { window.SafeTrek && window.SafeTrek.postMessage(JSON.stringify(msg)); } catch (e) { /* not in app */ }
  }

  function webglSupported() {
    try {
      var c = document.createElement("canvas");
      return !!(window.WebGLRenderingContext && (c.getContext("webgl2") || c.getContext("webgl")));
    } catch (e) { return false; }
  }

  if (!window.maplibregl || !webglSupported()) {
    post({ type: "webgl_unsupported" });
    return;
  }

  var params = new URLSearchParams(location.search);
  var BASE = location.origin;
  var ATTRIBUTION = "Terrain: Mapzen / AWS Open Data | Imagery © Esri, Maxar, Earthstar Geographics";
  var COLORS = { planned: "#38BDF8", walked: "#22C55E", danger: "#DC2626", user: "#2563EB" };
  var MARKER_STYLE = {
    start: ["#22C55E", "▶"], finish: ["#12372A", "⚑"], trailhead: ["#22C55E", "▶"],
    water: ["#0EA5E9", "💧"], camp: ["#7C3AED", "⛺"], danger: ["#DC2626", "⚠"], viewpoint: ["#F59E0B", "★"]
  };

  var state = {
    offline: params.get("offline") === "1",
    is3d: params.get("mode") !== "2d",
    follow: false,
    data: null,          // {route, danger, noSignal, markers, bbox}
    walked: null, remaining: null,
    user: null,          // {lat, lon, acc, heading}
    cursor: null
  };
  var htmlMarkers = [];

  function emptyFC() { return { type: "FeatureCollection", features: [] }; }

  function style() {
    var rasterMax = state.offline ? 14 : 18;
    var s = {
      version: 8,
      sources: {
        satellite: { type: "raster", tiles: [BASE + "/tiles/satellite/{z}/{x}/{y}"], tileSize: 256, maxzoom: rasterMax,
          attribution: ATTRIBUTION },
        terrain: { type: "raster-dem", tiles: [BASE + "/tiles/terrain/{z}/{x}/{y}"], tileSize: 256, maxzoom: 14,
          encoding: "terrarium" },
        hillshadeDem: { type: "raster-dem", tiles: [BASE + "/tiles/terrain/{z}/{x}/{y}"], tileSize: 256, maxzoom: 14,
          encoding: "terrarium" },
        labels: { type: "raster", tiles: [BASE + "/tiles/labels/{z}/{x}/{y}"], tileSize: 256, maxzoom: rasterMax,
          attribution: "© OpenStreetMap contributors © CARTO" }
      },
      layers: [
        { id: "bg", type: "background", paint: { "background-color": "#3b4a3f" } },
        { id: "satellite", type: "raster", source: "satellite" },
        { id: "hillshade", type: "hillshade", source: "hillshadeDem",
          paint: { "hillshade-shadow-color": "#0b1220", "hillshade-highlight-color": "#f5f7f5",
                   "hillshade-exaggeration": state.offline ? 0.6 : 0.25 } },
        { id: "labels", type: "raster", source: "labels", paint: { "raster-opacity": 0.9 } }
      ]
    };
    if (state.is3d) s.terrain = { source: "terrain", exaggeration: 1.3 };
    return s;
  }

  var map = new maplibregl.Map({
    container: "map",
    style: style(),
    center: [74.6, 42.4],
    zoom: 9,
    pitch: state.is3d ? 60 : 0,
    maxPitch: 80,
    attributionControl: false,
    fadeDuration: 0
  });
  map.addControl(new maplibregl.AttributionControl({ compact: true, customAttribution: ATTRIBUTION }), "bottom-left");
  map.addControl(new maplibregl.ScaleControl({ maxWidth: 90, unit: "metric" }), "bottom-right");

  map.on("error", function (e) {
    // Missing tiles are expected offline; report other errors only.
    var msg = (e && e.error && e.error.message) || "";
    if (msg && msg.indexOf("404") < 0 && msg.indexOf("Failed to fetch") < 0) post({ type: "error", message: msg });
  });

  function circlePolygon(lon, lat, radiusM, steps) {
    steps = steps || 48;
    var coords = [];
    var dLat = radiusM / 111320;
    var dLon = radiusM / (111320 * Math.cos(lat * Math.PI / 180));
    for (var i = 0; i <= steps; i++) {
      var a = (i / steps) * 2 * Math.PI;
      coords.push([lon + dLon * Math.cos(a), lat + dLat * Math.sin(a)]);
    }
    return { type: "Polygon", coordinates: [coords] };
  }

  function line(coords) {
    return { type: "FeatureCollection", features: coords && coords.length > 1 ?
      [{ type: "Feature", properties: {}, geometry: { type: "LineString", coordinates: coords } }] : [] };
  }

  function setSource(id, data) {
    var src = map.getSource(id);
    if (src) src.setData(data);
  }

  function addOverlays() {
    var srcs = ["no-signal", "planned", "walked", "danger", "user-acc", "user", "cursor"];
    srcs.forEach(function (id) { if (!map.getSource(id)) map.addSource(id, { type: "geojson", data: emptyFC() }); });
    var layers = [
      { id: "no-signal-fill", type: "fill", source: "no-signal", paint: { "fill-color": "#64748b", "fill-opacity": 0.22 } },
      { id: "no-signal-line", type: "line", source: "no-signal",
        paint: { "line-color": "#94a3b8", "line-width": 1.5, "line-dasharray": [2, 2] } },
      { id: "planned-casing", type: "line", source: "planned", layout: { "line-join": "round", "line-cap": "round" },
        paint: { "line-color": "#ffffff", "line-width": 8, "line-opacity": 0.8 } },
      { id: "planned-line", type: "line", source: "planned", layout: { "line-join": "round", "line-cap": "round" },
        paint: { "line-color": COLORS.planned, "line-width": 5 } },
      { id: "walked-line", type: "line", source: "walked", layout: { "line-join": "round", "line-cap": "round" },
        paint: { "line-color": COLORS.walked, "line-width": 6 } },
      { id: "danger-line", type: "line", source: "danger", layout: { "line-join": "round", "line-cap": "round" },
        paint: { "line-color": COLORS.danger, "line-width": 6 } },
      { id: "user-acc-fill", type: "fill", source: "user-acc", paint: { "fill-color": COLORS.user, "fill-opacity": 0.15 } },
      { id: "user-acc-line", type: "line", source: "user-acc", paint: { "line-color": COLORS.user, "line-width": 1 } },
      { id: "user-dot", type: "circle", source: "user",
        paint: { "circle-radius": 8, "circle-color": COLORS.user, "circle-stroke-color": "#ffffff", "circle-stroke-width": 3 } },
      { id: "cursor-dot", type: "circle", source: "cursor",
        paint: { "circle-radius": 7, "circle-color": "#F59E0B", "circle-stroke-color": "#ffffff", "circle-stroke-width": 2 } }
    ];
    layers.forEach(function (l) { if (!map.getLayer(l.id)) map.addLayer(l); });
    redraw();
  }

  function redraw() {
    if (!map.getSource("planned")) return;
    var d = state.data;
    setSource("no-signal", d && d.noSignal ? d.noSignal : emptyFC());
    setSource("planned", line(state.remaining || (d && d.route)));
    setSource("walked", line(state.walked));
    setSource("danger", d && d.danger ? d.danger : emptyFC());
    var u = state.user;
    setSource("user", u ? { type: "Feature", properties: {}, geometry: { type: "Point", coordinates: [u.lon, u.lat] } } : emptyFC());
    setSource("user-acc", u && u.acc ? { type: "Feature", properties: {}, geometry: circlePolygon(u.lon, u.lat, u.acc) } : emptyFC());
    var c = state.cursor;
    setSource("cursor", c ? { type: "Feature", properties: {}, geometry: { type: "Point", coordinates: c } } : emptyFC());
  }

  function drawMarkers() {
    htmlMarkers.forEach(function (m) { m.remove(); });
    htmlMarkers = [];
    var list = (state.data && state.data.markers) || [];
    list.forEach(function (mk) {
      var st = MARKER_STYLE[mk.type] || ["#334155", "•"];
      var el = document.createElement("div");
      el.className = "stk-marker";
      el.style.background = st[0];
      el.textContent = st[1];
      el.title = mk.label || mk.type;
      var popup = new maplibregl.Popup({ offset: 18, closeButton: false }).setText(mk.label || mk.type);
      htmlMarkers.push(new maplibregl.Marker({ element: el }).setLngLat([mk.lon, mk.lat]).setPopup(popup).addTo(map));
    });
  }

  map.on("style.load", addOverlays);

  map.on("dragstart", function (e) {
    if (e.originalEvent && state.follow) { state.follow = false; post({ type: "user_pan" }); }
  });

  var lastCam = 0;
  map.on("move", function () {
    var now = Date.now();
    if (now - lastCam < 200) return;
    lastCam = now;
    post({ type: "camera", bearing: map.getBearing(), pitch: map.getPitch(), zoom: map.getZoom() });
  });

  map.on("load", function () {
    post({ type: "ready", webgl: true, offline: state.offline, mode: state.is3d ? "3d" : "2d" });
  });

  function fitRoute(animate) {
    var b = state.data && state.data.bbox;
    if (!b) return;
    map.fitBounds([[b[0], b[1]], [b[2], b[3]]], {
      padding: 50, pitch: state.is3d ? 55 : 0, bearing: 0, duration: animate === false ? 0 : 1200, maxZoom: 15
    });
  }

  window.stk = {
    /** data: {route:[[lon,lat],...], danger:FeatureCollection, noSignal:FeatureCollection, markers:[...], bbox:[w,s,e,n]} */
    setData: function (data) {
      state.data = data; state.walked = null; state.remaining = null;
      redraw(); drawMarkers(); fitRoute(false);
    },
    setProgress: function (walked, remaining) { state.walked = walked; state.remaining = remaining; redraw(); },
    setUser: function (lat, lon, acc, heading) {
      state.user = { lat: lat, lon: lon, acc: acc, heading: heading };
      redraw();
      if (state.follow) map.easeTo({ center: [lon, lat], duration: 600, zoom: Math.max(map.getZoom(), 14.5) });
    },
    clearUser: function () { state.user = null; redraw(); },
    flyTo: function (lon, lat, zoom) {
      map.flyTo({ center: [lon, lat], zoom: zoom || Math.max(map.getZoom(), 14.5), pitch: state.is3d ? 60 : 0, duration: 900 });
    },
    showCursor: function (lon, lat) {
      state.cursor = [lon, lat]; redraw();
      map.easeTo({ center: [lon, lat], duration: 500 });
    },
    fitRoute: function () { fitRoute(true); },
    set3D: function (on) {
      state.is3d = !!on;
      if (on) { map.setTerrain({ source: "terrain", exaggeration: 1.3 }); map.easeTo({ pitch: 60, duration: 800 }); }
      else { map.setTerrain(null); map.easeTo({ pitch: 0, bearing: 0, duration: 800 }); }
    },
    resetNorth: function () { map.easeTo({ bearing: 0, pitch: state.is3d ? map.getPitch() : 0, duration: 600 }); },
    setFollow: function (on) {
      state.follow = !!on;
      if (on && state.user) map.easeTo({ center: [state.user.lon, state.user.lat], zoom: Math.max(map.getZoom(), 14.5), duration: 600 });
    },
    setOffline: function (off) {
      if (state.offline === !!off) return;
      state.offline = !!off;
      var center = map.getCenter(), zoom = map.getZoom(), pitch = map.getPitch(), bearing = map.getBearing();
      map.setStyle(style());
      map.once("style.load", function () { map.jumpTo({ center: center, zoom: zoom, pitch: pitch, bearing: bearing }); });
    },
    resize: function () { map.resize(); }
  };
})();
