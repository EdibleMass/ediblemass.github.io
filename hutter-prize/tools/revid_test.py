# Revision ids >= 17,000,000 in part A: marginal + page-id context + neighbour kernels, online Bayesian mixture.
# usage: python3 -I revid_test2.py coder_stream.bin cost.f32
import sys, array, math, bisect
END = 3743139
b = open(sys.argv[1], 'rb').read(END)
c = array.array('f'); c.frombytes(open(sys.argv[2], 'rb').read(END * 4))
lines = []; s = 0
for i, x in enumerate(b):
    if x == 10: lines.append((s, i + 1)); s = i + 1
body = lines[3:]; n = len(body) // 2; A = body[:n]
DIG = set(b'0123456789')
pid = 0; rec = []
for k, (lo, hi) in enumerate(A):
    i = lo
    if b[i] == 0x2d: i += 1
    while i < hi and b[i] in DIG: i += 1
    pid += int(b[lo:i])
    if b[i] == 0x2b: rec.append((k, pid, None, 0.0)); continue
    v = 0
    for q in b[i:i + 4]: v = v * 100 + (q - 0x80)
    rec.append((k, pid, v, sum(c[i:i + 4])))
full = [r for r in rec if r[2] is not None]
lo_r = min(r[2] for r in full); hi_r = max(r[2] for r in full) + 1; R = hi_r - lo_r
PMAX = max(r[1] for r in rec) + 1
meas = sum(r[3] for r in full); NRED = 71148
meas_a = sum(r[3] for r in full if r[0] >= NRED); na = sum(1 for r in full if r[0] >= NRED)
print('full revision ids %d (article pages %d); measured %.0f B = %.3f bits each (articles %.3f, redirects %.3f)' % (
    len(full), na, meas / 8, meas / len(full), meas_a / na, (meas - meas_a) / (len(full) - na)))
def kern(v, m, s):          # two-sided geometric around m, scale s, on the integer line
    return math.exp(-abs(v - m) / s) / (2.0 * s + 1.0)
def run(name, use):
    NB, NP = 1024, 256; W = R / NB
    cm = [0.5] * NB; tm = 0.5 * NB
    cc = [[0.02] * NB for _ in range(NP)]; tc = [0.02 * NB] * NP
    scales_prev = (30.0, 1000.0, 30000.0, 1e6); scales_nb = (100.0, 10000.0, 1e6)
    ne = 2 + len(scales_prev) * 2 + len(scales_nb)
    w = [1.0 / ne] * ne
    seen_p = []; seen_v = {}          # page ids seen so far (sorted) and their rev ids
    prev = None; prev2 = None; tot = 0.0; tot_a = 0.0
    wsum = [0.0] * ne
    for k, p, v, mb in full:
        j = min(NB - 1, int((v - lo_r) / W)); pb = min(NP - 1, p * NP // PMAX)
        e = [0.0] * ne
        e[0] = cm[j] / tm / W
        e[1] = cc[pb][j] / tc[pb] / W if 'pid' in use else 0.0
        q = 2
        for sc in scales_prev:
            e[q] = kern(v, prev, sc) if (prev is not None and 'prev' in use) else 0.0; q += 1
        for sc in scales_prev:
            e[q] = kern(v, prev2, sc) if (prev2 is not None and 'prev' in use) else 0.0; q += 1
        nbv = None
        if seen_p and 'nb' in use:
            x = bisect.bisect_left(seen_p, p); cand = []
            if x < len(seen_p): cand.append(seen_p[x])
            if x > 0: cand.append(seen_p[x - 1])
            nbp = min(cand, key=lambda z: abs(z - p)); nbv = seen_v[nbp]
        for sc in scales_nb:
            e[q] = kern(v, nbv, sc) if nbv is not None else 0.0; q += 1
        pr = sum(w[i] * e[i] for i in range(ne))
        bits = -math.log2(pr); tot += bits
        if k >= NRED: tot_a += bits
        post = [w[i] * e[i] / pr for i in range(ne)]
        w = [0.998 * post[i] + 0.002 / ne for i in range(ne)]
        for i in range(ne): wsum[i] += post[i]
        cm[j] += 1; tm += 1; cc[pb][j] += 1; tc[pb] += 1
        prev2 = prev; prev = v
        bisect.insort(seen_p, p); seen_v[p] = v
    print('%-52s %8.0f B  %6.3f bits each (articles %.3f)  vs measured %+7.0f B' % (name, tot / 8, tot / len(full), tot_a / na, (tot - meas) / 8))
    return wsum
run('marginal only', set())
run('+ page-id context', {'pid'})
run('+ previous two revision ids in stream order', {'pid', 'prev'})
ws = run('+ revision id of the nearest page id seen', {'pid', 'prev', 'nb'})
print('mean posterior weight per expert:', ' '.join('%.3f' % (x / len(full)) for x in ws))
# how often is the revision id close to the previous one / to the nearest page id's
import collections
h = collections.Counter(); prev = None
for k, p, v, mb in full:
    if prev is not None:
        d = abs(v - prev); h['<=30' if d <= 30 else '<=1000' if d <= 1000 else '<=30000' if d <= 30000 else '<=1e6' if d <= 1e6 else 'far'] += 1
    prev = v
print('distance to the previous full revision id in stream order:', dict(h))
# measured cost by that distance class
h2 = collections.Counter(); n2 = collections.Counter(); prev = None
for k, p, v, mb in full:
    if prev is not None:
        d = abs(v - prev); key = '<=30' if d <= 30 else '<=1000' if d <= 1000 else '<=30000' if d <= 30000 else '<=1e6' if d <= 1e6 else 'far'
        h2[key] += mb; n2[key] += 1
    prev = v
print('measured bits each by that class:', {k: round(h2[k] / n2[k], 2) for k in h2})
