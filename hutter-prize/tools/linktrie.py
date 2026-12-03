# Would a title-completion predictor (known page titles, redirect titles/targets and link targets seen so far)
# lower the cost of link targets in article text? Exact evaluation of a linear mixture with the measured
# probability of each coded byte: P = (1-g) * P_measured + g * P_trie, g fitted per context class.
import sys, os, math, re, collections, numpy as np
stream, costf = sys.argv[1], sys.argv[2]
cost = np.memmap(costf, dtype='<f4', mode='r'); HI = len(cost)
buf = open(stream, 'rb').read(HI)
ART = 18933477
MK = bytes.fromhex('4c2fdf984e0a')
FLAGS = (0x40, 0x07, 0x06)
def norm(b): return bytes(c for c in b if c not in FLAGS).replace(b'_', b' ').strip()
cnt = collections.Counter(); full = collections.Counter()
def add(t, wgt=1):
    if not t or len(t) > 80: return
    if full[t] == 0:
        for k in range(len(t) + 1): cnt[t[:k]] += 1
    full[t] += wgt
# titles and targets of the redirect block (all known before the articles)
first = buf.find(MK, 15199646)
p = first; nred = 0
while p < ART:
    q = buf.find(MK, p + 6, ART)
    rec = buf[p + 6:(q if q > 0 else ART)]
    ls = rec.split(b'\n')
    if ls: add(norm(ls[0]))
    if len(ls) > 1:
        m = re.search(rb'\[([^\]\nQ]*)', ls[1])
        if m: add(norm(m.group(1)))
    nred += 1
    if q < 0: break
    p = q
print('redirect records %d, distinct titles/targets in the set %d, prefixes %d' % (nred, len(full), len(cnt)))
# walk the article text
ev = collections.defaultdict(list)   # class -> list of (p_measured, p_trie)
tot_art = float(cost[ART:HI].sum()); tot_link = 0.0; nlink = 0; inset = 0
pagepos = [m.start() + ART for m in re.finditer(re.escape(MK), buf[ART:])]
pi = 0
i = ART
END_SPLIT = {0x5D: 0.75, 0x51: 0.25}
while i < HI:
    while pi < len(pagepos) and pagepos[pi] <= i:
        # page title becomes known once its title line is decoded
        s = pagepos[pi] + 6; e = buf.find(b'\n', s); add(norm(buf[s:e])); pi += 1
    c = buf[i]
    if c != 0x5B: i += 1; continue
    # link target: bytes up to Q, ] or newline
    j = i + 1; pre = b''; alive = True; nlink += 1
    while j < HI and buf[j] not in (0x5D, 0x51, 0x0A):
        b = buf[j]
        if b not in FLAGS:
            bb = b' ' if b == 0x5F else bytes([b])
            pm = 2.0 ** -float(cost[j]); tot_link += float(cost[j])
            if alive and cnt[pre] > 0 and not (pre == b'' ):
                n = cnt[pre]; pt = cnt[pre + bb] / n
                cls = (min(len(pre), 12) // 3, 0 if n <= 1 else 1 if n <= 3 else 2 if n <= 10 else 3 if n <= 100 else 4)
                ev[cls].append((pm, pt))
            pre += bb
            if cnt[pre] == 0: alive = False
        else:
            tot_link += float(cost[j])
        j += 1
    if j < HI and buf[j] in END_SPLIT:
        pm = 2.0 ** -float(cost[j]); tot_link += float(cost[j])
        if alive and cnt[pre] > 0 and pre:
            n = cnt[pre]; pt = (1 if full[pre] > 0 else 0) / n * END_SPLIT[buf[j]]
            ev[('end', 0 if n <= 1 else 1 if n <= 3 else 2)].append((pm, pt))
    if full[norm(pre)] > 0: inset += 1
    add(norm(pre))
    i = j
print('article text traced: %d bytes, %.0f B coded; links %d; link-target bytes cost %.0f B (%.1f%% of the article cost)' % (HI - ART, tot_art / 8, nlink, tot_link / 8, 100 * tot_link / tot_art))
print('link targets already in the known set when they occur: %.1f%%' % (100 * inset / max(nlink, 1)))
gain = 0.0
for cls in sorted(ev, key=str):
    L = ev[cls]; pm = np.array([a for a, b in L]); pt = np.array([b for a, b in L])
    base = -np.log2(pm).sum(); best = (0.0, 0.0)
    for g in (0.01, 0.02, 0.05, 0.1, 0.2, 0.3, 0.5, 0.7, 0.9):
        c2 = -np.log2((1 - g) * pm + g * pt).sum()
        if base - c2 > best[0]: best = (base - c2, g)
    gain += best[0]
    print('  class %-10s events %6d  measured %7.0f B  best g %.2f  gain %6.0f B' % (str(cls), len(L), base / 8, best[1], best[0] / 8))
print('total gain %.0f B = %.3f%% of the article cost in this sample' % (gain / 8, 100 * gain / tot_art))
