"""Run from research/native. Keep failed observations in the denominator."""
import csv
import json
import re
import statistics
import sys
from pathlib import Path


def combined(samples,field):
    values=[s.get(field) for s in samples if s]
    if values and None not in values:
        return sum(values)


def delta(x,y):
    if x is not None and y is not None:
        return x-y


out=csv.writer(sys.stdout,lineterminator='\n')
out.writerow('api scenario accepted start_to_ready_ms pss_KiB uss_KiB rss_KiB wait_ms wait_ticks input_to_edge_ms input_to_send_ms send_to_receipt_ms input_to_receipt_ms input_to_close_ms'.split())
groups={}
for file in sorted(Path('evidence').glob('*/phase*/records.jsonl')):
    api=re.search('api([0-9]+)',file.parent.name)[1]
    for line in file.read_text().splitlines():
        r=json.loads(line)
        name=r['name']
        path=file.with_name(name+'.txt')
        text=path.read_text()
        event=r.get('event')
        edges=[int(t) for t in re.findall(r'(\d+) up=.* edge=',text) if event and int(t)>=event]
        a,b=r['before'],r['preEvent']
        same=bool(a[0]) and [s and s['pid'] for s in a]==[s and s['pid'] for s in b]
        ticks=delta(combined(b,'ticks'),combined(a,'ticks')) if same else None
        span=b[0]['ms']-a[0]['ms'] if same else None
        memory=[combined(b,x) for x in ['pssKiB','uss','rss']]
        delay=delta(r.get('received'),event)
        ready=delta(r.get('readyAt'),r['start'])
        out.writerow([api,name,r['accepted'],ready,*memory,span,ticks,
                      delta(min(edges),event) if edges else None,delta(r.get('sent'),event),
                      delta(r.get('received'),r.get('sent')),delay,delta(r.get('closed'),event)])
        if name.split('-')[1] in ('quiet','lock','saver'):
            groups.setdefault(name.split('-')[0],[]).append([r['accepted'],ready,*memory,delay])
for name,rows in groups.items():
    print(name,len(rows),sum(x[0] for x in rows),file=sys.stderr)
    for col,values in zip(['ready','PSS','USS','RSS','delay'],list(zip(*rows))[1:]):
        v=[t for t in values if t is not None]
        if v:
            print(col,len(v),statistics.median(v),max(v),file=sys.stderr)
