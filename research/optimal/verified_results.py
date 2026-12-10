"""Produce the late cohort addendum from verified device telemetry and event tables."""
import csv
from pathlib import Path
import argparse

def generate(raw,evidence):
    decisions=list(csv.DictReader((evidence/'decisions.csv').open()))
    text=['# Verified interactive cohorts','',
        'Each included cohort passed an actual awake/unlocked and asleep/swipe-keyguard calibration **before** enrollment. The host checked that the phone was awake/unlocked after arming and just before its one measured lock, then confirmed asleep or dozing with keyguard showing. The data include the foreground and non-foreground controls on the same AVD. A dash means that no post-lock eligibility decision appeared before the observation ended. Times include Android input delivery.','',
        '| API | Experiment | Time observed after lock | Candidate | Lock to read-only eligibility | Delivery source |',
        '| --- | --- | ---: | --- | ---: | --- |']
    groups={}
    for d in sorted(raw.iterdir()):
        if not d.name.startswith(('calibrated-','verified-')) or not (d/'viewport.tsv').exists():continue
        if 'measured lock' not in (d/'viewport.tsv').read_text():continue
        if 'parallel' in d.name and not (d/'locked-power.txt').exists():continue
        if 'parallel' not in d.name and not (d/'end-records.json').exists():continue
        study=('verified-parallel-wait' if 'parallel' in d.name else 'verified-conditional')
        api=d.name.split('-api')[1][:2]
        trial=d.name.split('-minutes')[-1] if 'parallel' in d.name else d.name.split('-')[1]
        data=[r for r in decisions if (r['study'],r['api'],r['trial'])==(study,api,trial)]
        name=f'{trial} min interactive' if 'parallel' in d.name else ('cold main and observer PIDs' if trial=='cold' else 'lock after minimum')
        for row in data:
            lat=row['lock_to_decision_ms']
            horizon=(int(row['observation_end_ms'])-int(row['lock_ms']))/1000
            if row['decision_before_host_lock']=='True': raise ValueError(f"pre-lock decision in verified group: {row}")
            text.append(f"| {api} | {name} | {horizon:.1f} s | {row['mode']} | "+(f'{int(lat)/1000:.3f} s' if lat else '—')+f" | {row['decision_source'] or '—'} |")
        if data:groups[(api,trial)] = (d.name,(d/'viewport.tsv').read_text().strip())
    if not groups:return
    text.extend(['','## Device-side checks',''])
    for folder,checks in groups.values():text.extend([folder,'','```text',checks,'```',''])
    text.append('The valid reruns are distinct from the excluded original Android 16 intervals in which the emulator was already asleep. The idle-job horizon is intentionally much longer than the prompt-lock horizon. Read the [main report](../REPORT.md) and [raw event excerpts](conditional.txt) for interpretation.')
    (evidence/'verified-locks.md').write_text('\n'.join(text)+'\n')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('artifacts',type=Path);p.add_argument('evidence',type=Path)
    a=p.parse_args();generate(a.artifacts,a.evidence)
