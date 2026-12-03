# Contributor article: cost of a purpose-built, decodable model over name identities (repeat lines only),
# against the measured cost of the same lines. The new/repeat mark and the day are known to the decoder.
import sys, os, math, collections, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from streamtok import load_dict, render
buf = open(sys.argv[1],'rb').read(19_000_000); d = load_dict(sys.argv[2])
cost = np.memmap(sys.argv[4], dtype='<f4', mode='r')
A = 13023914
CS = buf.find(b'\x0b\x0b', A) + 2; CE = buf.find(b'\x0b', CS)
spans = []; p = CS
while p < CE:
    q = buf.find(b'\n', p, CE)
    if q < 0: q = CE - 1
    spans.append((p, q + 1)); p = q + 1
names = [bytes(buf[a:b - 1]) for a, b in spans]
lc = [float(cost[a:b].sum()) for a, b in spans]
rows = [l.rstrip('\n').split('\t') for l in open(sys.argv[3], encoding='utf-8')]
rows = sorted([r for r in rows if len(r) == 11 and r[3]], key=lambda r: int(r[1]))
day = [int(r[2]) // 86400 for r in rows]          # close enough alignment for a day context (8 lines of drift at most)
N = len(names)
LAM = [0.9, 0.99, 0.999, 0.9999]
c0 = collections.Counter(); t0 = 0
c1 = collections.defaultdict(collections.Counter); n1 = collections.Counter()
c2 = collections.defaultdict(collections.Counter); n2 = collections.Counter()
cd = collections.defaultdict(collections.Counter); nd = collections.Counter()
w = [dict() for _ in LAM]; wl = [dict() for _ in LAM]; wt = [0.0] * len(LAM)
K = 4 + len(LAM)
pi = [1.0 / K] * K; SHARE = 0.002
tot = 0.0; act = 0.0; nrep = 0
p1 = p2 = None
by = collections.defaultdict(lambda: [0, 0.0, 0.0])
for i, nm in enumerate(names):
    dy = day[min(i, len(day) - 1)]
    if nm in c0:
        # expert probabilities of the actual name, each normalised over the names seen so far
        P0 = c0[nm] / t0
        e = 1.0
        P1 = (c1[p1][nm] + e * P0) / (n1[p1] + e)
        P2 = (c2[(p2, p1)][nm] + e * P1) / (n2[(p2, p1)] + e)
        Pd = (cd[dy][nm] + e * P0) / (nd[dy] + e)
        ps = [P0, P1, P2, Pd]
        for k, lam in enumerate(LAM):
            wk = w[k].get(nm, 0.0) * lam ** (i - wl[k].get(nm, i))
            ps.append(0.98 * wk / wt[k] + 0.02 * P0 if wt[k] > 0 else P0)
        mix = sum(a * b for a, b in zip(pi, ps))
        cst = -math.log2(mix); tot += cst; act += lc[i]; nrep += 1
        cls = 'same as previous' if nm == p1 else 'other repeat'
        by[cls][0] += 1; by[cls][1] += cst; by[cls][2] += lc[i]
        post = [a * b / mix for a, b in zip(pi, ps)]
        pi = [(1 - SHARE) * x + SHARE / K for x in post]
    # update
    c0[nm] += 1; t0 += 1
    c1[p1][nm] += 1; n1[p1] += 1
    c2[(p2, p1)][nm] += 1; n2[(p2, p1)] += 1
    cd[dy][nm] += 1; nd[dy] += 1
    for k, lam in enumerate(LAM):
        wk = w[k].get(nm, 0.0) * lam ** (i - wl[k].get(nm, i))
        w[k][nm] = wk + 1.0; wl[k][nm] = i
        wt[k] = wt[k] * lam + 1.0
    p2, p1 = p1, nm
print('repeat lines %d: purpose-built identity model %.0f B (%.2f bits/line); measured %.0f B (%.2f bits/line)' % (nrep, tot / 8, tot / nrep, act / 8, act / nrep))
for k, v in by.items(): print('  %-18s n %6d  identity model %.2f bits  measured %.2f bits' % (k, v[0], v[1] / v[0], v[2] / v[0]))
print('final expert weights', ['%.2f' % x for x in pi])
