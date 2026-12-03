import sys, collections
import os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from streamtok import load_dict, render
buf = open(sys.argv[1],'rb').read(19_000_000); d = load_dict(sys.argv[2])
A = 13023914
DICT_END = buf.find(b'\x0b\x0b', A); CS = DICT_END + 2; CE = buf.find(b'\x0b', CS)
print('contrib', CS, CE)
# split raw lines
raw = buf[CS:CE].split(b'\n')
print('raw lines', len(raw), raw[:3], raw[-3:])
txt = render(buf, CS, CE, d)
lines = txt.split('\n')
print('rendered lines', len(lines)); print(lines[:25]); print(lines[-5:])
rows = [l.rstrip('\n').split('\t') for l in open(sys.argv[3], encoding='utf-8')]
rows = [r for r in rows if len(r) == 11]
print('pages', len(rows), 'with username', sum(1 for r in rows if r[3]))
byrid = sorted(rows, key=lambda r: int(r[1]))
print('first users by rid:', [r[3] for r in byrid if r[3]][:25])
print('first users by pid:', [r[3] for r in rows if r[3]][:25])
