# Per-zone and per-field cost of the structured blocks between the census metadata and the articles.
# usage: zones.py coder_stream.bin dict.bin cost.f32
import sys, mmap, array, collections, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from streamtok import load_dict, render
f = open(sys.argv[1], 'rb'); buf = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
d = load_dict(sys.argv[2]); inv = {w: c for c, w in d.items()}
cost = array.array('f'); cf = open(sys.argv[3], 'rb'); raw = cf.read(); cost.frombytes(raw[:len(raw)//4*4]); N = len(cost)
marker = b'L/' + inv['page'] + b'N\n'
A = 13023914
DICT_END = buf.find(b'\x0b\x0b', A)
CONTRIB_START = DICT_END + 2
CONTRIB_END = buf.find(b'\x0b', CONTRIB_START)
REDIR_START = buf.rfind(b'\x0b', CONTRIB_END, buf.find(marker, CONTRIB_END)) + 1
ART_START = 18933477
zones = [('metadata block', 0, 3743139), ('census metadata block', 3743139, A), ('dictionary article', A, DICT_END),
         ('contributor article', CONTRIB_START, CONTRIB_END), ('census template texts', CONTRIB_END, REDIR_START),
         ('redirect block', REDIR_START, ART_START), ('articles (so far)', ART_START, len(buf))]
def S(lo, hi): return sum(cost[lo:hi])
print('cost entries: %d' % N)
print('%-24s %12s %12s %10s %9s' % ('zone', 'stream bytes', 'covered', 'coded B', 'bits/B'))
for name, lo, hi in zones:
    c_hi = min(hi, N)
    if c_hi <= lo: print('%-24s %12d %12s' % (name, hi - lo, 'not reached')); continue
    b = S(lo, c_hi)
    print('%-24s %12d %12d %10.0f %9.3f%s' % (name, hi - lo, c_hi - lo, b / 8, b / (c_hi - lo), '' if c_hi == hi else '  (partial)'))
what = sys.argv[4] if len(sys.argv) > 4 else ''
if what == 'dict' and N > A:
    hi = min(DICT_END, N); p = A; i = 0
    bands = collections.OrderedDict((k, [0, 0, 0.0]) for k in ('1-byte codes (80)', '2-byte codes (3840)', '3-byte codes a (40960)', '3-byte codes b (rest)'))
    letterpos = collections.defaultdict(lambda: [0, 0.0]); nl = [0, 0.0]
    while p < hi:
        e = buf.find(b'\n', p)
        if e == -1 or e >= hi: break
        k = list(bands)[0 if i < 80 else 1 if i < 3920 else 2 if i < 44880 else 3]
        c = S(p, e + 1); bands[k][0] += 1; bands[k][1] += e + 1 - p; bands[k][2] += c
        for j in range(p, e): letterpos[min(j - p, 8)][0] += 1; letterpos[min(j - p, 8)][1] += cost[j]
        nl[0] += 1; nl[1] += cost[e]
        p = e + 1; i += 1
    print('\ndictionary: %d words covered' % i)
    for k, (n, by, c) in bands.items():
        if n: print('  %-24s words %6d  bytes %7d  coded %7.0f B  %.2f bits/word  %.3f bits/byte' % (k, n, by, c / 8, c / n, c / by))
    print('  by letter position (0 = first letter, 8 = ninth and later):')
    for j in sorted(letterpos): print('    pos %d: %7d letters  %.3f bits each' % (j, letterpos[j][0], letterpos[j][1] / letterpos[j][0]))
    print('  newline: %.3f bits each' % (nl[1] / max(nl[0], 1)))
if what == 'contrib' and N > CONTRIB_START:
    hi = min(CONTRIB_END, N); p = CONTRIB_START; seen = {}; prev = None
    cat = collections.OrderedDict((k, [0, 0, 0.0]) for k in ('same as previous line', 'seen before (not previous)', 'new name'))
    recency = collections.defaultdict(lambda: [0, 0.0]); n = 0
    while p < hi:
        e = buf.find(b'\n', p)
        if e == -1 or e >= hi: break
        name = bytes(buf[p:e]); c = S(p, e + 1)
        if name == prev: k = 'same as previous line'
        elif name in seen:
            k = 'seen before (not previous)'; gap = n - seen[name]
            g = 1 if gap <= 2 else 2 if gap <= 4 else 3 if gap <= 16 else 4 if gap <= 256 else 5 if gap <= 4096 else 6
            recency[g][0] += 1; recency[g][1] += c
        else: k = 'new name'
        cat[k][0] += 1; cat[k][1] += e + 1 - p; cat[k][2] += c
        seen[name] = n; prev = name; n += 1; p = e + 1
    print('\ncontributor article: %d lines covered, %d distinct names' % (n, len(seen)))
    for k, (cnt, by, c) in cat.items():
        if cnt: print('  %-28s lines %7d  bytes %8d  coded %8.0f B  %.2f bits/line  %.3f bits/byte' % (k, cnt, by, c / 8, c / cnt, c / by))
    lab = {1: 'gap 2', 2: 'gap 3-4', 3: 'gap 5-16', 4: 'gap 17-256', 5: 'gap 257-4096', 6: 'gap >4096'}
    for g in sorted(recency): print('    repeat at %-13s lines %7d  %.2f bits/line' % (lab[g], recency[g][0], recency[g][1] / recency[g][0]))
if what == 'redir' and N > REDIR_START:
    hi = min(ART_START, N)
    # record starts: beginning of the header line that ends with the page marker
    starts = []; q = buf.find(marker, REDIR_START)
    while q != -1 and q < hi:
        ls = buf.rfind(b'\n', REDIR_START - 1, q) + 1
        starts.append(max(ls, REDIR_START)); q = buf.find(marker, q + 1)
    F = collections.OrderedDict((k, [0, 0, 0.0]) for k in ('header line', 'title', 'target line', 'blank/other body', 'comment'))
    tcls = collections.OrderedDict(); ccls = collections.OrderedDict(); recs = 0; tot = 0.0
    def add(dct, k, by, c):
        v = dct.setdefault(k, [0, 0, 0.0]); v[0] += 1; v[1] += by; v[2] += c
    def norm(s): return ''.join(ch for ch in s.lower() if ch.isalnum())
    for i in range(len(starts) - 1):
        a, b = starts[i], starts[i + 1]
        if b > hi: break
        h_end = buf.find(marker, a) + len(marker)
        t_end = buf.find(b'\n', h_end) + 1
        g_end = buf.find(b'\n', t_end) + 1
        if t_end > b or g_end > b: continue
        c_start = buf.find(b'\x03', g_end, b)
        body_end = c_start if c_start != -1 else b
        recs += 1; tot += S(a, b)
        add(F, 'header line', h_end - a, S(a, h_end)); add(F, 'title', t_end - h_end, S(h_end, t_end))
        add(F, 'target line', g_end - t_end, S(t_end, g_end))
        if body_end > g_end: add(F, 'blank/other body', body_end - g_end, S(g_end, body_end))
        title = render(buf, h_end, t_end - 1, d); tline = render(buf, t_end, g_end - 1, d)
        lb = tline.find('['); rb = tline.find(']', lb + 1)
        target = tline[lb + 1:rb] if lb != -1 and rb != -1 else tline
        nt, ng = norm(title), norm(target)
        if nt == ng: k = 'target = title up to case/spacing/punctuation'
        elif ng and (ng in nt or nt in ng): k = 'one contains the other'
        else: k = 'unrelated spelling'
        add(tcls, k, g_end - t_end, S(t_end, g_end))
        if c_start != -1:
            add(F, 'comment', b - c_start, S(c_start, b))
            com = render(buf, c_start + 1, b - 1, d); nc = norm(com)
            if ng and ng in nc: k = 'comment contains the target'
            elif nt and nt in nc: k = 'comment contains the title'
            else: k = 'other comment'
            add(ccls, k, b - c_start, S(c_start, b))
    print('\nredirect block: %d records analysed, %.0f B coded, %.1f bits per record' % (recs, tot / 8, tot / max(recs, 1)))
    for name, dct in (('fields', F), ('target line by relation to title', tcls), ('comment by content', ccls)):
        print('  ' + name + ':')
        for k, (cnt, by, c) in dct.items():
            if cnt: print('    %-46s n %6d  bytes %8d  coded %8.0f B  %6.2f bits each  %.3f bits/byte' % (k, cnt, by, c / 8, c / cnt, c / by))
