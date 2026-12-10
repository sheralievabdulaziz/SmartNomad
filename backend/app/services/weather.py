"""Weather via Open-Meteo (free, no API key) with an offline estimate fallback."""
from __future__ import annotations

import logging
import threading
import time
from datetime import datetime, timedelta

import httpx

from app.config import get_settings
from app.services.sun import KG_TZ, sun_times
from app.utils import iso_utc, utcnow

log = logging.getLogger("safetrek.weather")
_cache: dict[tuple, tuple[float, dict]] = {}
_cache_lock = threading.Lock()

WMO = {
    0: ("Ачык асман", "Ясно", "Clear sky"),
    1: ("Негизинен ачык", "Преимущественно ясно", "Mainly clear"),
    2: ("Жарым-жартылай булуттуу", "Переменная облачность", "Partly cloudy"),
    3: ("Булуттуу", "Пасмурно", "Overcast"),
    45: ("Туман", "Туман", "Fog"), 48: ("Кыраулуу туман", "Изморозь, туман", "Rime fog"),
    51: ("Майда жаан", "Морось", "Light drizzle"), 53: ("Майда жаан", "Морось", "Drizzle"),
    55: ("Катуу майда жаан", "Сильная морось", "Dense drizzle"),
    61: ("Жеңил жаан", "Небольшой дождь", "Light rain"), 63: ("Жаан", "Дождь", "Rain"),
    65: ("Нөшөрлөгөн жаан", "Сильный дождь", "Heavy rain"),
    66: ("Муздак жаан", "Ледяной дождь", "Freezing rain"), 67: ("Катуу муздак жаан", "Сильный ледяной дождь", "Heavy freezing rain"),
    71: ("Жеңил кар", "Небольшой снег", "Light snow"), 73: ("Кар", "Снег", "Snow"), 75: ("Калың кар", "Сильный снег", "Heavy snow"),
    77: ("Кар бүртүкчөлөрү", "Снежная крупа", "Snow grains"),
    80: ("Жаан нөшөрү", "Ливень", "Rain showers"), 81: ("Жаан нөшөрү", "Ливень", "Rain showers"),
    82: ("Катуу нөшөр", "Сильный ливень", "Violent rain showers"),
    85: ("Кар нөшөрү", "Снегопад", "Snow showers"), 86: ("Катуу кар нөшөрү", "Сильный снегопад", "Heavy snow showers"),
    95: ("Чагылган", "Гроза", "Thunderstorm"), 96: ("Мөндүрлүү чагылган", "Гроза с градом", "Thunderstorm with hail"),
    99: ("Катуу мөндүрлүү чагылган", "Сильная гроза с градом", "Severe thunderstorm with hail"),
}


def describe(code: int | None) -> dict:
    ky, ru, en = WMO.get(int(code) if code is not None else -1, ("Белгисиз", "Неизвестно", "Unknown"))
    return {"ky": ky, "ru": ru, "en": en}


# Rough monthly mean daily max/min at ~800 m (Bishkek). Used ONLY for the offline estimate.
_CLIMATE = {1: (3, -8), 2: (5, -6), 3: (12, 1), 4: (19, 7), 5: (24, 12), 6: (29, 16),
            7: (32, 18), 8: (31, 17), 9: (26, 12), 10: (18, 5), 11: (10, -1), 12: (4, -6)}
_LAPSE = 6.5 / 1000  # °C per metre


def _estimate(lat: float, lon: float, elevation: float | None, days: int) -> dict:
    elev = elevation if elevation is not None else 2000.0
    today = datetime.now(KG_TZ).date()
    daily = []
    for i in range(days):
        d = today + timedelta(days=i)
        tmax, tmin = _CLIMATE[d.month]
        corr = (elev - 800) * _LAPSE
        st = sun_times(lat, lon, d, elev)
        daily.append({
            "date": d.isoformat(), "temp_max_c": round(tmax - corr, 1), "temp_min_c": round(tmin - corr, 1),
            "precipitation_sum_mm": None, "precipitation_probability_max": None, "wind_speed_max_kmh": None,
            "wind_gusts_max_kmh": None, "weather_code": None, "description": describe(None),
            "sunrise_local": st["sunrise_local"], "sunset_local": st["sunset_local"],
            "sunrise_utc": st["sunrise_utc"], "sunset_utc": st["sunset_utc"],
        })
    t = daily[0]
    return {
        "source": "offline_estimate",
        "warning": "No live forecast — climatological estimate with altitude correction. Check the forecast before you go.",
        "location": {"lat": lat, "lon": lon, "elevation_m": elev},
        "timezone": "Asia/Bishkek",
        "fetched_at": iso_utc(utcnow()),
        "current": {
            "temperature_c": round((t["temp_max_c"] + t["temp_min_c"]) / 2, 1), "apparent_temperature_c": None,
            "wind_speed_kmh": None, "wind_gusts_kmh": None, "precipitation_mm": None, "weather_code": None,
            "description": describe(None),
        },
        "daily": daily,
    }


def _local_to_utc(s: str | None) -> str | None:
    return iso_utc(datetime.fromisoformat(s).replace(tzinfo=KG_TZ)) if s else None


def _parse(raw: dict, lat: float, lon: float, elevation: float | None) -> dict:
    cur = raw.get("current", {})
    d = raw.get("daily", {})
    daily = []
    for i, day in enumerate(d.get("time", [])):
        def g(key, _i=i):
            arr = d.get(key) or []
            return arr[_i] if _i < len(arr) else None

        sr, ss = g("sunrise"), g("sunset")
        daily.append({
            "date": day, "temp_max_c": g("temperature_2m_max"), "temp_min_c": g("temperature_2m_min"),
            "precipitation_sum_mm": g("precipitation_sum"),
            "precipitation_probability_max": g("precipitation_probability_max"),
            "wind_speed_max_kmh": g("wind_speed_10m_max"), "wind_gusts_max_kmh": g("wind_gusts_10m_max"),
            "weather_code": g("weather_code"), "description": describe(g("weather_code")),
            "sunrise_local": sr[11:16] if sr else None, "sunset_local": ss[11:16] if ss else None,
            "sunrise_utc": _local_to_utc(sr), "sunset_utc": _local_to_utc(ss),
        })
    return {
        "source": "open-meteo",
        "attribution": "Weather data by Open-Meteo.com (CC BY 4.0)",
        "location": {"lat": lat, "lon": lon, "elevation_m": raw.get("elevation", elevation)},
        "timezone": raw.get("timezone", "Asia/Bishkek"),
        "fetched_at": iso_utc(utcnow()),
        "current": {
            "temperature_c": cur.get("temperature_2m"), "apparent_temperature_c": cur.get("apparent_temperature"),
            "wind_speed_kmh": cur.get("wind_speed_10m"), "wind_gusts_kmh": cur.get("wind_gusts_10m"),
            "precipitation_mm": cur.get("precipitation"), "weather_code": cur.get("weather_code"),
            "description": describe(cur.get("weather_code")),
        },
        "daily": daily,
    }


def fetch_open_meteo(lat: float, lon: float, elevation: float | None, days: int) -> dict:
    s = get_settings()
    params = {
        "latitude": round(lat, 4), "longitude": round(lon, 4), "timezone": "Asia/Bishkek", "forecast_days": days,
        "wind_speed_unit": "kmh",
        "current": "temperature_2m,apparent_temperature,precipitation,weather_code,wind_speed_10m,wind_gusts_10m",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,precipitation_probability_max,"
                 "wind_speed_10m_max,wind_gusts_10m_max,sunrise,sunset",
    }
    if elevation is not None:
        params["elevation"] = round(elevation)
    r = httpx.get(s.open_meteo_url, params=params, timeout=10)
    r.raise_for_status()
    return r.json()


def get_weather(lat: float, lon: float, elevation: float | None = None, days: int = 3) -> dict:
    s = get_settings()
    days = max(1, min(days, 7))
    key = (round(lat, 2), round(lon, 2), round(elevation or 0, -2), days)
    now = time.monotonic()
    with _cache_lock:
        hit = _cache.get(key)
        if hit and now - hit[0] < s.weather_cache_minutes * 60:
            return hit[1]
    if s.weather_offline:
        result = _estimate(lat, lon, elevation, days)
    else:
        try:
            result = _parse(fetch_open_meteo(lat, lon, elevation, days), lat, lon, elevation)
        except (httpx.HTTPError, ValueError, KeyError) as exc:
            log.warning("Open-Meteo unavailable (%s) — using offline estimate", type(exc).__name__)
            result = _estimate(lat, lon, elevation, days)
            result["error"] = f"open-meteo unavailable: {type(exc).__name__}"
    result["summary"] = summarize(result)
    with _cache_lock:
        _cache[key] = (now, result)
    return result


def summarize(w: dict) -> dict:
    """Numbers the risk engine uses (worst values over the first 2 days)."""
    days = w.get("daily", [])[:2]
    vals = lambda k: [d[k] for d in days if d.get(k) is not None]  # noqa: E731
    cur = w.get("current", {})
    winds = vals("wind_gusts_max_kmh") or vals("wind_speed_max_kmh")
    if cur.get("wind_gusts_kmh") is not None:
        winds.append(cur["wind_gusts_kmh"])
    codes = vals("weather_code") + ([cur["weather_code"]] if cur.get("weather_code") is not None else [])
    return {
        "max_wind_kmh": max(winds) if winds else None,
        "max_precipitation_mm": max(vals("precipitation_sum_mm")) if vals("precipitation_sum_mm") else None,
        "min_temp_c": min(vals("temp_min_c")) if vals("temp_min_c") else None,
        "max_temp_c": max(vals("temp_max_c")) if vals("temp_max_c") else None,
        "worst_weather_code": max(codes) if codes else None,
        "sunset_local": days[0].get("sunset_local") if days else None,
        "sunset_utc": days[0].get("sunset_utc") if days else None,
        "sunrise_local": days[0].get("sunrise_local") if days else None,
        "is_estimate": w.get("source") != "open-meteo",
    }


def clear_cache() -> None:
    with _cache_lock:
        _cache.clear()


