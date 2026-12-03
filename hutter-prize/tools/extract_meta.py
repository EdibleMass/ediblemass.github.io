import sys, re, mmap, calendar
f = open(sys.argv[1],'rb'); m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
pat = re.compile(rb'<page>\n    <title>(.*?)</title>\n    <id>(\d+)</id>\n(?:    <restrictions>(.*?)</restrictions>\n)?    <revision>\n      <id>(\d+)</id>\n      <timestamp>(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)Z</timestamp>\n      <contributor>\n        (?:<username>(.*?)</username>\n        <id>(\d+)</id>|<ip>(.*?)</ip>)\n      </contributor>\n(      <minor />\n)?(?:      <comment>(.*?)</comment>\n)?      <text xml:space="preserve">(#REDIRECT|#redirect|#Redirect)?', re.S)
out = open(sys.argv[2],'w')
n=0; pages = m.rfind(b'<page>')
for mo in pat.finditer(m):
    t, pid, restr, rid, Y,Mo,D,h,mi,s, user, uid, ip, minor, comment, redir = mo.groups()
    ts = calendar.timegm((int(Y),int(Mo),int(D),int(h),int(mi),int(s)))
    out.write('\t'.join([pid.decode(), rid.decode(), str(ts), (user or b'').decode('utf-8','replace'), (uid or b'').decode(), (ip or b'').decode('utf-8','replace'), '1' if minor else '0', '1' if redir else '0', str(len(comment) if comment is not None else -1), '1' if restr else '0', str(mo.start())])+'\n')
    n+=1
out.close()
print('pages matched', n, 'count of <page> tags', len(re.findall(rb'<page>', m[:50_000_000])), '(in first 50MB)')
