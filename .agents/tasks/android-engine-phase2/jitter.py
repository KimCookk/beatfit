#!/usr/bin/env python3
"""Tick jitter from RepEngine logcat (threadtime). usage: jitter.py LOG START_HH:MM:SS END_HH:MM:SS [label]
late_us   = fire_ns - sched_ns (how late the tick ran after its scheduled monotonic deadline)
interval error = (fire[i]-fire[i-1]) - (sched[i]-sched[i-1]) between consecutive tick lines."""
import re, sys, statistics
log, t0, t1 = sys.argv[1], sys.argv[2], sys.argv[3]
label = sys.argv[4] if len(sys.argv) > 4 else ""
pat = re.compile(r'^\d\d-\d\d (\d\d:\d\d:\d\d)\.\d+ .* tick src=(\S+) sched_ns=(\d+) fire_ns=(\d+) late_us=(-?\d+)')
rows = []
for line in open(log, encoding='utf-8', errors='replace'):
    m = pat.match(line)
    if m and t0 <= m.group(1) < t1:
        rows.append((int(m.group(3)), int(m.group(4)), int(m.group(5))))
def pct(v, p):
    v = sorted(v); return v[min(len(v) - 1, int(round(p / 100 * (len(v) - 1))))]
late = [r[2] for r in rows]
iv = [((rows[i][1] - rows[i-1][1]) - (rows[i][0] - rows[i-1][0])) / 1000 for i in range(1, len(rows))]
print(f"[{label}] window {t0}-{t1} ticks={len(rows)}")
if rows:
    print(f"  late_us (fire - scheduled): mean={statistics.mean(late):.0f} p95={pct(late,95)} max={max(late)} min={min(late)}")
    print(f"  interval error us (actual - scheduled spacing): mean={statistics.mean(iv):.0f} p95abs={pct([abs(x) for x in iv],95):.0f} maxabs={max(abs(x) for x in iv):.0f}")
    print(f"  ticks scheduled span: {(rows[-1][0]-rows[0][0])/1e9:.1f}s  expected ticks at 1.0s: {(rows[-1][0]-rows[0][0])/1e9+1:.0f}")
