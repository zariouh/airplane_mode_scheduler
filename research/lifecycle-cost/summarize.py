"""Write compact, reproducible evidence from the short observer probe artifacts."""
import argparse
import json
from pathlib import Path


def events(row):
    return sorted((line for trace in row['events'].values() for line in trace.splitlines()),
                  key=timestamp)


def find(log, phrase):
    return next((line for line in log if ' ' + phrase in line), None)


def timestamp(line):
    return int(line.split()[0])


def delta(start, end):
    return f'{timestamp(end) - start} ms' if start is not None and end else '—'


def pid(row, process):
    return row['processes'][process]['pid']


def summarize(root, output):
    table = [
        '# Short split-observer probe',
        '',
        'The radio setting is changed once by the test host to fire the content job. '
        'The observer only submits a private read-only ticket.',
        '',
        '| API | Entry and case | Admission | Request to service start | Pre-lock main / observer PID | Lock to evaluation | Decision to service stop |',
        '| --- | --- | --- | ---: | --- | ---: | ---: |',
    ]
    details = []
    for artifact in sorted(root.glob('lifecycle-cost-api*')):
        api = artifact.name.removeprefix('lifecycle-cost-api')
        before = json.loads((artifact / 'before-interruption.json').read_text())['mode']
        ready = json.loads((artifact / 'before-lock.json').read_text())['mode']
        after = json.loads((artifact / 'locked.json').read_text())['mode']
        timing = json.loads((artifact / 'markers.json').read_text())
        window = timing['last_locked_sample_ms'] - timing['lock_ms']
        details.extend([
            f'## API {api}', '',
            f'The first locked-state sample was {window / 1000:.2f} seconds after the input.',
            '', '```text', (artifact / 'viewport.tsv').read_text().strip(), '```', '',
        ])
        for mode, row in after.items():
            assert not pid(before[mode], 'main'), f'{mode} was warm before interruption'
            log = events(row)
            request = find(log, 'fgs_request')
            rejected = find(log, 'fgs_api_rejected')
            missing_access = find(log, 'missing_exact_access')
            accepted = find(log, 'fgs_api_accepted')
            started = find(log, 'service_started')
            stopped = find(log, 'service_stopped')
            decision = find(log, 'eligible live')
            if decision:
                assert timestamp(decision) >= timing['lock_ms'], log
                assert timestamp(decision) <= timing['last_locked_sample_ms'], log
            foreground = started and mode in ('exactsplit', 'contentexempt')
            if foreground:
                assert not pid(ready[mode], 'main'), mode
            if rejected:
                result = 'Denied'
            elif missing_access:
                result = 'No exact-alarm access'
            elif started:
                result = 'Entered foreground'
            else:
                result = 'Pending'
            table.append(
                f"| {api} | {mode} | {result} | {delta(timestamp(request) if request else None, started)} | "
                f"{pid(ready[mode], 'main') or 'absent'} / {pid(ready[mode], ':watch') or 'absent'} | "
                f"{delta(timing['lock_ms'], decision)} | "
                f"{delta(timestamp(decision) if decision else None, stopped)} |"
            )
            details.extend([f'### {mode}', '', '```text', *log, '```', ''])
            if started and stopped and not decision:
                details.extend([
                    f'The observer reached service destruction {delta(timestamp(started), stopped)} '
                    'after start without a live evaluation.', '',
                ])
            if accepted and not started:
                details.extend(['The API accepted the request. Service entry was not recorded.', ''])
        facilities = json.loads((artifact / 'facilities.json').read_text())
        power = [line for line in facilities['service list'].splitlines()
                 if 'PowerStats' in line or 'suspend_control' in line]
        suspend = facilities['dumpsys suspend_control_internal --suspend_stats'].splitlines()
        details.extend(['### Available facility checks', '', '```text', *power, *suspend[:5], '```', ''])
    assert details, 'No complete lifecycle artifacts'
    output.write_text('\n'.join(table + [''] + details).rstrip() + '\n')


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('artifacts', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    summarize(args.artifacts, args.output)
