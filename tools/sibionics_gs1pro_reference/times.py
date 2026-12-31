#!/usr/bin/env python3
"""Python port of the record times of `SibionicsGs1ProPageProcessor` (the fork's own rule, the reference has none), used
for the expected times in `xDrip Tests/SibionicsGs1ProTests.swift`. Times are seconds after the activation. Which records
give a reading is the storage policy's business and not modelled here (record 0 gives none, see run.py)."""

RECORD = 60


def page(state, indexes, last_index, arrival):
    """`state` holds shift, latest_index and latest_time; returns the record times, or None when the page is held."""
    ahead = last_index * RECORD - arrival
    shift = state["shift"]
    if ahead > shift or shift - ahead > RECORD:
        shift = max(0, ahead)
    times = [i * RECORD - shift for i in indexes]
    if any(i > state["latest_index"] and t <= state["latest_time"] for i, t in zip(indexes, times)):
        return None, shift
    state["shift"] = shift
    state["latest_index"], state["latest_time"] = indexes[-1], times[-1]
    return times, shift


def scenario(name, pages):
    state = {"shift": 0, "latest_index": -1, "latest_time": -10 ** 12}
    for indexes, last_index, arrival in pages:
        print(name, indexes, "arrival", arrival, "->", *page(state, indexes, last_index, arrival))


scenario("normal", [([0, 1, 2], 2, 150)])
scenario("ahead", [([99, 100], 100, 5910), ([101], 101, 5971), ([102], 102, 6100)])
scenario("rollback", [([9, 10], 10, 605), ([11], 11, 665 - 3600), ([11], 11, 665)])
