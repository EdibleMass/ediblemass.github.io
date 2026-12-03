# Part A of the metadata block: cost of the page id delta and of the revision id, split by stream region.
# usage: python3 -I metacostA.py coder_stream.bin cost.f32
import sys, array, collections, math
END = 3743139
b = open(sys.argv[1], 'rb').read(END)
c = array.array('f'); c.frombytes(open(sys.argv[2], 'rb').read(END * 4))
lines = []; s = 0
for i, x in enumerate(b):
    if x == 10: lines.append((s, i + 1)); s = i + 1
body = lines[3:]; n = len(body) // 2; A = body[:n]
DIG = set(b'0123456789')
NRED = 71148
tot = collections.Counter(); cnt = collections.Counter(); nb = collections.Counter()
deltas = []
for k, (lo, hi) in enumerate(A):
    reg = 'redirect pages' if k < NRED else 'article pages'
    i = lo
    if b[i] == 0x2d: i += 1
    while i < hi and b[i] in DIG: i += 1
    d = int(b[lo:i]); deltas.append(d)
    key = (reg, 'page id delta'); tot[key] += sum(c[lo:i]); cnt[key] += 1; nb[key] += i - lo
    if b[i] == 0x2b:
        j = i + 1
        if b[j] == 0x2d: j += 1
        while j < hi - 1 and b[j] in DIG: j += 1
        key = (reg, 'revision id as remainder')
    else:
        j = i + 4; key = (reg, 'revision id, 4 base-100 bytes')
    tot[key] += sum(c[i:j]); cnt[key] += 1; nb[key] += j - i
    key = (reg, 'restrictions + line feed'); tot[key] += sum(c[j:hi]); cnt[key] += 1; nb[key] += hi - j
print('%-16s %-32s %8s %9s %9s %8s' % ('region', 'field', 'lines', 'bytes', 'coded B', 'bits/ea'))
for key in sorted(tot):
    print('%-16s %-32s %8d %9d %9.0f %8.2f' % (key[0], key[1], cnt[key], nb[key], tot[key] / 8, tot[key] / cnt[key]))
art = deltas[NRED:]
neg = sum(1 for d in art if d < 0); small = sum(1 for d in art if 0 < d <= 3)
print('article pages: %d; delta = +1..+3: %d (%.1f%%); negative: %d; |delta| median %d' % (len(art), small, 100 * small / len(art), neg, sorted(abs(d) for d in art)[len(art) // 2]))
# reference: cost of an arbitrary order of the article pages
m = len(art); print('log2(%d!) = %.0f B' % (m, (math.lgamma(m + 1) / math.log(2)) / 8))
# cost of the article page-id deltas by |delta| class
cl = collections.Counter(); cc = collections.Counter()
for k, (lo, hi) in enumerate(A[NRED:], NRED):
    d = deltas[k]; i = lo
    if b[i] == 0x2d: i += 1
    while i < hi and b[i] in DIG: i += 1
    a = abs(d); key = '1' if d == 1 else '2..3' if 2 <= d <= 3 else '4..100' if 0 < d <= 100 else '-1..-100' if -100 <= d < 0 else 'beyond +-100'
    cl[key] += sum(c[lo:i]); cc[key] += 1
for key in ['1', '2..3', '4..100', '-1..-100', 'beyond +-100']:
    print('  delta %-13s %7d lines %8.0f B %6.2f bits each' % (key, cc[key], cl[key] / 8, cl[key] / max(cc[key], 1)))
