# Render a span of the coder stream with the coded cost of each token appended when it is >= THR bits.
import sys, os, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from streamtok import load_dict, tokens
stream, dic, costf, lo, n = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
thr = float(sys.argv[6]) if len(sys.argv) > 6 else 2.0
d = load_dict(dic)
with open(stream, 'rb') as f:
    f.seek(lo); buf = f.read(n)
cost = np.memmap(costf, dtype='<f4', mode='r')[lo:lo + n]
out = []
tot = 0.0
for (s, l, kind, text) in tokens(buf, 0, len(buf), d):
    c = float(cost[s:s + l].sum()); tot += c
    t = text if kind in ('word', 'lit') else ('' if kind == 'flag' else text)
    if kind == 'flag': t = '^'
    out.append(t + ('{%.0f}' % c if c >= thr else ''))
sys.stdout.write(''.join(out).replace('\x0b', '<VT>') + '\n')
sys.stderr.write('span %d bytes, %.0f bits, %.3f bits/byte\n' % (len(buf), tot, tot / max(1, len(buf))))
