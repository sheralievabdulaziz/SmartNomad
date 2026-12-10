"""Offline sunrise/sunset (NOAA solar equations) — works without network for offline packages."""
from __future__ import annotations

import math
from datetime import date, datetime, timedelta, timezone

KG_TZ = timezone(timedelta(hours=6), "Asia/Bishkek")  # Kyrgyzstan: UTC+6, no DST


def _sun_event(d: date, lat: float, lon: float, rising: bool, elevation_m: float = 0.0) -> datetime | None:
    n = d.timetuple().tm_yday
    gamma = 2 * math.pi / 365 * (n - 1 + 0.5)
    eqtime = 229.18 * (0.000075 + 0.001868 * math.cos(gamma) - 0.032077 * math.sin(gamma)
                       - 0.014615 * math.cos(2 * gamma) - 0.040849 * math.sin(2 * gamma))
    decl = (0.006918 - 0.399912 * math.cos(gamma) + 0.070257 * math.sin(gamma) - 0.006758 * math.cos(2 * gamma)
            + 0.000907 * math.sin(2 * gamma) - 0.002697 * math.cos(3 * gamma) + 0.00148 * math.sin(3 * gamma))
    # standard refraction 0.833°, plus horizon dip for observers above sea level
    zenith = math.radians(90.833 + 0.0347 * math.sqrt(max(0.0, elevation_m)))
    lat_r = math.radians(lat)
    cos_ha = (math.cos(zenith) / (math.cos(lat_r) * math.cos(decl))) - math.tan(lat_r) * math.tan(decl)
    if cos_ha < -1 or cos_ha > 1:
        return None  # polar day/night
    ha = math.degrees(math.acos(cos_ha))
    minutes = 720 - 4 * (lon + (ha if rising else -ha)) - eqtime
    return (datetime(d.year, d.month, d.day, tzinfo=timezone.utc) + timedelta(minutes=minutes)).replace(microsecond=0)


def sun_times(lat: float, lon: float, d: date, elevation_m: float = 0.0) -> dict:
    rise = _sun_event(d, lat, lon, True, elevation_m)
    sset = _sun_event(d, lat, lon, False, elevation_m)
    return {
        "date": d.isoformat(),
        "sunrise_utc": rise.isoformat().replace("+00:00", "Z") if rise else None,
        "sunset_utc": sset.isoformat().replace("+00:00", "Z") if sset else None,
        "sunrise_local": rise.astimezone(KG_TZ).strftime("%H:%M") if rise else None,
        "sunset_local": sset.astimezone(KG_TZ).strftime("%H:%M") if sset else None,
        "daylight_hours": round((sset - rise).total_seconds() / 3600, 2) if rise and sset else None,
    }
