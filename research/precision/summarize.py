"""Turn filtered emulator traces into comparable elapsed-time rows."""
from pathlib import Path
import csv, re, sys
w = csv.writer(sys.stdout,lineterminator='\n')
w.writerow('run case id quota requested_ms receiver_ms lateness_ms evaluation_ms locked interactive smart idle saver pid cpu_ms'.split())
for f in sorted(Path(__file__).with_name('evidence').glob('*/api*.txt')):
    log=f.read_text()
    quota=set(re.findall(r'allow_while_idle_quota=(\d+)',log))
    assert len(quota)==1
    armed=dict(re.findall(r'(first|off|count)=(\d+)',next(l for l in log.splitlines() if 'armed mode=' in l)))
    found={}
    for l in set(log.splitlines()):
        if ' late=' not in l:continue
        r=dict(re.findall(r'(\w+)=(\w+)',l))
        assert int(r['received'])>=int(r['due'])
        assert r['id'] not in found
        found[r['id']]=r
    for n in range(int(armed['count'])+1):
        due=int(armed['off']) if not n else int(armed['first'])+(n-1)*310000
        r=found.get(str(n),{})
        assert int(r.get('due',due))==due
        w.writerow([f.parent.name,f.stem,n,next(iter(quota)),due]+[r.get(k,'') for k in
            'received late check locked interactive smart idle saver pid cpu'.split()])
