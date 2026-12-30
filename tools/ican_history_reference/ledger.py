#!/usr/bin/env python3
"""A Python port of the fork's `ICanHistoryLedger` (`ICanProtocol.swift`): the scenarios of
`ICanHistoryLedgerTests` in `xDrip Tests/ICanProtocolTests.swift` with the numbers they expect.

    python3 tools/ican_history_reference/ledger.py

Times are seconds from the start of a scenario. The backoff and the choice of the request start are
Glucy's (`ICanHealthHistoryPolicy.slotRetryDelayMs` / `dueRecoveryStart`, verified by `run.py`).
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

    def trim(self, floor, interval):
        # a trimmed hole keeps its request start at the floor, which is `first + interval - 1`
        self.holes = [Hole(max(h.first, floor - interval + 1), h.last, h.retry) for h in self.holes if h.last >= floor]

    def next_start(self, interval, counter, floor, now, tail_above=-1):
        if self.earlier is not None and self.earlier.due(now) and (self.newest < 0 or self.lowest > floor):
            return floor if floor <= counter else None
        candidates = [h.start(interval) for h in self.holes if h.retry.due(now)]
        if self.newest >= 0 and counter >= self.newest + interval and self.newest + interval > tail_above:
            candidates.append(self.newest + interval)
        return due_recovery_start(candidates, interval, counter)

    def answered(self, start, through, floor, interval, counter, now):
        if start <= floor:
            self.earlier = None
        for hole in self.holes:
            if hole.start(interval) >= start and hole.first <= through:
                hole.retry.fail(hole.start(interval), counter, now)

    def refused(self, start, through, floor, interval, counter, now):
        if start <= floor and self.earlier is not None:
            self.earlier.fail(floor, counter, now)
        for hole in self.holes:
            if hole.start(interval) >= start and hole.first <= through:
                hole.retry.fail(hole.start(interval), counter, now)

    def interrupted(self, start, floor, received):
        if start <= floor and received:
            self.earlier = None

    def state(self):
        return "lowest=%d newest=%d holes=%s earlier=%s" % (
            self.lowest, self.newest, self.holes,
            None if self.earlier is None else (self.earlier.attempts, self.earlier.not_before))


def filled(*sequences, interval=3):
    ledger = Ledger()
    for sequence in sequences:
        ledger.record(sequence, interval)
    return ledger


def main():
    ledger = filled(300)
    print("first reading:", ledger.state(), "next", ledger.next_start(3, 300, 3, 0))

    ledger = filled(297)
    ledger.answered(3, 297, 3, 3, 297, 0)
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
    ledger.interrupted(3, 3, received=False)
    print("cut with nothing:", ledger.state())
    ledger.interrupted(3, 3, received=True)
    print("cut with records:", ledger.state())
    ledger = filled(600)
    ledger.refused(3, 600, 3, 3, 600, 0)
    print("refused:", ledger.state(), "next at 1799", ledger.next_start(3, 600, 3, 1799),
          "next at 1800", ledger.next_start(3, 600, 3, 1800))

    ledger = filled(297)
    ledger.answered(3, 297, 3, 3, 297, 0)
    ledger.record(309, 3)
    ledger.answered(300, 309, 3, 3, 309, 100)
    hole = ledger.holes[0]
    print("backoff:", hole, hole.retry.attempts, hole.retry.not_before,
          "next at 159", ledger.next_start(3, 309, 3, 159), "at 160", ledger.next_start(3, 309, 3, 160))

    ledger = filled(30)
    ledger.answered(3, 30, 3, 3, 30, 0)
    ledger.record(39, 3)
    ledger.record(540, 3)
    ledger.record(549, 3)
    print("old and recent:", ledger.holes, "next", ledger.next_start(3, 552, 3, 0))
    ledger.answered(543, 552, 3, 3, 552, 0)
    print("after the recent one:", "next", ledger.next_start(3, 552, 3, 0),
          "tail answered", ledger.next_start(3, 552, 3, 0, tail_above=552))

    ledger = filled(297)
    ledger.answered(3, 297, 3, 3, 297, 0)
    print("tail:", ledger.next_start(3, 303, 3, 0), "none:", ledger.next_start(3, 299, 3, 0),
          "answered:", ledger.next_start(3, 303, 3, 0, tail_above=303))

    ledger = filled(30)
    ledger.answered(3, 30, 3, 3, 30, 0)
    ledger.record(60, 3)
    ledger.record(1500, 3)
    ledger.trim(1440, 3)
    print("trim at 1440:", ledger.holes, "start", ledger.holes[0].start(3))
    ledger.trim(2000, 3)
    print("trim at 2000:", ledger.holes)


if __name__ == "__main__":
    main()
