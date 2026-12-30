#!/usr/bin/env python3
"""Python port of the date arithmetic and the notification plan of `CustomReminders.swift`.

The expected numbers in `xDrip Tests/CustomRemindersTests.swift` come from this script (UTC, Gregorian calendar),
as the repository rule says: never guess a numeric expectation. Run `python3 tools/custom_reminders_reference.py`
to print them again.
"""
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo

UTC = timezone.utc
FOLLOW_UPS = [600, 1800, 3600, 6000, 9000]
CHIME_AHEAD = 6
LIMIT = 40
NIGHT_END = 9
FOREVER = float("inf")  # Swift: Date.distantFuture
MIN_PERIOD = 60


def ts(*args):
    return datetime(*args, tzinfo=UTC).timestamp()


def date(t):
    return datetime.fromtimestamp(t, UTC)


def weekday_swift(t):
    """Swift `Calendar.component(.weekday)`: 1 = Sunday ... 7 = Saturday."""
    return (date(t).weekday() + 1) % 7 + 1


class Reminder:
    def __init__(self, id, nextDue, period, **kw):
        self.id = id
        self.title = kw.get("title", "T")
        self.alternateTitle = kw.get("alternateTitle", "")
        self.alternating = kw.get("alternating", False)
        self.alternate = kw.get("alternate", False)
        self.nextDue = nextDue
        self.period = period
        self.enabled = kw.get("enabled", True)
        self.repeating = kw.get("repeating", True)
        self.chimeOnly = kw.get("chimeOnly", False)
        self.weekdays = kw.get("weekdays", True)
        self.weekends = kw.get("weekends", True)
        self.snoozedUntil = kw.get("snoozedUntil")
        self.lastSnoozedFor = kw.get("lastSnoozedFor", 0)
        self.lastFired = kw.get("lastFired")
        self.firedTimes = kw.get("firedTimes", 0)
        self.timeZone = kw.get("timeZone")

    @property
    def step(self):
        return max(MIN_PERIOD, self.period)

    @property
    def alertDate(self):
        return max(self.nextDue, self.snoozedUntil if self.snoozedUntil is not None else self.nextDue)

    def isDue(self, now):
        return self.enabled and self.nextDue <= now

    def allowsDay(self, t):
        if self.weekdays == self.weekends:
            return True
        weekend = weekday_swift(t) in (1, 7)
        return self.weekends if weekend else self.weekdays

    def moved(self, t):
        moves = 0
        while not self.allowsDay(t) and moves < 7:
            t += 86400
            moves += 1
        return t

    def nextScheduledDate(self, now):
        import math
        periods = math.ceil((now - self.nextDue) / self.step)
        return self.moved(self.nextDue + max(1, periods) * self.step)

    def following(self, t):
        return self.moved(t + self.step)

    def oneStepFromNow(self, now):
        return self.moved(now + self.step)

    def scheduleNext(self, t):
        self.nextDue = t
        if self.alternating:
            self.alternate = not self.alternate
        self.snoozedUntil = None

    def snooze(self, interval, now):
        length = max(MIN_PERIOD, interval)
        self.lastSnoozedFor = length
        self.snoozedUntil = now + length if self.isDue(now) else self.nextDue + length

    def acknowledge(self, now, from_now):
        if self.repeating or not self.isDue(now):
            self.scheduleNext(self.oneStepFromNow(now) if from_now else self.nextScheduledDate(now))
        else:
            self.enabled = False
            self.snoozedUntil = None


# --- time zone changes: a period of whole days keeps its time of day (CustomReminder.follow) ---

def follows_the_clock(r):
    return r.step % 86400 == 0


def wall_clock_due(r, zone):
    """`nextDue` as the same day and time of day in `zone`; `r.timeZone` is the zone it was set in."""
    if not follows_the_clock(r) or r.timeZone is None or r.timeZone == zone:
        return r.nextDue
    d = datetime.fromtimestamp(r.nextDue, ZoneInfo(r.timeZone))
    return datetime(d.year, d.month, d.day, d.hour, d.minute, d.second, tzinfo=ZoneInfo(zone)).timestamp()


def stepped(r, t, count, zone):
    if not follows_the_clock(r):
        return t + count * r.step
    # aware datetime arithmetic keeps the time of day across a clock change
    return (datetime.fromtimestamp(t, ZoneInfo(zone)) + timedelta(days=count * int(r.step // 86400))).timestamp()


def next_scheduled_in(r, now, zone):
    import math
    start = wall_clock_due(r, zone)
    periods = max(1, math.floor((now - start) / r.step))
    while stepped(r, start, periods, zone) < now:
        periods += 1
    return stepped(r, start, periods, zone)


def follow(r, zone, now):
    if r.timeZone is None or not follows_the_clock(r):
        r.timeZone = zone
        return
    if r.timeZone == zone:
        return
    moved = wall_clock_due(r, zone)
    if r.nextDue <= now or moved <= now:
        return
    if r.snoozedUntil is not None and r.snoozedUntil > r.nextDue:
        r.snoozedUntil += moved - r.nextDue
    r.nextDue = moved
    r.timeZone = zone


def zone_cases(now):
    kyiv = "Europe/Kyiv"
    london = "Europe/London"
    tokyo = "Asia/Tokyo"
    at = datetime(2026, 12, 8, 22, tzinfo=ZoneInfo(kyiv)).timestamp()
    print("22:00 Kyiv on the 8th: now +", at - now)
    for zone in (london, tokyo):
        r = Reminder("a", at, 86400, timeZone=kyiv)
        follow(r, zone, now)
        print("follow", zone, "-> now +", r.nextDue - now, r.timeZone)
    later = now + 2 * 3600
    r = Reminder("a", at, 86400, timeZone=kyiv)
    follow(r, tokyo, later)
    print("14:00 UTC, follow Tokyo: kept now +", r.nextDue - now, r.timeZone)
    print("  second chime:", stepped(r, wall_clock_due(r, tokyo), 1, tokyo) - now)
    answered = at + 300
    print("  answered at 20:05 UTC, next now +", next_scheduled_in(r, answered, tokyo) - now)
    r = Reminder("a", at - 86400, 86400, timeZone=kyiv)
    follow(r, london, now)
    print("due, follow London: now +", r.nextDue - now, r.timeZone)
    print("  answered now, next now +", next_scheduled_in(r, now, london) - now)
    r = Reminder("a", at, 12 * 3600, timeZone=kyiv)
    follow(r, tokyo, now)
    print("12 h period, follow Tokyo: now +", r.nextDue - now, r.timeZone)
    r = Reminder("a", at, 86400, timeZone=kyiv)
    r.snooze(1800, now)
    print("postponed by 1800: snoozedUntil now +", r.snoozedUntil - now)
    follow(r, london, now)
    print("  follow London:", r.nextDue - now, r.snoozedUntil - now)
    spring = datetime(2027, 3, 27, 22, tzinfo=ZoneInfo(kyiv)).timestamp()
    r = Reminder("a", spring, 86400, timeZone=kyiv)
    print("daily across the spring clock change:", int(spring), "+", next_scheduled_in(r, spring + 1, kyiv) - spring)


def split(period):
    total = max(MIN_PERIOD, round(period))
    for unit, seconds in (("weeks", 604800), ("days", 86400), ("hours", 3600)):
        if total % seconds == 0:
            return total // seconds, unit
    return max(1, round(total / 60)), "minutes"


def delivery(t, paused_until=None, quiet=False):
    """None = paused with no end."""
    if paused_until is not None and paused_until > t:
        if paused_until == FOREVER:
            return None
        t = paused_until
    if quiet and date(t).hour < NIGHT_END:
        t = datetime(date(t).year, date(t).month, date(t).day, NIGHT_END, tzinfo=UTC).timestamp()
    return t


def plan(reminders, now, paused_until=None, quiet=False):
    out = []
    for r in reminders:
        if not r.enabled:
            continue
        if r.chimeOnly:
            due = r.nextDue
            alt = r.alternate
            for index in range(CHIME_AHEAD if r.repeating else 1):
                if index > 0:
                    due = r.following(due)
                other = r.alternateTitle.strip()
                title = other if (r.alternating and alt and other) else r.title
                if r.alternating:
                    alt = not alt
                fire = delivery(due, paused_until, quiet)
                if fire is None or fire <= now:
                    continue
                out.append((fire, f"customReminder.{r.id}.{index}", title, due, False, False))
        else:
            first = delivery(r.alertDate, paused_until, quiet)
            if first is None:
                continue
            for index, offset in enumerate([0] + FOLLOW_UPS):
                fire = delivery(first + offset, paused_until, quiet)
                if fire is None or fire <= now:
                    continue
                out.append((fire, f"customReminder.{r.id}.{index}", r.title, r.nextDue, index > 0, True))
    primary = sorted([o for o in out if not o[4]], key=lambda o: (o[0], o[1]))
    follow = sorted([o for o in out if o[4]], key=lambda o: (o[0], o[1]))
    kept = primary[:LIMIT]
    kept += follow[:max(0, LIMIT - len(kept))]
    return sorted(kept, key=lambda o: (o[0], o[1]))


def advance(r, now, paused_until=None, quiet=False):
    """Returns (firing due date or None). Mutates the reminder like `CustomReminderStore.advance`."""
    if not r.enabled:
        return None
    fire = delivery(r.alertDate, paused_until, quiet)
    if fire is None or fire > now:
        return None
    if r.chimeOnly:
        due = r.nextDue
        r.firedTimes += 1
        r.lastFired = fire
        if r.repeating:
            r.scheduleNext(r.nextScheduledDate(now))
        else:
            r.enabled = False
            r.snoozedUntil = None
        return due
    last = r.lastFired if r.lastFired is not None else float("-inf")
    if last < fire:
        firing = None
        if last < r.nextDue:
            r.firedTimes += 1
            firing = r.nextDue
        r.lastFired = fire
        return firing
    return None


def next_morning(now):
    d = date(now)
    candidate = datetime(d.year, d.month, d.day, 10, tzinfo=UTC)
    if candidate.timestamp() <= now:
        candidate += timedelta(days=1)
    return candidate.timestamp()


def main():
    now = ts(2026, 12, 8, 12)
    print("now", int(now), date(now).strftime("%A"))
    print("--- time zones")
    zone_cases(now)
    print("--- split")
    for period in (5 * 3600, 3 * 86400, 14 * 86400, 7 * 86400, 5400, 30, 36 * 3600):
        print(period, split(period))
    print("--- nextScheduledDate (now + offset)")
    r = Reminder("a", now - 2.5 * 86400, 86400)
    print("overdue 2.5 days, daily:", r.nextScheduledDate(now) - now)
    r = Reminder("a", now + 3 * 3600, 86400)
    print("future 3 h, daily:", r.nextScheduledDate(now) - now)
    r = Reminder("a", now - 86400, 86400)
    print("exactly one period ago:", r.nextScheduledDate(now) - now)
    fri = ts(2026, 12, 11, 9)
    print("friday", date(fri).strftime("%A"), int(fri))
    r = Reminder("a", fri, 86400, weekends=False)
    nxt = r.nextScheduledDate(fri + 1)
    print("weekdays only, after friday 09:00:01 ->", int(nxt), date(nxt).strftime("%A %H:%M"))
    r = Reminder("a", fri, 86400, weekdays=False)
    nxt = r.nextScheduledDate(fri + 1)
    print("weekends only, after friday 09:00:01 ->", int(nxt), date(nxt).strftime("%A %H:%M"))
    r = Reminder("a", fri, 86400, weekdays=False, weekends=False)
    print("neither ->", r.nextScheduledDate(fri + 1) - fri)
    print("--- snooze")
    r = Reminder("a", now - 600, 86400)
    r.snooze(1800, now)
    print("due, snooze 1800:", r.snoozedUntil - now, r.lastSnoozedFor)
    r = Reminder("a", now + 7200, 86400)
    r.snooze(1800, now)
    print("not due, snooze 1800:", r.snoozedUntil - now)
    print("--- acknowledge")
    r = Reminder("a", now - 3600, 86400, alternating=True)
    r.acknowledge(now, False)
    print("keep schedule:", r.nextDue - now, r.alternate, r.snoozedUntil)
    r = Reminder("a", now - 3 * 86400, 86400, alternating=True)
    r.acknowledge(now, True)
    print("from now:", r.nextDue - now, r.alternate)
    r = Reminder("a", now - 3600, 86400, repeating=False)
    r.acknowledge(now, False)
    print("one-off due:", r.enabled)
    r = Reminder("a", now + 3600, 86400, repeating=False)
    r.acknowledge(now, False)
    print("one-off not due:", r.enabled, r.nextDue - now)
    print("--- plan")
    r = Reminder("r1", now + 3600, 86400)
    for o in plan([r], now):
        print(" ", int(o[0] - now), o[1], o[2], int(o[3] - now), o[4], o[5])
    print("quiet night, due 03:30 next day")
    due = ts(2026, 12, 9, 3, 30)
    r = Reminder("r1", due, 86400)
    for o in plan([r], now, quiet=True):
        print(" ", int(o[0]), date(o[0]).strftime("%d %H:%M"), o[1], o[4])
    print("paused until next morning (", int(next_morning(now)), ")")
    r = Reminder("r1", now + 3600, 86400)
    for o in plan([r], now, paused_until=next_morning(now)):
        print(" ", int(o[0]), date(o[0]).strftime("%d %H:%M"), o[1], o[4])
    print("paused forever:", plan([r], now, paused_until=FOREVER))
    print("overdue 2 h:")
    r = Reminder("r1", now - 7200, 86400)
    for o in plan([r], now):
        print(" ", int(o[0] - now), o[1], o[4])
    print("snoozed 30 min while overdue:")
    r = Reminder("r1", now - 7200, 86400, snoozedUntil=now + 1800)
    for o in plan([r], now):
        print(" ", int(o[0] - now), o[1], o[4])
    print("chime repeating alternating:")
    r = Reminder("c1", now + 3600, 86400, chimeOnly=True, alternating=True, alternateTitle="B", title="A")
    for o in plan([r], now):
        print(" ", int(o[0] - now), o[1], o[2])
    print("chime weekdays only from friday 09:00 (now = friday 08:00):")
    fnow = ts(2026, 12, 11, 8)
    r = Reminder("c2", fri, 86400, chimeOnly=True, weekends=False)
    for o in plan([r], fnow):
        print(" ", int(o[0]), date(o[0]).strftime("%a %d %H:%M"), o[1])
    print("chime one-off:")
    r = Reminder("c3", now + 7200, 86400, chimeOnly=True, repeating=False)
    for o in plan([r], now):
        print(" ", int(o[0] - now), o[1])
    print("disabled:", plan([Reminder("d", now + 3600, 86400, enabled=False)], now))
    print("--- cap")
    rs = [Reminder(f"m{i}", now + (i + 1) * 3600, 86400) for i in range(10)]
    p = plan(rs, now)
    print(len(p), sum(1 for o in p if o[4]), "follow-ups; last fire", int(p[-1][0] - now), p[-1][1])
    rs = [Reminder(f"m{i:02d}", now + (i + 1) * 60, 86400) for i in range(50)]
    p = plan(rs, now)
    print(len(p), sum(1 for o in p if o[4]), "follow-ups; last fire", int(p[-1][0] - now), p[-1][1])
    print("--- advance")
    r = Reminder("a", now - 3600, 86400)
    print("fired:", advance(r, now) - now, r.firedTimes, r.lastFired - now)
    print("again:", advance(r, now), r.firedTimes)
    r = Reminder("a", now - 7200, 86400, chimeOnly=True)
    f = advance(r, now)
    print("chime repeating:", f - now, r.firedTimes, r.lastFired - now, r.nextDue - now, r.enabled)
    r = Reminder("a", now - 7200, 86400, chimeOnly=True, repeating=False)
    advance(r, now)
    print("chime one-off:", r.enabled, r.firedTimes)
    r = Reminder("a", now - 3600, 86400, lastFired=now - 3600, firedTimes=1, snoozedUntil=now - 600)
    print("after snooze:", advance(r, now), r.firedTimes, r.lastFired - now)
    r = Reminder("a", ts(2026, 12, 8, 3), 86400)
    n5 = ts(2026, 12, 8, 5)
    print("quiet night 05:00:", advance(r, n5, quiet=True), r.firedTimes)
    n930 = ts(2026, 12, 8, 9, 30)
    f = advance(r, n930, quiet=True)
    print("quiet night 09:30:", int(f), r.firedTimes, int(r.lastFired), "9:00 =", int(ts(2026, 12, 8, 9)))
    print("--- nextMorning")
    print(int(next_morning(now)), int(next_morning(ts(2026, 12, 8, 8))), int(next_morning(ts(2026, 12, 8, 10))))
    print("base epochs: 2026-12-08 12:00 =", int(now), "; 2026-12-09 03:30 =", int(due),
          "; 2026-12-09 10:00 =", int(ts(2026, 12, 9, 10)), "; 2026-12-08 08:00 =", int(ts(2026, 12, 8, 8)),
          "; 2026-12-08 10:00 =", int(ts(2026, 12, 8, 10)), "; 2026-12-14 09:00 =", int(ts(2026, 12, 14, 9)),
          "; 2026-12-12 09:00 =", int(ts(2026, 12, 12, 9)), "; 2026-12-13 09:00 =", int(ts(2026, 12, 13, 9)))


if __name__ == "__main__":
    main()
