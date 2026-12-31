#!/usr/bin/env python3
"""Numbers for AppearancePolicyTests (xDrip Tests/LiveActivityWarmupTests.swift): a port of the Swift
sunrise equation and schedule in xDrip/Constants/ConstantsAppColors.swift.

With `pip install astral` the sun times are also compared with astral's; they agree within two minutes.
"""

import math
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo


def sine(degrees):
    return math.sin(math.radians(degrees))


def cosine(degrees):
    return math.cos(math.radians(degrees))


def solar_day(noon, latitude, longitude):
    julian_noon = noon.timestamp() / 86400 + 2440587.5
    day_number = round_half_away(julian_noon - 2451545 + longitude / 360)
    mean_time = day_number + 0.0008 - longitude / 360
    anomaly = math.fmod(357.5291 + 0.98560028 * mean_time, 360)
    center = 1.9148 * sine(anomaly) + 0.0200 * sine(2 * anomaly) + 0.0003 * sine(3 * anomaly)
    ecliptic = math.fmod(anomaly + center + 180 + 102.9372, 360)
    transit = 2451545 + mean_time + 0.0053 * sine(anomaly) - 0.0069 * sine(2 * ecliptic)
    sine_declination = sine(ecliptic) * sine(23.4397)
    cosine_declination = math.sqrt(1 - sine_declination * sine_declination)
    cosine_hour_angle = (sine(-0.833) - sine(latitude) * sine_declination) / (cosine(latitude) * cosine_declination)
    if cosine_hour_angle > 1:
        return "down"
    if cosine_hour_angle < -1:
        return "up"
    half_day = math.acos(cosine_hour_angle) / (2 * math.pi)
    return (from_julian(transit - half_day), from_julian(transit + half_day))


def round_half_away(value):
    # Swift's rounded() rounds halves away from zero.
    return math.floor(abs(value) + 0.5) * (1 if value >= 0 else -1)


def from_julian(julian):
    return datetime.fromtimestamp((julian - 2440587.5) * 86400, timezone.utc)


def show(moment, zone):
    return moment.astimezone(zone).strftime("%Y-%m-%d %H:%M")


PLACES = {
    "kyiv": (50.45, 30.52, "Europe/Kyiv"),
    "sydney": (-33.87, 151.21, "Australia/Sydney"),
    "tromso": (69.65, 18.96, "Europe/Oslo"),
}


def main():
    try:
        from astral import Observer
        from astral.sun import sunrise, sunset
    except ImportError:
        sunrise = sunset = None
    for name, date in [("kyiv", "2026-12-31"), ("kyiv", "2027-06-21"), ("sydney", "2027-01-01"), ("tromso", "2027-06-21"),
                       ("tromso", "2026-12-31")]:
        latitude, longitude, zone_name = PLACES[name]
        zone = ZoneInfo(zone_name)
        noon = datetime.fromisoformat(date + "T12:00:00").replace(tzinfo=zone)
        result = solar_day(noon, latitude, longitude)
        if isinstance(result, str):
            print(name, date, "sun always", result)
            continue
        print(name, date, "rise", show(result[0], zone), int(result[0].timestamp()), "set", show(result[1], zone),
              int(result[1].timestamp()))
        if sunrise:
            observer = Observer(latitude=latitude, longitude=longitude)
            rise = sunrise(observer, date=noon.date(), tzinfo=zone)
            dusk = sunset(observer, date=noon.date(), tzinfo=zone)
            print("  astral differs by", round((result[0] - rise).total_seconds()), "s and",
                  round((result[1] - dusk).total_seconds()), "s")

    # Custom hours and next changes in Kyiv.
    zone = ZoneInfo("Europe/Kyiv")

    def at(text):
        return datetime.fromisoformat(text).replace(tzinfo=zone)

    def theme(moment, light, dark):
        minutes = moment.hour * 60 + moment.minute
        if light < dark:
            return "light" if light <= minutes < dark else "dark"
        return "light" if light == dark or minutes >= light or minutes < dark else "dark"

    def next_change(moment, light, dark):
        changes = []
        for minutes, name in [(light, "light"), (dark, "dark")]:
            candidate = moment.replace(hour=minutes // 60, minute=minutes % 60, second=0, microsecond=0)
            if candidate <= moment:
                candidate += timedelta(days=1)
            changes.append((candidate, name))
        return min(changes)

    for text, light, dark in [("2027-01-01T06:59", 420, 1260), ("2027-01-01T07:00", 420, 1260),
                              ("2027-01-01T20:59", 420, 1260), ("2027-01-01T21:00", 420, 1260),
                              ("2027-01-01T23:30", 1320, 360), ("2027-01-01T12:00", 1320, 360),
                              ("2027-01-01T12:00", 480, 480)]:
        moment = at(text)
        line = f"custom {text} light {light} dark {dark}: {theme(moment, light, dark)}"
        if light != dark:
            change = next_change(moment, light, dark)
            line += f", next {show(change[0], zone)} {change[1]} ({int(change[0].timestamp())})"
        print(line)
    print("epochs", {text: int(at(text).timestamp()) for text in
                     ["2027-01-01T12:00", "2027-01-01T06:00", "2027-01-01T22:00", "2026-12-31T12:00", "2026-12-31T20:00"]})


if __name__ == "__main__":
    main()
