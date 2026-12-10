"""Reference numbers for NightscoutBackfillTests (xDrip Tests/NightscoutFollowerGapFillTests.swift).

A Python port of NightscoutBackfill.thin and of the readings stage of NightscoutBackfillEngine
(xDrip/Managers/Nightscout/NightscoutSyncManager.swift). Run: python3 tools/nightscout_backfill_reference.py
"""
# Python port of NightscoutBackfill.thin and the readings stage of NightscoutBackfillEngine (test numbers)
def thin(readings, after, interval):
    kept=[]; anchor=after
    for ts,payload in readings:
        if payload is None: continue
        if anchor is not None and ts-anchor < interval: continue
        kept.append(ts); anchor=ts
    return kept

print("thin A", thin([(t,1) for t in [0,60,285,300,570,600,900]], None, 285))
print("thin B", thin([(t,1) for t in [0,60,285,300,570,600,900]], -100, 285))
print("thin C", thin([(0,1),(285,None),(300,1)], None, 285))

def run(readings, interval, limit=300, start_cursor=-0.001, through=10**9, fail_calls=(), cursor=None, last_sent=None, sent=0):
    cursor = start_cursor if cursor is None else cursor
    sizes=[]; calls=0
    while True:
        window=[r for r in readings if cursor < r[0] <= through][:limit]
        if not window: break
        planned=thin(window, last_sent, interval)
        if planned:
            calls+=1
            ok = calls not in fail_calls
            if not ok:
                calls+=1  # retry
                ok = calls not in fail_calls
            if not ok:
                return dict(outcome="failed", sent=sent, cursor=cursor, last_sent=last_sent, sizes=sizes, calls=calls)
            sizes.append(len(planned)); sent+=len(planned); last_sent=planned[-1]
        cursor=window[-1][0]
        if len(window)<limit: break
    return dict(outcome="ok", sent=sent, cursor=cursor, last_sent=last_sent, sizes=sizes, calls=calls)

R=[(i*60, 1) for i in range(700)]
print("A", run(R,45))
print("B", run(R,285))
print("E 300", run(R[:300],45))
print("C fail 2nd window (calls 2 and 3)", run(R,45,fail_calls=(2,3)))
mid=run(R,45,fail_calls=(2,3))
print("C resume", run(R,45,cursor=mid["cursor"],last_sent=mid["last_sent"],sent=mid["sent"]))
print("D", run([(i*60, None if i in (3,4) else 1) for i in range(10)], 0))
