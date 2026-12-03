# Per-field coded cost of the two metadata blocks, from the coder stream and a per-byte cost trace.
import sys, re, collections, math
import numpy as np
stream, costf = sys.argv[1], sys.argv[2]
CS, CE = 3743139, 13023914          # census metadata block [CS, CE)
d = open(stream,'rb').read(CE + 1000)
cost = np.fromfile(costf, dtype=np.float32).astype(np.float64)
n = min(len(cost), len(d)); cum = np.concatenate([[0.0], np.cumsum(cost[:n])])
def bits(a, b): return cum[min(b, n)] - cum[min(a, n)]
print('trace bytes', len(cost))
print('metadata block: %d stream B -> %.0f coded B' % (CS, bits(0, CS)/8))
print('census block:   %d stream B -> %.0f coded B' % (CE-CS, bits(CS, CE)/8))

# ---------- metadata block ----------
acc = collections.defaultdict(lambda: [0, 0.0, 0])   # class -> [items, bits, stream bytes]
def add(k, b, nb, items=1):
    a = acc[k]; a[0] += items; a[1] += b; a[2] += nb
pos = 0
reB = re.compile(rb'(-?\d*)\t([\x03\x04\x05])(.*)$', re.S)
nA = nB = 0
for line in d[:CS].split(b'\n'):
    L = len(line); a, b = pos, pos + L + 1
    m = reB.match(line)
    if m:
        nB += 1
        dl = len(m.group(1)) + 1
        add('B  time delta (+tab)', bits(a, a+dl), dl)
        add('B  contributor mark', bits(a+dl, a+dl+1), 1)
        rest = m.group(3); k = {b'\x03': 'B  (named: nothing more)', b'\x04': 'B  IP address', b'\x05': 'B  contributor id'}[m.group(2)]
        if rest: add(k, bits(a+dl+1, a+L), len(rest))
        add('B  newline', bits(a+L, b), 1)
    else:
        nA += 1
        i = line.find(b'+')
        if i >= 0 and line[:i].lstrip(b'-').isdigit():
            add('A  page-id part', bits(a, a+i), i)
            add('A  "+" and rev-id remainder', bits(a+i, a+L), L-i)
        else:
            j = 0
            while j < L and (48 <= line[j] <= 57 or line[j] == 45): j += 1
            add('A  page-id part', bits(a, a+j), j)
            add('A  other (rank / base-100 code)', bits(a+j, a+L), L-j)
        add('A  newline', bits(a+L, b), 1)
    pos = b
print('\nmetadata block: %d part-A-like lines, %d part-B lines' % (nA, nB))
tot = sum(v[1] for v in acc.values())
for k in sorted(acc):
    it, bt, nb = acc[k]
    print('  %-34s items %7d  stream B %8d  coded B %8.0f  (%4.1f%%)  bits/item %6.2f' % (k, it, nb, bt/8, 100*bt/max(tot,1e-9), bt/max(it,1)))
print('  total coded B %.0f' % (tot/8))

# ---------- census block ----------
head_end = CS
acc2 = collections.defaultdict(lambda: [0, 0.0, 0])
def add2(k, b, nb, items=1):
    a = acc2[k]; a[0] += items; a[1] += b; a[2] += nb
recs = d[head_end:CE-1].split(b'\x0b')
if recs and recs[-1] == b'': recs.pop()
pos = head_end
forms = [('empty', re.compile(rb'$')), ('integer remainder', re.compile(rb'-?\d+$')), ('count k/n', re.compile(rb'-?\d+/\d+$')),
         ('grid g', re.compile(rb'g-?\d+$')), ('underscore form', re.compile(rb'_-?\d+$')), ('star', re.compile(rb'\*$')),
         ('number with , or .', re.compile(rb'-?[\d,]*\.?\d+$')), ('word', re.compile(rb'[A-Za-z ]+$'))]
nrec = 0; vals_hist = collections.defaultdict(collections.Counter)
for r_i, r in enumerate(recs):
    a = pos; L = len(r)
    if r_i == 0:
        # first chunk = per-page run + first record's flags and values; split at the last flag run
        k = L
        while k > 0 and r[k-1] < 0x80: k -= 1
        v0 = k
        # flags of record 0: the flag run is preceded by the per-page run (also >= 0x80); cannot separate exactly
        add2('head, per-page kind run, flags of first record', bits(a, a+v0), v0)
        vals = r[v0:]; va = a + v0
    else:
        k = 0
        while k < L and r[k] >= 0x80: k += 1
        add2('record flags and gap bits', bits(a, a+k), k, items=1)
        vals = r[k:]; va = a + k
    if True:
        nrec += 1
        q = va
        toks = vals.split(b'\t')
        for t_i, t in enumerate(toks):
            tl = len(t) + (1 if t_i < len(toks)-1 else 0)
            name = 'other'
            for nm, rx in forms:
                if rx.match(t): name = nm; break
            add2('value: ' + name, bits(q, q+tl), tl)
            if name in ('integer remainder', 'grid g'): vals_hist[name][t] += 1
            q += tl
        add2('record end mark', bits(a+L, a+L+1), 1)
    pos = a + L + 1
print('\ncensus block: %d records parsed' % nrec)
tot = sum(v[1] for v in acc2.values())
for k in sorted(acc2, key=lambda k: -acc2[k][1]):
    it, bt, nb = acc2[k]
    print('  %-44s items %8d  stream B %8d  coded B %8.0f  (%4.1f%%)  bits/item %6.2f' % (k, it, nb, bt/8, 100*bt/max(tot,1e-9), bt/max(it,1)))
print('  total coded B %.0f ; per record %.1f bits' % (tot/8, tot/max(nrec,1)))
for nm, h in vals_hist.items():
    N = sum(h.values()); H = -sum(c/N*math.log2(c/N) for c in h.values())
    print('  order-0 entropy of "%s" tokens (all fields pooled): %.2f bits, %d tokens, %d distinct' % (nm, H, N, len(h)))
