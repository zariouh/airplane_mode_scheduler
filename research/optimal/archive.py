"""Preserve small, auditable text excerpts from the disposable AVD artifacts."""
import argparse
import json
import re
from pathlib import Path
from xml.etree import ElementTree

def section(buffer, label, value):
    buffer.extend(["",f"--- {label} ---",'\n'.join(line.rstrip() for line in value.splitlines()).rstrip()])

def archive(raw, out):
    out.mkdir(parents=True,exist_ok=True)
    writers={}
    def record(key,label,value): section(writers.setdefault(key,[]),label,value)
    for d in sorted(raw.iterdir()):
        if not d.is_dir(): continue
        if re.match(r'^(optimal|verified-parallel|calibrated-parallel)-api\d+-minutes',d.name) and (d/'locked-power.txt').exists():
            record("interactive",d.name,(d/'host.tsv').read_text())
            if (d/'viewport.tsv').exists(): record("interactive","viewport",(d/'viewport.tsv').read_text())
            for phase in ['start','quiet','locked']:
                power=(d/(phase+'-power.txt')).read_text()
                record("interactive",phase+' power','\n'.join(l.strip() for l in power.splitlines() if 'mWakefulness=' in l))
            for f in sorted(d.glob('locked-*-events-*')): record("interactive",f.name,f.read_text())
        if ('gate-' in d.name or d.name.startswith(('verified-cold','verified-late','calibrated-cold','calibrated-late'))) and (d/'end-records.json').exists():
            record("conditional",d.name,(d/'gate.tsv').read_text())
            if (d/'viewport.tsv').exists():record("conditional","viewport",(d/'viewport.tsv').read_text())
            for phase in ['before','locked','end']:
                rec=json.loads((d/(phase+'-records.json')).read_text())
                power=(d/(phase+'-power.txt')).read_text()
                record("conditional",phase,next((l.strip() for l in power.splitlines() if 'mWakefulness=' in l),'')+'\n'+'\n'.join(f"{m} pid={v['pid'] or '-'} job={v['job']}" for m,v in rec.items()))
                if phase=='end':
                    for m,v in rec.items():record("conditional",m,'\n'.join(x for k,x in v.items() if k.startswith('events-')))
        if d.name.startswith('optimal-states-'):
            for f in sorted(d.glob('*.json')):
                row=json.loads(f.read_text());record('lifecycle',d.name+' '+f.stem,
                    'lock_ms='+str(row['lock_ms'])+' observation_end_ms='+str(row['end_ms'])+'\n'+
                    '\n'.join('{} arm={} after_am_kill={} before_lock={} after={}'.format(m,v['armed'],v.get('after_am_kill'),v['before_lock'],v['after']) for m,v in row['modes'].items())+'\n'+
                    '\n'.join(l for v in row['modes'].values() for logfile in v['logs'].values() for l in logfile.splitlines() if ' eligible ' in l or 'check ' in l))
        if d.name.startswith('optimal-start-'):
            for f in sorted(d.glob('*.txt')):
                if f.name!='services.txt':record('foreground-admission',d.name+' '+f.name,f.read_text())
        if 'journey' in d.name and (d/'events.txt').exists():
            record('scheduled-radio',d.name,(d/'events.txt').read_text())
            x=ElementTree.parse(d/'state.xml').findtext(".//string[@name='boundedDiagnosticTrace']") or ''
            selected=['Research transport','Auto-resume check source','Auto-resume command','bounded automatic command wake lock',
                      'observer service entry','commandAuthorized=','edge=OFF','outcome=SUCCESS after=false','settling delivered']
            record('scheduled-radio','native events','\n'.join(l for l in x.splitlines() if any(k.lower() in l.lower() for k in selected)))
            record('scheduled-radio','instrumentation','\n'.join((d/'journey.txt').read_text().strip().splitlines()[-2:]))
        if 'root-' in d.name and (d/'root-host.txt').exists():
            record('root-handoff',d.name,(d/'root-host.txt').read_text())
            for f in sorted(d.glob('root-*.txt')):
                if f.name!='root-host.txt':record('root-handoff',f.name,f.read_text())
        if 'root-quiet' in d.name:
            record('root-handoff',d.name+' host lock elapsed and idle',(d/'lock.txt').read_text())
            record('root-handoff',d.name+' handoff',(d/'handoff.txt').read_text())
        if 'cancel' in d.name:
            for f in sorted(d.glob('*.json')):
                j=json.loads(f.read_text())
                record('root-invalidation',d.name+' '+f.stem,
                    f"host result={j['cmd'] if 'cmd' in j else 'expiry'}\nlive after treatment={j['two_seconds_after_treatment']} live after lock={j['after_lock']} application PID after={j['main_pid_after'] or '-'}\n"+
                    '\n'.join(l for l in j['logs'].splitlines() if any(k in l for k in ['root_bound','cancel_requested','root_destroyed','app_stopped','package_changed','observe_only','private_ticket_received','event_failed'])))
        if 'diagnostics' in d.name:
            for f in sorted(d.glob('*.txt')):record('exit-history',d.name+' '+f.name,f.read_text())
    for k,v in writers.items():(out/(k+'.txt')).write_text('\n'.join(v).strip()+'\n')

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('artifacts',type=Path);p.add_argument('out',type=Path)
    a=p.parse_args();archive(a.artifacts,a.out)
