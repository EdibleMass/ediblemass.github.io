import sys, re, collections, math
import numpy as np
stream = sys.argv[1]; costf = sys.argv[2] if len(sys.argv) > 2 else None
d = open(stream,'rb').read(13_200_000)
a = np.frombuffer(d, dtype=np.uint8)
cost = np.fromfile(costf, dtype=np.float32) if costf else None
# census block: the 9,280,775 bytes that end where the text start begins
META_END = int(sys.argv[3]) if len(sys.argv) > 3 else None
if META_END is None:
    # record separator pattern: a run of tabs then 0x0b; find the first one
    m = re.search(rb'\t\x0b[\x80-\xff]', d)
    print('first record-like boundary at', m.start() if m else None)
    sys.exit()
CS, CE = META_END, META_END + 9280775
blk = d[CS:CE]
print('census block', CS, CE, 'first bytes', blk[:60])
if cost is not None:
    print('bits: metadata block %.0f B, census block %.0f B' % (cost[:CS].sum()/8, cost[CS:CE].sum()/8))
# records start with 0x0b? count candidates
starts = [m.start() for m in re.finditer(rb'(?<=[\t\n\x80-\xff])\x0b[\x80-\xff]', blk)]
print('record-start candidates', len(starts))
