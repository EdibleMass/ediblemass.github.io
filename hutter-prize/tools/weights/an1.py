import sys, re, numpy as np, collections
sys.path.insert(0, sys.argv[2])
from inv import load
ts = load(sys.argv[1])
W_NB=24; W_M0=190054; AR=64; AC=64
def canon(n): return re.sub(r'^blocks\.\d+\.', 'blocks.#.', re.sub(r'^value_embeddings\.\d+', 'value_embeddings.#', n))
def H(counts):
    c = counts[counts>0].astype(np.float64); n=c.sum()
    return float((c*np.log2(n/c)).sum())
def cond_bits(v, ctx, nctx):
    # static conditional entropy in bits of v (0..14) given integer ctx
    idx = ctx.astype(np.int64)*15 + v
    cnt = np.bincount(idx, minlength=nctx*15).reshape(nctx,15)
    return sum(H(r) for r in cnt), cnt
def causal_bucket(q, AR=AR, AC=AC, NB=W_NB, step=8, fine=False):
    a = np.abs(q.astype(np.int64)); R,C = a.shape
    nz = a.any(axis=1)
    a2 = a[nz]; r2 = a2.shape[0]
    flat = a2.reshape(-1)
    T = np.concatenate(([0], np.cumsum(flat)[:-1])).reshape(r2,C)
    N = np.arange(r2*C).reshape(r2,C)
    M = np.maximum((T*65536 + 64*W_M0)//(N+64), 1)
    rs = np.cumsum(a2,axis=1) - a2
    j = np.arange(C)[None,:]
    r = (rs*65536 + AR*M)//(j+AR)
    cs = np.cumsum(a2,axis=0) - a2
    n = np.arange(r2)[:,None]
    c = (cs*65536 + AC*M)//(n+AC)
    b = (step*r*c)//(M*65536) - step
    b = np.clip(b, 0, NB-1)
    return nz, b, (r/65536.0, c/65536.0, M/65536.0)
tot_elems=0; allv=[]; allb=[]; allt=[]; types={}
pertype = collections.OrderedDict()
for name, code, a in ts:
    if code!=0: continue
    q = a.reshape(a.shape[0], -1) if a.ndim>1 else a.reshape(1,-1)
    nz, b, _ = causal_bucket(q)
    v = (q[nz].astype(np.int64)+7).reshape(-1)
    cn = canon(name)+str(q.shape); tid = types.setdefault(cn, len(types))
    allv.append(v); allb.append(b.reshape(-1)); allt.append(np.full(v.size, tid))
    pertype.setdefault(cn, []).append((q, nz))
    tot_elems += q.size
v = np.concatenate(allv); b = np.concatenate(allb); t = np.concatenate(allt)
print('int4 elems', tot_elems, 'coded', v.size, 'min/max', v.min()-7, v.max()-7)
h0,_ = cond_bits(v, np.zeros_like(v), 1)
hb,cnt = cond_bits(v, b, W_NB)
hbt,_ = cond_bits(v, t*W_NB+b, W_NB*len(types))
ht,_ = cond_bits(v, t, len(types))
print('order0            : %.0f B  (%.4f bits/w)' % (h0/8, h0/v.size))
print('by type           : %.0f B  (%.4f)' % (ht/8, ht/v.size))
print('their bucket      : %.0f B  (%.4f)' % (hb/8, hb/v.size))
print('bucket x type     : %.0f B  (%.4f)' % (hbt/8, hbt/v.size))
print('bucket histogram', np.bincount(b, minlength=W_NB))
# per-type breakdown under their bucket (pooled trees) -> cross entropy per type
p = (cnt+1e-9)/ (cnt.sum(axis=1,keepdims=True)+15e-9)
ce = -np.log2(p[b, v])
for cn,tid in types.items():
    m = t==tid
    hbt_i,_ = cond_bits(v[m], b[m], W_NB)
    print('%-62s n=%8d  pooled %.4f  own-bucket %.4f  order0 %.4f' % (cn, m.sum(), ce[m].mean(), hbt_i/m.sum(), cond_bits(v[m], np.zeros(m.sum(),dtype=np.int64),1)[0]/m.sum()))
