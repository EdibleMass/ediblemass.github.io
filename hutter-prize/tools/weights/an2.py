import sys, re, numpy as np, collections
sys.path.insert(0, sys.argv[2])
from inv import load
ts = load(sys.argv[1])
def canon(n): return re.sub(r'^blocks\.\d+\.', 'blocks.#.', re.sub(r'^value_embeddings\.\d+', 'value_embeddings.#', n))
def H(c):
    c = c[c>0].astype(np.float64); n=c.sum()
    return float((c*np.log2(n/c)).sum())
def cb(v, ctx, nctx, K=15):
    cnt = np.bincount(ctx.astype(np.int64)*K + v, minlength=nctx*K).reshape(nctx,K)
    return sum(H(r) for r in cnt)
def qbucket(x, nb):
    # quantile buckets
    e = np.quantile(x, np.linspace(0,1,nb+1)[1:-1])
    return np.searchsorted(e, x)
tot = collections.Counter()
N=0
mats=[]
for name, code, a in ts:
    if code!=0: continue
    q = (a.reshape(a.shape[0], -1) if a.ndim>1 else a.reshape(1,-1)).astype(np.int64)
    mats.append((name,q))
for name,q in mats:
    R,C = q.shape; v=(q+7).reshape(-1); n=v.size; N+=n
    a = np.abs(q)
    z = np.zeros(n, dtype=np.int64)
    tot['per-tensor order0'] += cb(v, z, 1) + 14*0.5*np.log2(n)   # incl. approx param cost
    rm = a.mean(axis=1); cm = a.mean(axis=0)
    for nb in (4,8,16):
        rb = np.repeat(qbucket(rm, nb), C) if R>nb*4 else z
        tot['oracle row-mean q%d'%nb] += cb(v, rb, nb)
        cbk = np.tile(qbucket(cm, nb), R) if C>nb*4 else z
        tot['oracle col-mean q%d'%nb] += cb(v, cbk, nb)
        pr = np.outer(rm, cm).reshape(-1)
        tot['oracle rank1 q%d'%nb] += cb(v, qbucket(pr, nb), nb)
    # second-moment based
    r2 = np.sqrt((q*q).mean(axis=1)); c2=np.sqrt((q*q).mean(axis=0))
    tot['oracle rank1(rms) q16'] += cb(v, qbucket(np.outer(r2,c2).reshape(-1),16),16)
    # row max class
    mx = a.max(axis=1)
    tot['oracle rowmax'] += cb(v, np.repeat(mx, C), 8)
    # sign structure: row mean sign / col mean sign (oracle)
    rs = (q.mean(axis=1) > 0).astype(np.int64); cs = (q.mean(axis=0)>0).astype(np.int64)
    tot['oracle rowsign x colsign'] += cb(v, np.repeat(rs,C)*2+np.tile(cs,R), 4)
    tot['oracle colmean-signed q8'] += cb(v, np.tile(qbucket(q.mean(axis=0),8),R), 8) if C>32 else cb(v,z,1)
    tot['oracle rowmean-signed q8'] += cb(v, np.repeat(qbucket(q.mean(axis=1),8),C), 8) if R>32 else cb(v,z,1)
    # neighbours: previous value in row, value above
    pv = np.concatenate((np.zeros((R,1),dtype=np.int64)+7, (q+7)[:,:-1]),axis=1).reshape(-1)
    tot['prev-in-row (order1)'] += cb(v, pv, 15)
    up = np.concatenate((np.zeros((1,C),dtype=np.int64)+7, (q+7)[:-1]),axis=0).reshape(-1)
    tot['above (order1)'] += cb(v, up, 15)
    # low rank: residual after rank-k SVD rounding prediction, entropy of v given rounded prediction
    if min(R,C)>=64:
        U,s,Vt = np.linalg.svd(q.astype(np.float64), full_matrices=False)
        for k in (1,4,16):
            pred = np.clip(np.rint((U[:,:k]*s[:k])@Vt[:k]),-7,7).astype(np.int64)+7
            tot['oracle svd%d pred ctx'%k] += cb(v, pred.reshape(-1), 15)
            tot['svd%d energy'%k] += (s[:k]**2).sum()
        tot['svd total energy'] += (s**2).sum()
    else:
        for k in (1,4,16): tot['oracle svd%d pred ctx'%k] += cb(v,z,1)
print('N', N)
base = tot['per-tensor order0']
for k,val in tot.items():
    if 'energy' in k: print('%-28s %.4g' % (k, val)); continue
    print('%-28s %10.0f B  %.4f bits/w  (%+.2f%% vs per-tensor order0)' % (k, val/8, val/N, 100*(val-base)/base))
