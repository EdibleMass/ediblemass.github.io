import sys, numpy as np, re, collections
sys.path.insert(0, sys.argv[2])
from inv import load
ts = {n:a for n,c,a in load(sys.argv[1])}
tot_q = sum(a.size for n,a in ts.items() if n.endswith('.q'))
zeros = sum(int((a==0).sum()) for n,a in ts.items() if n.endswith('.q'))
print('quantised weights', tot_q, 'zeros', zeros, '(%.1f%%)' % (100*zeros/tot_q))
def pair(up, down, label):
    U = ts[up]; D = ts[down]            # U: (hidden, in)  D: (out, hidden)
    dead_out = (D==0).all(axis=0)       # nothing reads the unit
    dead_in  = (U==0).all(axis=1)       # unit reads nothing
    free_up   = int((U[dead_out & ~dead_in]!=0).sum())   # nonzero weights that could be zeroed with no change in function
    free_down = int((D[:, dead_in & ~dead_out]!=0).sum())
    return U.shape[0], int(dead_out.sum()), int(dead_in.sum()), int((dead_out&dead_in).sum()), free_up, free_down
acc = collections.Counter()
for b in range(16):
    for label, up, down in (('mlp','blocks.%d.mlp.up.weight.q','blocks.%d.mlp.down.weight.q'),
                            ('forget_gate','blocks.%d.attention.forget_gate_projection.up.weight.q','blocks.%d.attention.forget_gate_projection.down.weight.q'),
                            ('output_gate','blocks.%d.attention.output_gate_projection.up.weight.q','blocks.%d.attention.output_gate_projection.down.weight.q')):
        if up%b not in ts: continue
        h, do, di, both, fu, fd = pair(up%b, down%b, label)
        for k,v in (('units',h),('nothing_reads_it',do),('reads_nothing',di),('both',both),('free_nonzero_up',fu),('free_nonzero_down',fd)):
            acc[(label,k)] += v
for label in ('mlp','forget_gate','output_gate'):
    print(label, {k:v for (l,k),v in acc.items() if l==label})
# all-zero rows / columns in every quantised matrix, and exact duplicate rows
zr = zc = dup = rows = 0
for n,a in ts.items():
    if not n.endswith('.q') or a.ndim!=2: continue
    rows += a.shape[0]; zr += int((a==0).all(axis=1).sum()); zc += int((a==0).all(axis=0).sum())
    u = np.unique(a, axis=0).shape[0]; dup += a.shape[0]-u
print('matrix rows', rows, 'all-zero rows', zr, 'all-zero columns', zc, 'exact duplicate rows', dup)
# per-row weight-range use: rows whose values would fit a narrower code than they have
hist = collections.Counter()
for n,a in ts.items():
    if not n.endswith('.q') or a.ndim!=2: continue
    m = np.abs(a.astype(np.int16)).max(axis=1)
    for v in m: hist[int(v)] += 1
print('rows by largest absolute weight value:', dict(sorted(hist.items())))
