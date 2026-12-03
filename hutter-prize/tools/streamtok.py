# Tokeniser for the coder stream: dictionary codes, case flags, escapes, literal bytes.
import sys
def codeword(r):
    if r < 80: return bytes([0x80 + r])
    if r < 3920:
        r -= 80; return bytes([0xD0 + r // 80, 0x80 + r % 80])
    if r < 44880:
        r -= 3920; return bytes([0xF0 + r // 2560, 0xD0 + (r // 80) % 32, 0x80 + r % 80])
    r -= 44880; return bytes([0xF0 + r // 1280, 0xF0 + (r // 80) % 16, 0x80 + r % 80])
def load_dict(path):
    words = [w for w in open(path, 'rb').read().split(b'\n') if w]
    return {codeword(i): w.decode('latin1') for i, w in enumerate(words) if i < 80 + 3840 + 40960 + 20480}
def tokens(buf, lo, hi, d):
    """yield (start, length, kind, text); kind in word, lit, flag, esc"""
    i = lo
    while i < hi:
        c = buf[i]
        if c == 0x0C and i + 1 < hi:
            yield i, 2, 'esc', chr(buf[i + 1]) if buf[i + 1] < 0x80 else '\\x%02x' % buf[i + 1]; i += 2
        elif c in (0x07, 0x40, 0x06):
            yield i, 1, 'flag', {0x07: '<UP>', 0x40: '<Cap>', 0x06: '<up/>'}[c]; i += 1
        elif c >= 0x80:
            n = 1
            if c > 0xCF and i + 1 < hi:
                n = 2
                if buf[i + 1] > 0xCF and i + 2 < hi: n = 3
            yield i, n, 'word', d.get(bytes(buf[i:i + n]), '<?%s>' % bytes(buf[i:i + n]).hex()); i += n
        else:
            yield i, 1, 'lit', chr(c); i += 1
def render(buf, lo, hi, d):
    out = []; cap = up = False
    for s, n, k, t in tokens(buf, lo, hi, d):
        if k == 'flag':
            if t == '<Cap>': cap = True
            elif t == '<UP>': up = True
            else: up = False
            continue
        if k == 'word':
            if up: t = t.upper()
            elif cap: t = t[:1].upper() + t[1:]
            cap = False
        elif k == 'lit':
            if not t.isalpha(): up = False
            if (cap or up) and t.isalpha(): t = t.upper()
            cap = False
        else: up = False
        out.append(t)
    return ''.join(out)
if __name__ == '__main__':
    import mmap
    f = open(sys.argv[1], 'rb'); buf = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    d = load_dict(sys.argv[2]); lo = int(sys.argv[3]); n = int(sys.argv[4])
    sys.stdout.write(render(buf, lo, lo + n, d).replace('\r', '\\r'))
