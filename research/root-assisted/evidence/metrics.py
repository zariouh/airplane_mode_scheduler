"""Recompute the research summary with the Python standard library. No device needed."""
from pathlib import Path
from statistics import median
import re
import json

root = Path(__file__).parent


def delta(a, b):
    return a-b if a is not None and b is not None else '-'


def samples(a, b):
    if not a or not b:
        return '-'
    return '+'.join(f"{y['pssKiB']}KiB/{y['ticks']-x['ticks']}ticks/{y['ms']-x['ms']}ms"
                    if x and y and x['pid']==y['pid'] else '-' for x,y in zip(a,b))


print('Timing in elapsed ms. "-" means absent. PSS, tick deltas and spans in anchor+helper order.')
for folder in sorted(root.glob('50*/phase9-*')):
    print(folder.parent.name, folder.name)
    groups = {}
    for file in sorted(folder.glob('*.jsonl')):
        for line in file.read_text().splitlines():
            row = json.loads(line)
            if file.stem=='native':
                print('native', row)
                continue
            name = row.get('name',row.get('case'))
            f = folder/(name+'.txt')
            trace = f.read_text() if f.exists() else ''
            def at(marker):
                return next((int(x.split('PHASE9  : ')[1].split()[0])
                             for x in trace.splitlines() if marker in x),None)
            assert trace.count('accepted=true')<=1, name
            assert not any('accepted=true' in x and 'valid=false' in x for x in trace.splitlines())
            if name=='cancel':
                assert 'accepted=true' not in trace
            event = row.get('event',row.get('eligibleLock',row.get('firstLock')))
            ready, receipt = at('ready radio='), at('receipt')
            target = re.search(r' min=(\d+)', trace)
            if target and 'accepted=true' in trace:
                assert at('accepted=true') >= int(target[1])
            if file.stem=='cold':
                print(name, 'OFF-to-job',delta(at('cold_off'),row['off']), 'job-to-ready',delta(ready,at('cold_off')),
                      'early events', trace.count('before_min'), 'accepted',row.get('accepted'),
                      'lock-to-receipt',delta(receipt,event),'lock-to-accept',delta(at('accepted=true'),event),
                      'after-min',delta(at('accepted=true'),int(target[1]) if target else None),
                      samples(row.get('quietStart'),row.get('quietEnd')))
                continue
            mode,case,*_ = (name+'-').split('-')
            if file.stem=='records' and case in ('lock','quiet','saver'):
                group = groups.setdefault(mode,[])
                group.append(delta(receipt,event) if row['ready'] else 'no-start')
            print(name, 'launch-to-ready',delta(ready,row['start']), 'event-to-send/receipt/job',
                  delta(at(' sent'),event),delta(receipt,event),delta(at('job_delivery'),event),
                  'accepted',row.get('accepted'), 'closed-after',delta(at('closed'),row.get('stopAt',event)),
                  'after-target',delta(receipt,int(target[1])) if target and mode in ('exact','inexact') else '-',
                  samples(row.get('before'),row.get('preEvent')))
    for label, group in groups.items():
        latencies = sorted(x for x in group if isinstance(x,int))
        print(label,'receipts/ready/total',len(latencies),len(group)-group.count('no-start'),len(group),
              'values',latencies,'median',median(latencies) if latencies else '-')
