# Part B1 timestamps (6 base-100 bytes, rows in revision-id order): purpose-built online mixture vs measured cost.
# usage: python3 -I ts_test.py coder_stream.bin cost.f32
import sys, array, math, calendar, collections
END = 3743139
b = open(sys.argv[1], 'rb').read(END)
c = array.array('f'); c.frombytes(open(sys.argv[2], 'rb').read(END * 4))
lines = []; s = 0
for i, x in enumerate(b):
    if x == 10: lines.append((s, i + 1)); s = i + 1
body = lines[3:]; n = len(body) // 2; B = body[n:]
rows = []
for lo, hi in B:
    L = b[lo:hi]
    if len(L) > 7 and L[6] == 9 and all(0x80 <= v <= 0xe3 for v in L[:6]):
        y, mo, d, s1, s2, s3 = [v - 0x80 for v in L[:6]]
        sec = (s1 * 100 + s2) * 100 + s3
        t = calendar.timegm((2001 + y, 1, 1, 0, 0, 0)) + (mo * 100 + d - 1) * 86400 + sec
        rows.append((t, sum(c[lo:lo + 6]), L[:6]))
    else: break
print('B1 rows %d; undecodable dates %d; example fields %s' % (len(rows), sum(1 for r in rows if r[0] is None), [tuple(v - 0x80 for v in r[2]) for r in rows[:3]]))
rows = [r for r in rows if r[0] is not None]
ts = [r[0] for r in rows]; lo_t = min(ts); hi_t = max(ts) + 1; R = hi_t - lo_t
meas = sum(r[1] for r in rows)
print('range %.1f days; measured %.0f B = %.3f bits each; uniform %.2f bits' % (R / 86400, meas / 8, meas / len(rows), math.log2(R)))
def k2(v, m, s): return math.exp(-abs(v - m) / s) / (2.0 * s + 1.0)
def k1(v, m, s): return math.exp(-(v - m) / s) / (s + 1.0) if v >= m else 0.0
NB = 4096; W = R / NB
cm = [0.5] * NB; tm = 0.5 * NB
sc2 = (5.0, 120.0, 3600.0, 86400.0, 30 * 86400.0); sc1 = (3.0, 30.0, 600.0, 20000.0)
hist = []
ne = 1 + 3 * len(sc2) + 2 * len(sc1) + 1
w = [1.0 / ne] * ne; tot = 0.0; wsum = [0.0] * ne
for t, mb, _ in rows:
    j = min(NB - 1, int((t - lo_t) / W)); e = [cm[j] / tm / W]
    for back in (1, 2, 3):
        m = hist[-back] if len(hist) >= back else None
        for s in sc2: e.append(k2(t, m, s) if m is not None else 0.0)
    for back in (1, 2):
        m = hist[-back] if len(hist) >= back else None
        for s in sc1: e.append(k1(t, m, s) if m is not None else 0.0)
    # linear extrapolation of the last two rows (a bot working at a steady pace)
    e.append(k2(t, 2 * hist[-1] - hist[-2], 4.0) if len(hist) >= 2 else 0.0)
    pr = sum(w[i] * e[i] for i in range(ne)); tot += -math.log2(pr)
    post = [w[i] * e[i] / pr for i in range(ne)]
    w = [0.995 * post[i] + 0.005 / ne for i in range(ne)]
    for i in range(ne): wsum[i] += post[i]
    cm[j] += 1; tm += 1; hist.append(t)
print('purpose-built mixture: %.0f B = %.3f bits each; vs measured %+.0f B' % (tot / 8, tot / len(rows), (tot - meas) / 8))
print('mean posterior weights:', ' '.join('%.3f' % (x / len(rows)) for x in wsum))
h = collections.Counter(); hc = collections.Counter(); prev = None
for t, mb, _ in rows:
    if prev is not None:
        d = t - prev; key = '0..10 s' if 0 <= d <= 10 else '11..600 s' if 10 < d <= 600 else 'within a day' if abs(d) <= 86400 else 'beyond a day'
        h[key] += 1; hc[key] += mb
    prev = t
print('step from the previous row: count and measured bits each:', {k: (h[k], round(hc[k] / h[k], 2)) for k in h})
