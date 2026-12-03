# For each value position in the census records: what the entry pays, versus a simple adaptive numeric coder
# (adaptive signed log2-bucket + raw offset bits) run on the same remainders, in the same order.
import sys, re, math, collections
import numpy as np
CS, CE = 3743139, 13023914
d = open(sys.argv[1], 'rb').read(CE)
cost = np.fromfile(sys.argv[2], dtype=np.float32).astype(np.float64); cum = np.concatenate([[0.0], np.cumsum(cost[:CE])])
recs = d[CS:CE-1].split(b'\x0b'); 
if recs and recs[-1] == b'': recs.pop()
ALPHA = 0.5
class Ad:
    def __init__(s, nsym): s.c = collections.Counter(); s.t = 0; s.n = nsym
    def cost(s, k):
        p = (s.c[k] + ALPHA) / (s.t + ALPHA * s.n); s.c[k] += 1; s.t += 1; return -math.log2(p)
re_int = re.compile(rb'-?\d+$'); re_g = re.compile(rb'g-?\d+$'); re_fr = re.compile(rb'(-?\d+)/(\d+)$')
pos = CS
stat = collections.defaultdict(lambda: [0, 0.0, 0.0])        # (flagsig, position, form) -> [n, actual bits, simple bits]
models = {}
tot = collections.defaultdict(lambda: [0, 0.0, 0.0])
for r_i, r in enumerate(recs):
    a = pos; L = len(r); pos = a + L + 1
    if r_i == 0:
        k = L
        while k > 0 and r[k-1] < 0x80: k -= 1
    else:
        k = 0
        while k < L and r[k] >= 0x80: k += 1
    flags = r[:k] if r_i else b''
    sig = (len(flags), r.count(b'\t', k))                      # crude template signature: flag count and token count
    q = a + k
    toks = r[k:].split(b'\t')
    for t_i, t in enumerate(toks):
        tl = len(t) + (1 if t_i < len(toks) - 1 else 0)
        b = cum[q + tl] - cum[q]; q += tl
        form = None
        if re_int.match(t): form, v = 'int', int(t)
        elif re_g.match(t): form, v = 'grid', int(t[1:])
        else:
            m = re_fr.match(t)
            if m: form, v = 'count', int(m.group(1))
        if form is None: continue
        key = (sig, t_i, form)
        if key not in models: models[key] = Ad(64)
        bb = 0 if v == 0 else abs(v).bit_length(); sym = bb if v >= 0 else -bb
        sb = models[key].cost(sym) + max(bb - 1, 0)
        s = stat[key]; s[0] += 1; s[1] += b; s[2] += sb
        T = tot[form]; T[0] += 1; T[1] += b; T[2] += sb
print('form     tokens   entry bits/token   simple numeric coder bits/token (same remainders; for counts: numerator only, entry cost includes "/n")')
for f, (n, b, sb) in tot.items(): print('%-6s %8d   %6.2f            %6.2f' % (f, n, b / n, sb / n))
# biggest single template signature, by position
sigc = collections.Counter(); 
for (sig, t_i, form), (n, b, sb) in stat.items(): sigc[sig] += b
top = sigc.most_common(1)[0][0]
print('\nlargest template signature', top, ': per position (first 60 with >=1000 tokens)')
rowsout = sorted([(t_i, form, n, b / n, sb / n) for (sig, t_i, form), (n, b, sb) in stat.items() if sig == top and n >= 1000])
for t_i, form, n, eb, sb in rowsout[:60]: print('  pos %2d %-5s n %5d  entry %5.2f  simple %5.2f' % (t_i, form, n, eb, sb))
