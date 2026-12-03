# Field-level cost breakdown of the metadata block [0, END) from a per-byte cost trace.
# usage: python3 -I metacost.py coder_stream.bin cost.f32 [END]
import sys, array, collections
END = int(sys.argv[3]) if len(sys.argv) > 3 else 3743139
b = open(sys.argv[1], 'rb').read(END)
c = array.array('f'); c.frombytes(open(sys.argv[2], 'rb').read(END * 4))
lines = []; s = 0
for i, x in enumerate(b):
    if x == 10: lines.append((s, i + 1)); s = i + 1
if s < END: lines.append((s, END))
hdr = lines[:3]; body = lines[3:]
npage = len(body) // 2
A = body[:npage]; B = body[npage:]
tot = collections.Counter(); cnt = collections.Counter(); nb = collections.Counter()
def add(k, lo, hi, n=1):
    tot[k] += sum(c[lo:hi]); nb[k] += hi - lo; cnt[k] += n
for lo, hi in hdr: add('header', lo, hi)
DIG = set(b'0123456789')
kindA = collections.Counter()
for lo, hi in A:
    i = lo
    while i < hi and b[i] in DIG: i += 1
    add('A: page id delta (digits)', lo, i)
    if i < hi and b[i] == 0x2b:            # '+': remainder against the interpolation
        j = i + 1
        while j < hi - 1 and (b[j] in DIG or b[j] == 0x2d): j += 1
        add('A: "+" and revision id remainder', i, j); kindA['remainder'] += 1
    elif i + 4 <= hi and all(0x80 <= v <= 0xe3 for v in b[i:i + 4]):
        j = i + 4; add('A: revision id, 4 base-100 bytes', i, j); kindA['full id'] += 1
    else:
        j = i
    if j < hi - 1: add('A: rest of line (restrictions etc.)', j, hi - 1)
    add('A: line feed', hi - 1, hi)
kindB = collections.Counter()
for r, (lo, hi) in enumerate(B):
    L = b[lo:hi]
    t = L.find(b'\t')
    if t < 0: add('B: unparsed line', lo, hi); kindB['unparsed'] += 1; continue
    if t == 6 and all(0x80 <= v <= 0xe3 for v in L[:6]):
        add('B1: timestamp, 6 base-100 bytes', lo, lo + 6); kindB['B1'] += 1
    elif all(v in DIG or v == 0x2d for v in L[:t]):
        add('B2: timestamp difference (decimal)', lo, lo + t); kindB['B2'] += 1
    else:
        add('B: other timestamp form', lo, lo + t); kindB['other ts'] += 1
    add('B: tab', lo + t, lo + t + 1)
    m = L[t + 1] if t + 1 < len(L) else 0
    add('B: contributor mark byte', lo + t + 1, lo + t + 2); kindB['mark %02x' % m] += 1
    rest_lo = lo + t + 2
    if rest_lo < hi - 1:
        if m == 4: add('B: anonymous address', rest_lo, hi - 1)
        elif m == 5: add('B: tab + user id at first mention', rest_lo, hi - 1)
        else: add('B: other payload after mark %02x' % m, rest_lo, hi - 1)
    add('B: line feed', hi - 1, hi)
T = sum(tot.values())
print('pages %d; part A lines %d %s; part B lines %d %s' % (npage, len(A), dict(kindA), len(B), dict(kindB)))
print('%-42s %10s %10s %9s %8s %7s' % ('field', 'count', 'bytes', 'coded B', 'bits/ea', 'share'))
for k in sorted(tot, key=lambda k: -tot[k]):
    print('%-42s %10d %10d %9.0f %8.2f %6.1f%%' % (k, cnt[k], nb[k], tot[k] / 8, tot[k] / max(cnt[k], 1), 100 * tot[k] / T))
print('%-42s %10s %10d %9.0f' % ('total', '', sum(nb.values()), T / 8))
