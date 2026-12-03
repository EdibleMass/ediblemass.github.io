import sys, struct, numpy as np, collections, re
def load(path):
    d = open(path,'rb').read()
    assert d[:8]==b'FX2TFW01'
    n, = struct.unpack_from('<I', d, 8); p = 12
    DT = {0:np.int8,1:np.uint16,2:np.float32,3:np.int32}
    out=[]
    for _ in range(n):
        ln, = struct.unpack_from('<I', d, p); p+=4
        name = d[p:p+ln].decode(); p+=ln
        code = d[p]; p+=1
        nd, = struct.unpack_from('<I', d, p); p+=4
        shape = struct.unpack_from('<%dI'%nd, d, p); p+=4*nd
        cnt = int(np.prod(shape)) if nd else 1
        dt = np.dtype(DT[code])
        a = np.frombuffer(d, dtype=dt, count=cnt, offset=p).reshape(shape); p += cnt*dt.itemsize
        out.append((name, code, a))
    assert p==len(d), (p,len(d))
    return out
if __name__=='__main__':
    ts = load(sys.argv[1])
    tot = collections.Counter(); cntp = collections.Counter()
    def canon(n): return re.sub(r'^blocks\.\d+\.', 'blocks.#.', re.sub(r'^value_embeddings\.\d+', 'value_embeddings.#', n))
    agg = collections.OrderedDict()
    for name, code, a in ts:
        k = (canon(name), code, a.shape)
        agg.setdefault(k, [0,0]); agg[k][0]+=1; agg[k][1]+=a.size
        tot[code]+=a.size*a.dtype.itemsize; cntp[code]+=a.size
    for (cn, code, shape),(k,sz) in agg.items():
        print('%-58s dt=%d shape=%-14s x%-2d elems=%d' % (cn, code, shape, k, sz))
    print('raw bytes by dtype', dict(tot), 'elements by dtype', dict(cntp))
