/* Safe Trek KG — shared MapLibre GL 3D map setup (OpenTopoMap relief / Esri imagery + AWS Terrarium DEM). */
(function (global) {
  "use strict";

  const KG_CENTER = [74.77, 41.45];
  const TERRAIN = { source: "terrain-dem", exaggeration: 1.0 };

  // Default basemap: OpenTopoMap — clean relief map with contour lines, no API key and no watermarks.
  // Satellite imagery stays available through the "Satellite" button.
  const TOPO_ATTR = "Map data © OpenStreetMap contributors, SRTM · Map style © OpenTopoMap (CC-BY-SA)";

  function style(basemap) {
    const topo = basemap !== "satellite";
    return {
      version: 8,
      sources: {
        topo: {
          type: "raster",
          tiles: ["a", "b", "c"].map((s) => `https://${s}.tile.opentopomap.org/{z}/{x}/{y}.png`),
          tileSize: 256,
          maxzoom: 17,
          attribution: TOPO_ATTR,
        },
        satellite: {
          type: "raster",
          tiles: ["https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"],
          tileSize: 256,
          maxzoom: 19,
          attribution: "Imagery © Esri, Maxar, Earthstar Geographics",
        },
        "terrain-dem": {
          type: "raster-dem",
          tiles: ["https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"],
          tileSize: 256,
          maxzoom: 15,
          encoding: "terrarium",
          attribution: "Terrain: Mapzen / AWS Open Data",
        },
        "hillshade-dem": {
          type: "raster-dem",
          tiles: ["https://s3.amazonaws.com/elevation-tiles-prod/terrarium/{z}/{x}/{y}.png"],
          tileSize: 256,
          maxzoom: 15,
          encoding: "terrarium",
        },
      },
      layers: [
        { id: "bg", type: "background", paint: { "background-color": "#0f172a" } },
        { id: "topo", type: "raster", source: "topo", layout: { visibility: topo ? "visible" : "none" } },
        { id: "satellite", type: "raster", source: "satellite", layout: { visibility: topo ? "none" : "visible" } },
        {
          id: "hillshade", type: "hillshade", source: "hillshade-dem",
          paint: { "hillshade-shadow-color": "#0f172a", "hillshade-exaggeration": 0.2 },
        },
      ],
      terrain: TERRAIN,
    };
  }

  class ViewControl {
    constructor(api) { this.api = api; }
    onAdd() {
      const el = document.createElement("div");
      el.className = "maplibregl-ctrl maplibregl-ctrl-group st-view-ctrl";
      const mk = (label, title, fn) => {
        const b = document.createElement("button");
        b.type = "button"; b.title = title; b.textContent = label;
        b.style.cssText = "width:auto;padding:0 8px;font:600 12px system-ui;color:#0f172a;background:#fff;";
        b.addEventListener("click", fn);
        el.appendChild(b);
        return b;
      };
      this.btn3d = mk("2D", "Toggle 2D / 3D", () => this.api.toggle3D());
      this.btnBase = mk("🛰", "Satellite / relief map", () => this.api.toggleBasemap());
      this.btnRot = mk("⟳ 360°", "Rotate 360°", () => this.api.toggleRotate());
      mk("N", "Reset compass (north up)", () => this.api.resetNorth());
      this.el = el;
      return el;
    }
    onRemove() { this.el.remove(); }
  }

  function create(containerId, opts = {}) {
    let basemap = opts.basemap || "topo";
    const map = new maplibregl.Map({
      container: containerId,
      style: style(basemap),
      center: opts.center || KG_CENTER,
      zoom: opts.zoom || 6,
      pitch: opts.pitch ?? 60,
      bearing: opts.bearing ?? -15,
      maxPitch: 80,
      attributionControl: { compact: false },
    });
    let is3D = true;
    let rotating = false;
    let rafId = null;

    const api = {
      map,
      is3D: () => is3D,
      toggle3D() {
        is3D = !is3D;
        if (is3D) {
          map.setTerrain(TERRAIN);
          map.easeTo({ pitch: 60, duration: 800 });
        } else {
          map.setTerrain(null);
          map.easeTo({ pitch: 0, bearing: 0, duration: 800 });
        }
        if (ctrl.btn3d) ctrl.btn3d.textContent = is3D ? "2D" : "3D";
      },
      toggleRotate() {
        rotating = !rotating;
        if (!rotating) { cancelAnimationFrame(rafId); return; }
        let last = performance.now();
        let turned = 0;
        const step = (t) => {
          if (!rotating) return;
          const delta = ((t - last) / 1000) * 30; // 30°/s -> 12 s for a full turn
          last = t;
          turned += delta;
          map.setBearing((map.getBearing() + delta) % 360);
          if (turned >= 360) { rotating = false; return; }
          rafId = requestAnimationFrame(step);
        };
        rafId = requestAnimationFrame(step);
      },
      basemap: () => basemap,
      toggleBasemap() {
        basemap = basemap === "topo" ? "satellite" : "topo";
        map.setLayoutProperty("topo", "visibility", basemap === "topo" ? "visible" : "none");
        map.setLayoutProperty("satellite", "visibility", basemap === "satellite" ? "visible" : "none");
        if (ctrl.btnBase) ctrl.btnBase.textContent = basemap === "topo" ? "🛰" : "⛰";
      },
      resetNorth() { map.easeTo({ bearing: 0, pitch: is3D ? 60 : 0, duration: 700 }); },
      flyToBbox(bbox, extra = {}) {
        if (!bbox) return;
        map.fitBounds([[bbox[0], bbox[1]], [bbox[2], bbox[3]]], {
          padding: extra.padding ?? 60, pitch: is3D ? 60 : 0, bearing: extra.bearing ?? -20, duration: 2500, maxZoom: 14,
        });
      },
      flyToPoint(lon, lat, zoom = 14) {
        map.flyTo({ center: [lon, lat], zoom, pitch: is3D ? 65 : 0, bearing: map.getBearing(), speed: 0.9, curve: 1.6, essential: true });
      },
      /** Add or update a GeoJSON source + layers in one call. */
      upsertGeoJSON(id, data, layers) {
        const src = map.getSource(id);
        if (src) { src.setData(data); return; }
        map.addSource(id, { type: "geojson", data });
        (layers || []).forEach((l) => map.addLayer({ ...l, source: id }));
      },
    };

    map.addControl(new maplibregl.NavigationControl({ visualizePitch: true, showCompass: true }), "top-right");
    map.addControl(new maplibregl.FullscreenControl(), "top-right");
    map.addControl(new maplibregl.ScaleControl({ unit: "metric" }), "bottom-left");
    const ctrl = new ViewControl(api);
    map.addControl(ctrl, "top-right");
    map.on("load", () => {
      if (map.setSky) {
        try {
          map.setSky({ "sky-color": "#1e3a5f", "horizon-color": "#9cc3e6", "fog-color": "#c8dcef", "sky-horizon-blend": 0.5 });
        } catch (e) { /* older MapLibre */ }
      }
    });
    return api;
  }

  /** Builds a <div> marker with a colour by status. */
  const STATUS_COLORS = {
    active: "#22c55e", draft: "#94a3b8", overdue_user: "#eab308", overdue_contact: "#f97316",
    alert_rescue: "#ef4444", returned: "#3b82f6", cancelled: "#64748b",
  };
  function markerEl(color, pulse) {
    const el = document.createElement("div");
    el.className = "st-marker" + (pulse ? " st-pulse" : "");
    el.style.cssText = `width:18px;height:18px;border-radius:50%;background:${color};border:3px solid #fff;box-shadow:0 0 0 2px rgba(0,0,0,.35);cursor:pointer;`;
    return el;
  }

  const PERSON_SVG = '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="4.8" r="2.7"/>' +
    '<path d="M12 8.6c-2.3 0-4.1 1.7-4.1 3.8v4.1h2.2V22h3.8v-5.5h2.2v-4.1c0-2.1-1.8-3.8-4.1-3.8z"/></svg>';

  /** A person on the map: big round icon with the name always shown above; SOS gets a pulsing red halo. */
  function personEl(name, color, sos) {
    const el = document.createElement("div");
    el.className = "st-person" + (sos ? " sos" : "");
    const label = document.createElement("div");
    label.className = "st-person-label";
    label.textContent = name;
    const icon = document.createElement("div");
    icon.className = "st-person-icon";
    icon.style.background = color;
    icon.innerHTML = PERSON_SVG;
    el.append(label, icon);
    return el;
  }

  /** Moves a marker smoothly to [lon, lat] instead of jumping (positions arrive every few seconds). */
  function moveSmooth(marker, to, ms) {
    const from = marker.getLngLat();
    if (marker._anim) cancelAnimationFrame(marker._anim);
    const d = Math.abs(from.lng - to[0]) + Math.abs(from.lat - to[1]);
    if (d < 1e-7 || d > 0.5) { marker.setLngLat(to); return; } // nothing to animate / teleport
    const t0 = performance.now(), dur = ms || 1200;
    const step = (now) => {
      const k = Math.min(1, (now - t0) / dur), e = k * (2 - k);
      marker.setLngLat([from.lng + (to[0] - from.lng) * e, from.lat + (to[1] - from.lat) * e]);
      if (k < 1) marker._anim = requestAnimationFrame(step); else marker._anim = null;
    };
    marker._anim = requestAnimationFrame(step);
  }

  global.SafeTrekMap = { create, markerEl, personEl, moveSmooth, PERSON_SVG, STATUS_COLORS, KG_CENTER };
})(window);
