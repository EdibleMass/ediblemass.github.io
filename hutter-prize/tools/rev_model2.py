# Purpose-built predictors (decodable, adaptive) for (a) revision ids of "recent" pages and (b) timestamps of "old" pages.
import sys, math, collections
rows = [r for r in (l.rstrip("\n").split("\t") for l in open(sys.argv[1], encoding="utf-8")) if len(r) == 11 and r[0].isdigit() and r[1].isdigit() and r[2].isdigit()]
pid = [int(r[0]) for r in rows]; rid = [int(r[1]) for r in rows]; ts = [int(r[2]) for r in rows]; redir = [r[7] == '1' for r in rows]
n = len(rows); TH = 17_000_000
old = [i for i in range(n) if rid[i] < TH]; rec = [i for i in range(n) if rid[i] >= TH]
print('pages %d: old (rev id < 17M) %d, recent %d; redirects %d' % (n, len(old), len(rec), sum(redir)))
ALPHA = 0.5
class Ad:
    def __init__(s, nsym): s.c = collections.Counter(); s.t = 0; s.n = nsym
    def cost(s, k):
        p = (s.c[k] + ALPHA) / (s.t + ALPHA * s.n); s.c[k] += 1; s.t += 1; return -math.log2(p)
    def peek(s, k): return -math.log2((s.c[k] + ALPHA) / (s.t + ALPHA * s.n))
def mixture(values, K, B, label, lo=None):
    """values in coding order. Routes: near one of the previous K values (signed log-bucket + offset bits), or an adaptive global histogram of 2^B-wide buckets."""
    choice = Ad(K + 1); bk = [Ad(40) for _ in range(5)]; glob = Ad((max(values) >> B) + 1)
    total = 0.0; loc = 0
    for i, v in enumerate(values):
        cg = choice.peek(0) + glob.peek(v >> B) + B
        best = None
        for k in range(1, min(K, i) + 1):
            d = v - values[i - k]; b = 0 if d == 0 else abs(d).bit_length()
            if best is None or b < best[0]: best = (b, k, d)
        if best is not None:
            b, k, d = best; kc = min(k, 4)
            sym = b if d >= 0 else -b
            cl = choice.peek(k) + bk[kc].peek(sym) + max(b - 1, 0)
        if best is not None and cl < cg:
            total += choice.cost(k) + bk[kc].cost(sym) + max(b - 1, 0); loc += 1
            glob.c[v >> B] += 1; glob.t += 1
        else:
            total += choice.cost(0) + glob.cost(v >> B) + B
    print('%-58s %.2f bits/item over %d items (%.0f B); local route %.1f%%' % (label, total / len(values), len(values), total / 8, 100 * loc / len(values)))
    return total
# (a) revision ids of recent pages
for B in (12, 14, 16):
    mixture([rid[i] for i in rec], 32, B, 'recent rev ids, file order, global bucket 2^%d:' % B)
mixture([rid[i] for i in rec if redir[i]] + [rid[i] for i in rec if not redir[i]], 32, 14, 'recent rev ids, redirects first then the rest:')
mixture([rid[i] for i in rec], 256, 14, 'recent rev ids, file order, K=256:')
# (b) timestamps of old pages, in page-id order
for B in (10, 12, 14):
    mixture([ts[i] - 979000000 for i in old], 32, B, 'old-page timestamps, page-id order, global bucket 2^%d:' % B)
mixture([ts[i] - 979000000 for i in old], 256, 12, 'old-page timestamps, page-id order, K=256:')
# (c) timestamps of recent pages sorted by revision id: delta against local slope
rs = sorted(rec, key=lambda i: rid[i]); tot = 0.0; ad = Ad(64)
for j in range(1, len(rs)):
    a, b = rs[j - 1], rs[j]
    # slope from the previous 9 records
    k0 = max(0, j - 9); dr = rid[rs[j - 1]] - rid[rs[k0]]; dt = ts[rs[j - 1]] - ts[rs[k0]]
    pred = ts[a] + (rid[b] - rid[a]) * (dt / dr if dr > 0 else 0.5)
    e = int(round(ts[b] - pred)); bb = 0 if e == 0 else abs(e).bit_length(); sym = bb if e >= 0 else -bb
    tot += ad.cost(sym) + max(bb - 1, 0)
print('recent timestamps given sorted rev ids (slope of last 9):    %.2f bits/item' % (tot / (len(rs) - 1)))
