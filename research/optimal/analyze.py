"""Summarize downloaded GitHub Actions artifacts using device elapsed time. Python 3."""
import argparse
import csv
import json
import re
from pathlib import Path

def rows_for_lock(api, group, label, mode, logs, lock, end, before=None, after=None, viewport=None):
    lines=sorted((int(l.split()[0]),l) for data in logs for l in data.splitlines() if re.match(r'^\d+ up=',l))
    arms=[(t,l) for t,l in lines if ' arm ' in l]
    if not arms:return None
    _,arm=arms[-1]
    due=int(re.search(r' due=(\d+)',arm)[1])
    cutoff=int(re.search(r' end=(\d+)',arm)[1])-300000
    arrivals=[(t,l) for t,l in lines if lock<=t<=end and ' event ' in l]
    choices=[(t,l.split(' eligible ')[1]) for t,l in lines if t<=end and ' eligible ' in l]
    chosen=next(((t,x) for t,x in choices if t>=lock),None)
    decision=chosen[0] if chosen else None
    event=arrivals[0][0] if arrivals else None
    already_done=any(t<lock for t,_ in choices) and label!="reboot"
    rest_seen=any(lock<=t<=end and "interactive=false locked=true" in l for t,l in lines)
    valid=label not in ('package-update','reboot','user-stop','short-session') and max(lock,due)<=cutoff and not already_done and viewport!="Asleep" and mode!="control"
    # A new boot has an independent elapsed clock. Never calculate cross-boot latency.
    if label=='reboot': decision=None;event=None
    return dict(api=api,study=group,trial=label,mode=mode,open_window_at_lock=valid,prelock_wakefulness=viewport,
        decision_before_host_lock=already_done,rest_seen_in_recipient_logs=rest_seen,minimum_ms=due,lock_ms=lock,
        observation_end_ms=end,lock_to_first_received_ms=event-lock if event is not None else None,
        lock_to_decision_ms=decision-lock if decision is not None else None,
        due_and_locked_to_decision_ms=decision-max(due,lock) if decision is not None else None,
        decision_source=chosen[1] if chosen else '',wakeup_type_alarm_registrations=sum(' alarm_set ' in l for t,l in lines),
        alarm_callbacks=sum(bool(re.search(' check (initial|next|last) ',l)) for t,l in lines),
        live_callbacks=len(arrivals),idle_callbacks=sum(' check idle ' in l for _,l in lines),
        decision_count=len(choices),pid_before=before,pid_after=after)

def mark(path,label):
    return round(1000*float(next(l.split('\t')[0] for l in path.read_text().splitlines() if l.split('\t')[1]==label)))

def write(path,rows):
    if not rows:return
    with path.open('w',newline='') as f:
        w=csv.DictWriter(f,rows[0].keys(),lineterminator='\n');w.writeheader();w.writerows(rows)

def proc_cpu(raw):
    parts=raw.rsplit(') ',1)[-1].split()
    return sum(map(int,parts[11:13])) if len(parts)>12 and parts[11].isdigit() else None

def pss_kib(text):
    match=re.search(r'TOTAL PSS:\s*([\d,]+)',text) or re.search(r'^\s*TOTAL\s+(\d+)',text,re.M)
    return int(match[1].replace(',','')) if match else None

def wakefulness(text):
    match=re.search(r'^\s*mWakefulness=(\w+)',text,re.M)
    return match[1] if match else None

def summarize(raw, out):
    out.mkdir(parents=True,exist_ok=True)
    trials=[];waiting=[];dedicated=[]; costs=[]
    for folder in sorted([*raw.glob('optimal-api*-minutes*'),*raw.glob('verified-parallel-api*-minutes*'),*raw.glob('calibrated-parallel-api*-minutes*')]):
        m=re.fullmatch(r'(?:optimal|verified-parallel|calibrated-parallel)-api(\d+)-minutes(\d+)',folder.name)
        if not m or not (folder/'locked-process.json').exists():continue
        api,minutes=map(int,m.groups())
        lock=mark(folder/'host.tsv','lock');end=mark(folder/'host.tsv','end')
        path=folder/'quiet-process.json'
        if not path.exists():continue
        snapshots=[{r['name']:r for r in json.loads((folder/(label+'-process.json')).read_text())} for label in ['start','quiet','locked']]
        group='verified-parallel-wait' if folder.name.startswith(('verified','calibrated')) else 'parallel-wait'
        screen=wakefulness((folder/'quiet-power.txt').read_text())
        for mode in ['control','standard','hybrid','early','exempt','retained','split','display']:
            pkg='org.goairplane.'+mode
            logs=[p.read_text() for p in folder.glob('locked-'+mode+'-events-*')]
            result=rows_for_lock(api,group,str(minutes),mode,logs,lock,end,snapshots[1][pkg]['pid'],snapshots[2][pkg]['pid'],screen)
            if result:trials.append(result)
            for name in [pkg,pkg+':watch']:
                a,b=[s[name] for s in snapshots[:2]]
                matched=bool(a['pid'] and b['pid']==a['pid'] and a.get('ticks') is not None and b.get('ticks') is not None)
                waiting.append(dict(api=api,study=group,minutes=minutes,process=name,pid_start=a['pid'],pid_quiet=b['pid'],
                    quiet_cpu_ticks=b['ticks']-a['ticks'] if matched else None,resident_pages=b.get('rss_pages')))
    for folder in sorted(raw.glob('optimal-states-api*')):
        for path in sorted(folder.glob('*.json')):
            data=json.loads(path.read_text())
            for mode,r in data['modes'].items():
                line=rows_for_lock(data['api'],'lifecycle-'+path.name.split('-')[0],data['case'],mode,r['logs'].values(),
                    data['lock_ms'],data['end_ms'],r['before_lock'][''],r['after'][''],wakefulness(data['power_before']))
                if line:trials.append(line)
    for folder in sorted([*raw.glob('optimal-gate-*-api*'),*raw.glob('verified-cold-api*'),*raw.glob('verified-late-api*'),*raw.glob('calibrated-cold-api*'),*raw.glob('calibrated-late-api*')]):
        case,api=re.fullmatch(r'(?:optimal-gate|verified|calibrated)-(\w+)-api(\d+)(?:-minutes0)?',folder.name).groups()
        group='verified-conditional' if folder.name.startswith(('verified','calibrated')) else 'conditional'
        if not (folder/'end-records.json').exists():continue
        lock=mark(folder/'gate.tsv','lock'); end=mark(folder/'gate.tsv','end')
        for mode,r in json.loads((folder/'end-records.json').read_text()).items():
            logs=[v for k,v in r.items() if k.startswith('events-')]
            line=rows_for_lock(api,group,case,mode,logs,lock,end,viewport=wakefulness((folder/'before-power.txt').read_text()))
            if line:trials.append(line)
    for folder in sorted(raw.glob('optimal-resources-api*')):
        api=int(folder.name.split('api')[-1])
        for path in sorted(folder.glob('resource-*.json')):
            data=json.loads(path.read_text())
            mode=data['mode']; scope=data['round']; s=data['start']; q=data['quiet']; e=data['end']
            line=rows_for_lock(api,'single-package',str(scope),mode,data['logs'].values(),round(data['lock_ms']),round(1000*e['elapsed']),
                q['process']['pid'],e['process']['pid'],wakefulness(q['power']))
            if line:trials.append(line)
            for key in ['process','process:watch']:
                a=s[key];b=q[key]
                ca=proc_cpu(a.get('stat',''));cb=proc_cpu(b.get('stat',''))
                matched=bool(a['pid'] and a['pid']==b['pid'] and ca is not None and cb is not None)
                timer=re.search(r'u\d+a\d+:org\.goairplane\.\w+ \+[^\n]*? (\d+) wakeups:',q['alarms'])
                dedicated.append(dict(api=api,round=scope,mode=mode,process=key,quiet_seconds=round(q['elapsed']-s['elapsed'],2),
                    start_pid=a['pid'],quiet_pid=b['pid'],ticks=cb-ca if matched else None,pss_kib=pss_kib(b.get('pss','')),
                    alarm_manager_wakeups_uid_cumulative=timer[1] if timer else None))
    for folder in sorted(raw.glob('optimal-root-quiet-api*')):
        if not (folder/'quiet.json').exists():continue
        api=int(folder.name.split('api')[-1])
        a,b=[json.loads((folder/(x+'.json')).read_text()) for x in ['start','quiet']]
        for name in ['daemon','root-client','control','gated','retained','split','split:watch']:
            r=a[name];s=b[name]
            ca=proc_cpu(r.get('stat',''));cb=proc_cpu(s.get('stat',''))
            match=bool(r['pid'] and r['pid']==s['pid'] and ca is not None and cb is not None)
            pss=re.search(r'^Pss:\s*(\d+) kB',s.get('mem',''),re.M)
            costs.append(dict(api=api,process=name,start_pid=r['pid'],end_pid=s['pid'],ticks=cb-ca if match else None,
                pss_kib=int(pss[1]) if pss else None))
    write(out/'decisions.csv',trials);write(out/'parallel-wait-cost.csv',waiting)
    write(out/'single-package-cost.csv',dedicated);write(out/'root-wait-cost.csv',costs)

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('artifacts',type=Path);p.add_argument('out',type=Path)
    a=p.parse_args();summarize(a.artifacts,a.out)
