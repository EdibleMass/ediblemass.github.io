# Token-class cost breakdown of article text.  usage: artcost.py coder_stream.bin dict.bin cost.f32 [lo] [hi] [excerpt_offset]
import sys, mmap, array, collections, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from streamtok import load_dict, tokens
f = open(sys.argv[1], 'rb'); buf = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ); d = load_dict(sys.argv[2])
cost = array.array('f'); raw = open(sys.argv[3], 'rb').read(); cost.frombytes(raw[:len(raw)//4*4]); N = len(cost)
lo = int(sys.argv[4]) if len(sys.argv) > 4 else 18933477
hi = min(int(sys.argv[5]) if len(sys.argv) > 5 and int(sys.argv[5]) > 0 else N, N)
cls = collections.defaultdict(lambda: [0, 0, 0.0]); chars = collections.defaultdict(lambda: [0, 0.0])
wbyte = collections.defaultdict(lambda: [0, 0.0]); prev_kind = None; run = 0
for s, n, k, t in tokens(buf, lo, hi, d):
    c = sum(cost[s:s + n])
    if k == 'word':
        key = 'dictionary word, %d-byte code' % n
        for j in range(n): wbyte[(n, j)][0] += 1; wbyte[(n, j)][1] += cost[s + j]
    elif k == 'flag': key = 'case flag'
    elif k == 'esc': key = 'escaped byte'
    else:
        ch = t
        if ch.isalpha(): key = 'spelled-out letter'
        elif ch.isdigit(): key = 'digit'
        elif ch == ' ': key = 'space'
        elif ch == '\n': key = 'newline'
        elif ord(ch) < 32: key = 'control byte'
        else: key = 'punctuation / markup'; chars[ch][0] += 1; chars[ch][1] += c
    v = cls[key]; v[0] += 1; v[1] += n; v[2] += c
TB = sum(v[1] for v in cls.values()); TC = sum(v[2] for v in cls.values())
print('article text, stream bytes %d-%d: %d bytes, %.0f B coded, %.3f bits/byte' % (lo, hi, TB, TC / 8, TC / max(TB, 1)))
print('%-30s %9s %7s %10s %7s %10s %10s' % ('class', 'tokens', '%bytes', 'coded B', '%cost', 'bits/token', 'bits/byte'))
for k, (cnt, by, c) in sorted(cls.items(), key=lambda kv: -kv[1][2]):
    print('%-30s %9d %6.1f%% %10.0f %6.1f%% %10.2f %10.3f' % (k, cnt, 100 * by / TB, c / 8, 100 * c / TC, c / cnt, c / by))
print('code bytes within dictionary words:')
for (n, j), (cnt, c) in sorted(wbyte.items()): print('  %d-byte code, byte %d: %.3f bits' % (n, j + 1, c / cnt))
print('punctuation / markup characters by total cost:')
for ch, (cnt, c) in sorted(chars.items(), key=lambda kv: -kv[1][1])[:24]:
    print('  %r  n %7d  coded %7.0f B  %.3f bits each' % (ch, cnt, c / 8, c / cnt))
