# Contributor article: does a side-information predictor (neighbouring page ids) beat the measured cost?
import sys, os, math, bisect, collections, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from streamtok import load_dict, render
buf = open(sys.argv[1],'rb').read(19_000_000); d = load_dict(sys.argv[2])
cost = np.memmap(sys.argv[4], dtype='<f4', mode='r')
A = 13023914
CS = buf.find(b'\x0b\x0b', A) + 2; CE = buf.find(b'\x0b', CS)
# line spans
spans = []; p = CS
while p < CE:
    q = buf.find(b'\n', p, CE)
    if q < 0: q = CE - 1
    spans.append((p, q + 1)); p = q + 1
names = [render(buf, a, b - 1, d) for a, b in spans]
lc = [float(cost[a:b].sum()) for a, b in spans]
rows = [l.rstrip('\n').split('\t') for l in open(sys.argv[3], encoding='utf-8')]
rows = [r for r in rows if len(r) == 11 and r[3]]
rows.sort(key=lambda r: int(r[1]))
# align lines to pages (few insertions/deletions)
i = j = 0; pairs = []; skipL = skipP = 0
def norm(s): return s.replace('_', ' ').lower()
while i < len(names) and j < len(rows):
    if norm(names[i]) == norm(rows[j][3]): pairs.append((i, j)); i += 1; j += 1; continue
    # look ahead
    done = False
    for k in range(1, 6):
        if i + k < len(names) and norm(names[i + k]) == norm(rows[j][3]) and (i + k + 1 >= len(names) or j + 1 >= len(rows) or norm(names[i + k + 1]) == norm(rows[j + 1][3])):
            skipL += k; i += k; done = True; break
        if j + k < len(rows) and norm(names[i]) == norm(rows[j + k][3]) and (i + 1 >= len(names) or j + k + 1 >= len(rows) or norm(names[i + 1]) == norm(rows[j + k + 1][3])):
            skipP += k; j += k; done = True; break
    if not done: pairs.append((i, j)); i += 1; j += 1  # rendering mismatch, keep aligned
mism = sum(1 for a, b in pairs if norm(names[a]) != norm(rows[b][3]))
print('lines %d, pages with user %d, aligned pairs %d, skipped lines %d, skipped pages %d, text mismatches %d' % (len(names), len(rows), len(pairs), skipL, skipP, mism))
# decoder-known side information per line: page id, rev id, timestamp, minor, redirect flag
pid = {a: int(rows[b][0]) for a, b in pairs}; ts = {a: int(rows[b][2]) for a, b in pairs}
isred = {a: rows[b][7] == '1' for a, b in pairs}
seen = {}            # name -> last line index
known_pids = []      # sorted page ids of already named pages
name_of_pid = {}
prev = None
st = collections.defaultdict(lambda: [0, 0.0, 0, 0.0])  # class -> [hits, hit cost, misses, miss cost]
tot_seen = [0, 0.0]
for a in range(len(names)):
    nm = names[a]
    if a in pid:
        P = pid[a]
        cls = None
        if nm in seen and nm != prev:
            tot_seen[0] += 1; tot_seen[1] += lc[a]
        if nm != prev and prev is not None:
            # candidates: nearest known lower / higher page id
            k = bisect.bisect_left(known_pids, P)
            lo = known_pids[k - 1] if k > 0 else None; hi = known_pids[k] if k < len(known_pids) else None
            dl = P - lo if lo is not None else 10**9; dh = hi - P if hi is not None else 10**9
            near = lo if dl <= dh else hi; dist = min(dl, dh)
            if near is not None:
                cand = name_of_pid[near]
                b = 1 if dist == 1 else 2 if dist == 2 else 4 if dist <= 4 else 16 if dist <= 16 else 64 if dist <= 64 else 999
                key = ('gap<=%d' % b, 'cand=prev' if cand == prev else 'cand!=prev', 'redir' if isred[a] else 'article')
                s = st[key]
                if cand == nm: s[0] += 1; s[1] += lc[a]
                else: s[2] += 1; s[3] += lc[a]
        bisect.insort(known_pids, P); name_of_pid[P] = nm
    seen[nm] = a; prev = nm
print('seen-before, not previous: %d lines, %.0f B, %.2f bits/line' % (tot_seen[0], tot_seen[1] / 8, tot_seen[1] / tot_seen[0]))
print('lines not equal to the previous line, by nearest already-named page id (candidate = its contributor):')
gain_total = 0.0
for key in sorted(st):
    h, hc, m, mc = st[key]
    n = h + m; q = (h + 0.5) / (n + 1)
    flag = h * -math.log2(q) + m * -math.log2(1 - q)       # cost of a hit/miss flag
    gain = hc - flag                                         # hits become free, misses keep their cost
    # excluded-candidate credit ignored (conservative); candidate equal to previous line is excluded since nm != prev
    print('  %-34s n %6d  hit %5.1f%%  cost on hits %5.2f bits  on misses %5.2f bits  flag-scheme gain %7.0f B' % (' '.join(key), n, 100 * h / n, hc / max(h, 1), mc / max(m, 1), gain / 8))
    if gain > 0 and key[1] != 'cand=prev': gain_total += gain
print('sum of positive gains: %.0f B (upper estimate of what this predictor could save)' % (gain_total / 8))
