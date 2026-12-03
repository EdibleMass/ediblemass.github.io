# Dictionary article: does the compressor already exploit that words inside a cluster are in alphabetical order?
# Measured cost of the first (and second) letter of each word against a purpose-built adaptive predictor that
# knows only the ordering constraint and letter statistics.
import sys, math, collections, numpy as np
buf = open(sys.argv[1],'rb').read(14_000_000); cost = np.memmap(sys.argv[2], dtype='<f4', mode='r')
A = 13023914; E = buf.find(b'\x0b\x0b', A)
# words in code form: literal letters and code bytes; expand codes of earlier words to get spellings
def codeword(r):
    if r < 80: return bytes([0x80 + r])
    if r < 3920:
        r -= 80; return bytes([0xD0 + r // 80, 0x80 + r % 80])
    if r < 44880:
        r -= 3920; return bytes([0xF0 + r // 2560, 0xD0 + (r // 80) % 32, 0x80 + r % 80])
    r -= 44880; return bytes([0xF0 + r // 1280, 0xF0 + (r // 80) % 16, 0x80 + r % 80])
lines = []; p = A
while p < E:
    q = buf.find(b'\n', p, E)
    if q < 0: q = E
    lines.append((p, q)); p = q + 1
words = []; d = {}; marks = []
pending_blank = False
for (a, b) in lines:
    if a == b: pending_blank = True; continue
    raw = buf[a:b]
    # first stream byte of the word and its cost; spelling by expanding codes
    sp = b''; i = 0
    while i < len(raw):
        c = raw[i]
        if c >= 0x80:
            n = 1
            if c > 0xCF and i + 1 < len(raw):
                n = 2
                if raw[i + 1] > 0xCF and i + 2 < len(raw): n = 3
            sp += d.get(raw[i:i + n], b'?'); i += n
        else: sp += bytes([c]); i += 1
    idx = len(words); d[codeword(idx)] = sp
    words.append((sp, a, b, pending_blank)); pending_blank = False
print('words', len(words), 'sample', [w[0].decode('latin1') for w in words[3920:3926]], 'blank-marked', sum(1 for w in words if w[3]))
# first letters, band 3 only (index >= 3921), in-order words only
def study(k, label):
    cnts = collections.defaultdict(collections.Counter); tot = collections.Counter()
    meas = 0.0; mine = 0.0; n = 0; tied_n = 0
    for i in range(3921, len(words)):
        sp, a, b, blank = words[i]; prev = words[i - 1][0]
        if blank or len(sp) <= k or len(prev) <= k or sp[:k] != prev[:k]: continue
        # measured cost of the stream bytes that produce letter k: only when the word's first k+1 letters are literal bytes
        raw = buf[a:b]
        if any(c >= 0x80 for c in raw[:k + 1]): continue
        m = float(cost[a + k])
        ctx = (prev[k], min((i - 3920) % 80, 79) // 20)
        lo = prev[k]            # ordering constraint: letter >= lo (ties resolved later in the word)
        c = cnts[ctx]; t = tot[ctx]
        # adaptive estimate over the allowed letters only
        allowed = 123 - lo
        pr = (c[sp[k]] + 0.3) / (t + 0.3 * allowed) if sp[k] >= lo else 1e-9
        mine += -math.log2(pr); meas += m; n += 1
        c[sp[k]] += 1; tot[ctx] += 1
    print('%s: %d letters; measured %.3f bits each (%.0f B); order-aware adaptive predictor %.3f bits each (%.0f B)' % (label, n, meas / n, meas / 8, mine / n, mine / 8))
study(0, 'first letter of an in-order word')
study(1, 'second letter when the first letter ties with the previous word')
study(2, 'third letter when the first two tie')
