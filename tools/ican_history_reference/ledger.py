#!/usr/bin/env python3
"""A Python port of the fork's `ICanHistoryLedger` (`ICanProtocol.swift`): the scenarios of
`ICanHistoryLedgerTests` in `xDrip Tests/ICanProtocolTests.swift` with the numbers they expect.

    python3 tools/ican_history_reference/ledger.py

Times are seconds from the start of a scenario. The backoff and the choice of the request start are
Glucy's (`ICanHealthHistoryPolicy.slotRetryDelayMs` / `dueRecoveryStart`, verified by `run.py`).
The order of the requests is the fork's: the last 24 hours first (`floor`), then older holes, then
the rest of the session from its first reading (`older`).
"""

RECENT_MINUTES = 60


def delay(sequence, current, failures):
    recent = sequence <= current and current - sequence <= RECENT_MINUTES
    base, cap = (60, 300) if recent else (1800, 86400)
    return min(base << max(0, min(failures - 1, 6)), cap)


def due_recovery_start(candidates, interval, current, due=lambda s: True):
    recent = old = None
    for sequence in candidates:
        if not interval <= sequence <= current or not due(sequence):
            continue
        if current - sequence <= RECENT_MINUTES:
            recent = sequence if recent is None else min(recent, sequence)
        else:
            old = sequence if old is None else min(old, sequence)
    return recent if recent is not None else old


class Retry:
    def __init__(self):
        self.attempts, self.not_before = 0, None

    def due(self, now):
        return self.not_before is None or now >= self.not_before

    def copy(self):
        other = Retry()
        other.attempts, other.not_before = self.attempts, self.not_before
        return other

    def fail(self, sequence, current, now):
        self.attempts += 1
        self.not_before = now + delay(sequence, current, self.attempts)


class Hole:
    def __init__(self, first, last, retry=None):
        self.first, self.last = first, last
        self.retry = retry or Retry()

    def holds_a_reading(self, interval):
        return self.last - self.first + 1 >= 2 * interval - 1

    def start(self, interval):
        return min(self.first + interval - 1, self.last)

    def __repr__(self):
        return "[%d, %d]" % (self.first, self.last)


class Ledger:
    def __init__(self):
        self.lowest = self.newest = -1
        self.holes = []
        self.earlier = Retry()
        self.older = Retry()

    def is_missing(self, sequence):
        if self.newest < 0 or sequence > self.newest or sequence < self.lowest:
            return True
        return any(h.first <= sequence <= h.last for h in self.holes)

    def record(self, sequence, interval):
        if not self.is_missing(sequence):
            return False
        if self.newest < 0:
            self.lowest = self.newest = sequence
        elif sequence > self.newest:
            hole = Hole(self.newest + 1, sequence - 1)
            if hole.holds_a_reading(interval):
                self.holes.append(hole)
            self.newest = sequence
        elif sequence < self.lowest:
            hole = Hole(sequence + 1, self.lowest - 1)
            if hole.holds_a_reading(interval):
                self.holes.insert(0, hole)
            self.lowest = sequence
        else:
            index = next(i for i, h in enumerate(self.holes) if h.first <= sequence <= h.last)
            hole = self.holes.pop(index)
            parts = [Hole(hole.first, sequence - 1, hole.retry), Hole(sequence + 1, hole.last, hole.retry)]
            self.holes[index:index] = [p for p in parts if p.holds_a_reading(interval)]
        return True

    def next_start(self, interval, counter, floor, now, tail_above=-1):
        if self.earlier is not None and self.earlier.due(now) and (self.newest < 0 or self.lowest > floor):
            return floor if floor <= counter else None
        # a gap that reaches back before the window is asked from the window first
        candidates = []
        for hole in self.holes:
            if hole.retry.due(now):
                candidates.append(hole.start(interval))
                if hole.start(interval) < floor <= hole.last:
                    candidates.append(floor)
        if self.newest >= 0 and counter >= self.newest + interval and self.newest + interval > tail_above:
            candidates.append(self.newest + interval)
            if self.newest + interval < floor:
                candidates.append(floor)
        start = due_recovery_start([c for c in candidates if c >= floor], interval, counter)
        if start is None:
            start = due_recovery_start(candidates, interval, counter)
        if start is not None:
            return start
        window_covered = self.earlier is None or (self.newest >= 0 and self.lowest <= floor)
        if (window_covered and self.older is not None and self.older.due(now)
                and (self.newest < 0 or self.lowest > interval) and interval <= counter):
            return interval
        return None

    def fail_holes(self, start, through, interval, counter, now):
        for hole in self.holes:
            if hole.start(interval) >= start and hole.first <= through:
                hole.retry.fail(hole.start(interval), counter, now)

    def forget_holes(self, start, through, floor, interval):
        kept = []
        for hole in self.holes:
            if not (hole.start(interval) >= start and hole.first <= through):
                kept.append(hole)
            elif hole.last >= floor:
                # a cut hole keeps its request start at the floor, which is `first + interval - 1`
                kept.append(Hole(max(hole.first, floor - interval + 1), hole.last, hole.retry))
        self.holes = kept

    def answered(self, start, through, floor, interval, counter, received, now):
        if start <= floor:
            self.earlier = None
        if start <= interval and self.older is not None:
            if received:
                self.older = None
            else:
                self.older.fail(interval, counter, now)
        self.split_holes(start, interval)
        self.fail_holes(start, through, interval, counter, now)
        if received:
            self.forget_holes(start, through, floor, interval)

    def split_holes(self, floor, interval):
        parts = []
        for hole in self.holes:
            if hole.start(interval) < floor <= hole.last:
                parts.append(Hole(hole.first, floor - interval, hole.retry.copy()))
                parts.append(Hole(floor - interval + 1, hole.last, hole.retry.copy()))
            else:
                parts.append(hole)
        self.holes = parts

    def refused(self, start, through, floor, interval, counter, now):
        if start < floor:
            # only what lies before the window waits, the window is still asked for
            if start <= interval and self.older is not None:
                self.older.fail(interval, counter, now)
            self.split_holes(floor, interval)
            for hole in self.holes:
                if start <= hole.start(interval) < floor:
                    hole.retry.fail(hole.start(interval), counter, now)
        else:
            if start <= floor and self.earlier is not None:
                self.earlier.fail(floor, counter, now)
            self.split_holes(start, interval)
            self.fail_holes(start, through, interval, counter, now)

    def interrupted(self, start, floor, interval, counter, received, now):
        if received:
            if start <= floor:
                self.earlier = None
            if start <= interval:
                self.older = None
        elif start < floor:
            self.refused(start, floor - 1, floor, interval, counter, now)

    def state(self):
        def shown(retry):
            return None if retry is None else (retry.attempts, retry.not_before)
        return "lowest=%d newest=%d holes=%s earlier=%s older=%s" % (
            self.lowest, self.newest, self.holes, shown(self.earlier), shown(self.older))


def filled(*sequences, interval=3):
    ledger = Ledger()
    for sequence in sequences:
        ledger.record(sequence, interval)
    return ledger


def answered_up_to(newest):
    ledger = filled(newest)
    ledger.answered(3, newest, 3, 3, newest, True, 0)
    return ledger


def main():
    ledger = filled(300)
    print("first reading:", ledger.state(), "next", ledger.next_start(3, 300, 3, 0))

    ledger = answered_up_to(297)
    print("answered first:", ledger.state())
    ledger.record(309, 3)
    print("jump 297 -> 309:", ledger.state(), "next", ledger.next_start(3, 309, 3, 0))
    print("missing:", [s for s in (297, 300, 303, 306, 309) if ledger.is_missing(s)])
    ledger.record(303, 3)
    print("after 303:", ledger.state())
    ledger.record(300, 3)
    print("after 300:", ledger.state())
    ledger.record(306, 3)
    print("after 306:", ledger.state(), "next", ledger.next_start(3, 309, 3, 0))

    ledger = filled(300, 303)
    print("step 3:", ledger.state())
    ledger.record(309, 3)
    print("step 6:", ledger.state())
    ledger = filled(300, 301, interval=1)
    ledger.record(303, 1)
    print("one minute:", ledger.state())

    ledger = filled(300)
    ledger.record(3, 3)
    print("below the lowest:", ledger.state(), "start", ledger.holes[0].start(3), "next", ledger.next_start(3, 300, 3, 0),
          "missing", [s for s in (1, 150, 300) if ledger.is_missing(s)])

    ledger = Ledger()
    ledger.interrupted(3, 3, 3, 1500, False, 0)
    print("cut with nothing:", ledger.state())
    ledger.interrupted(3, 3, 3, 1500, True, 0)
    print("cut with records:", ledger.state())
    ledger = filled(1500)
    ledger.answered(561, 1500, 561, 3, 1500, True, 0)
    ledger.interrupted(3, 561, 3, 1500, False, 0)
    print("cut reaching back with nothing:", ledger.state())
    ledger.interrupted(3, 561, 3, 1500, True, 0)
    print("cut reaching back with records:", ledger.state())

    ledger = filled(600)
    ledger.refused(3, 600, 3, 3, 600, 0)
    print("refused:", ledger.state(), "next at 1799", ledger.next_start(3, 600, 3, 1799),
          "next at 1800", ledger.next_start(3, 600, 3, 1800))
    ledger = filled(1500)
    ledger.answered(561, 1500, 561, 3, 1500, True, 0)
    ledger.record(1800, 3)
    ledger.refused(3, 1800, 561, 3, 1800, 0)
    print("refused reaching back:", ledger.state(), "next", ledger.next_start(3, 1800, 561, 0))

    ledger = answered_up_to(297)
    ledger.record(309, 3)
    ledger.answered(300, 309, 3, 3, 309, True, 100)
    hole = ledger.holes[0]
    print("backoff:", hole, hole.retry.attempts, hole.retry.not_before,
          "next at 159", ledger.next_start(3, 309, 3, 159), "at 160", ledger.next_start(3, 309, 3, 160))

    ledger = answered_up_to(30)
    ledger.record(39, 3)
    ledger.record(540, 3)
    ledger.record(549, 3)
    print("old and recent:", ledger.holes, "next", ledger.next_start(3, 552, 3, 0))
    ledger.answered(543, 552, 3, 3, 552, True, 0)
    print("after the recent one:", "next", ledger.next_start(3, 552, 3, 0),
          "tail answered", ledger.next_start(3, 552, 3, 0, tail_above=552))

    ledger = answered_up_to(297)
    print("tail:", ledger.next_start(3, 303, 3, 0), "none:", ledger.next_start(3, 299, 3, 0),
          "answered:", ledger.next_start(3, 303, 3, 0, tail_above=303))

    # the window is asked first, then the rest of the session
    ledger = filled(2001)
    print("window first:", ledger.next_start(3, 2001, 561, 0))
    for sequence in range(561, 2001, 3):
        ledger.record(sequence, 3)
    ledger.answered(561, 2001, 561, 3, 2001, True, 0)
    print("window answered:", ledger.state(), "next", ledger.next_start(3, 2001, 561, 0))
    ledger.answered(3, 2001, 561, 3, 2001, True, 0)
    print("session answered:", ledger.state(), "next", ledger.next_start(3, 2001, 561, 0))

    ledger = answered_up_to(30)
    for sequence in (600, 900, 1800):
        ledger.record(sequence, 3)
    print("window before older holes:", ledger.holes, "next", ledger.next_start(3, 1800, 561, 0))

    ledger = answered_up_to(30)
    ledger.record(600, 3)
    ledger.record(603, 3)
    print("old hole:", ledger.holes, "next", ledger.next_start(3, 603, 561, 0))
    ledger.answered(33, 603, 561, 3, 603, False, 0)
    print("nothing served:", ledger.holes, ledger.holes[0].retry.attempts, ledger.holes[0].retry.not_before)
    ledger = answered_up_to(30)
    for sequence in range(600, 901, 3):
        ledger.record(sequence, 3)
    print("before the window:", ledger.holes, "next", ledger.next_start(3, 900, 561, 0))
    ledger.answered(561, 900, 561, 3, 900, True, 0)
    print("window answered:", ledger.holes, "next", ledger.next_start(3, 900, 561, 0))
    ledger.answered(33, 900, 561, 3, 900, True, 0)
    print("older answered:", ledger.holes, [(h.retry.attempts, h.retry.not_before) for h in ledger.holes],
          "next at 3599", ledger.next_start(3, 900, 561, 3599), "at 3600", ledger.next_start(3, 900, 561, 3600))

    ledger = filled(1500)
    ledger.answered(561, 1500, 561, 3, 1500, True, 0)
    ledger.answered(3, 1500, 561, 3, 1500, False, 0)
    print("whole session, nothing served:", ledger.state(), "next at 1799", ledger.next_start(3, 1500, 561, 1799),
          "at 1800", ledger.next_start(3, 1500, 561, 1800))

    ledger = filled(1500)
    ledger.answered(561, 1500, 561, 3, 1500, True, 0)
    ledger.record(3000, 3)
    print("gap across the window:", ledger.holes, "next", ledger.next_start(3, 3000, 2001, 0))
    filled_window = Ledger()
    filled_window.__dict__.update(lowest=ledger.lowest, newest=ledger.newest, earlier=None, older=None,
                                  holes=[Hole(h.first, h.last) for h in ledger.holes])
    for sequence in range(2001, 3000, 3):
        filled_window.record(sequence, 3)
    filled_window.answered(2001, 3000, 2001, 3, 3000, True, 0)
    print("window part filled:", filled_window.holes, "next", filled_window.next_start(3, 3000, 2001, 0))
    empty_window = Ledger()
    empty_window.__dict__.update(lowest=ledger.lowest, newest=ledger.newest, earlier=None, older=None,
                                 holes=[Hole(h.first, h.last) for h in ledger.holes])
    empty_window.answered(2001, 3000, 2001, 3, 3000, True, 0)
    print("window part not sent:", empty_window.holes, [(h.retry.attempts, h.retry.not_before) for h in empty_window.holes],
          "next", empty_window.next_start(3, 3000, 2001, 0))
    ledger.refused(1503, 3000, 2001, 3, 3000, 0)
    print("refused across the window:", ledger.holes, [(h.retry.attempts, h.retry.not_before) for h in ledger.holes],
          "next", ledger.next_start(3, 3000, 2001, 0))

    ledger = filled(3)
    print("from the first reading:", ledger.state(), "next", ledger.next_start(3, 3, 3, 0))

    ledger = filled(600)
    print("window moved past the first reading:", ledger.next_start(3, 1500, 660, 0))
    for sequence in range(603, 1503, 3):
        ledger.record(sequence, 3)
    print("window moved past, all recent delivered:", ledger.holes, "next", ledger.next_start(3, 1500, 660, 0))


if __name__ == "__main__":
    main()
