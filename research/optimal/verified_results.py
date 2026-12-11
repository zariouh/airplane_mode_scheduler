"""Produce the late cohort addendum from verified device telemetry and event tables."""
import csv
from pathlib import Path
import argparse

def service_stop_delay(folder, mode, decision_ms):
    """Find the service's own destruction record, including in a separate PID."""
    stops = []
    for log in folder.glob(f'locked-{mode}-events-*.txt'):
        for line in log.read_text().splitlines():
            if line.endswith(' service_stopped'):
                timestamp = int(line.split()[0])
                if timestamp >= decision_ms:
                    stops.append(timestamp)
    return min(stops) - decision_ms if stops else None

def generate(raw,evidence):
    decisions=list(csv.DictReader((evidence/'decisions.csv').open()))
    text=['# Verified interactive cohorts','',
        'Each included cohort passed an actual awake/unlocked and asleep/swipe-keyguard calibration **before** enrollment. The host checked that the phone was awake/unlocked after arming and just before its one measured lock, then confirmed asleep or dozing with keyguard showing. The data include the foreground and non-foreground controls on the same AVD. A dash means that no post-lock eligibility decision appeared before the observation ended. Times include Android input delivery.','',
        '| API | Experiment | Time observed after lock | Candidate | Lock to read-only eligibility | Delivery source |',
        '| --- | --- | ---: | --- | ---: | --- |']
    groups={}
    cleanup=[]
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
            if study == 'verified-parallel-wait' and row['mode'] in ('retained', 'split') and lat:
                decision_ms = int(row['lock_ms']) + int(lat)
                delay = service_stop_delay(d, row['mode'], decision_ms)
                cleanup.append((api, int(trial), row['mode'], delay))
        if data:groups[(api,trial)] = (d.name,(d/'viewport.tsv').read_text().strip())
    if not groups:return
    if cleanup:
        text.extend(['', '## Foreground observer cleanup', '',
            'Elapsed time from the read-only eligibility decision to the service’s own destruction record. For the separate observer the two records come from different PIDs on the same boot. The Android process may remain cached after the service stops.', '',
            '| API | Interactive wait | Observer | Decision to service stop |',
            '| --- | --- | --- | ---: |'])
        for api, minutes, mode, delay in sorted(cleanup):
            observed = f'{delay} ms' if delay is not None else 'No stop recorded'
            text.append(f'| {api} | {minutes} min | {mode} | {observed} |')
    text.extend(['','## Device-side checks',''])
    for folder,checks in groups.values():text.extend([folder,'','```text',checks,'```',''])
    text.append('The valid reruns are distinct from the excluded original Android 16 intervals in which the emulator was already asleep. The idle-job horizon is intentionally much longer than the prompt-lock horizon. Read the [main report](../REPORT.md) and [raw event excerpts](conditional.txt) for interpretation.')
    (evidence/'verified-locks.md').write_text('\n'.join(text)+'\n')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('artifacts',type=Path);p.add_argument('evidence',type=Path)
    a=p.parse_args();generate(a.artifacts,a.evidence)
