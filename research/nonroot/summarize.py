"""Recompute matched baseline samples. Refuse absent or inconsistent data."""
from pathlib import Path
import re
import statistics as st

def stats(x):
    return f"n={len(x)} median={st.median(x):g} max={max(x)} ms"
for api in (35,36):
    s=Path(f'evidence/trial-{api}.txt').read_text()
    v=Path(f'evidence/voice-{api}.txt').read_text()
    assert 'ordinary cmd exit=255' in s and s.count('broadcast denied=SecurityException')>=3
    assert re.search('WSS only .*adbWifi 1 Wifi is enabled.*mVoiceRegState=0 mDataRegState=0',s)
    print(f"API {api}")
    for name,raw,sep in [('Shizuku',s,'cycle'), ('assistant',v,'scenario')]:
        paired = raw.split(sep+' locked')[1].split(sep+' loss')[0]
        assert len(re.findall('after ON .*adbWifi 1 .*mVoiceRegState=3 mDataRegState=3 .*Active default network: none',paired))==2
        assert len(re.findall('after OFF .*adbWifi 0 .*mVoiceRegState=0 mDataRegState=0 .*Active default network: [0-9]',paired))==2
        assert re.search('after OFF .*adbWifi 1 .*mVoiceRegState=3 mDataRegState=3 .*Active default network: none',raw.split(sep+' loss')[1])
        print(name, '2 normal/forced pairs; authority loss stranded ON')
        if name=='Shizuku':
            times=[int(n) for n in re.findall('workerUid=2000 exit=0 totalMs=(\\d+)',paired)]
            late=[int(n) for n in re.findall('lateMs=(\\d+)',paired)]
            assert len(times)==len(late)==4 and paired.count("pid absent")==4
            print("  alarm to entry",late,stats(late))
            print("  bind request to return",times,stats(times))
            print("  server PSS (KiB)",re.findall(r'TOTAL PSS: +(\d+)',s)[:2])
        else:
            req=re.findall(r't=(\d+).* request on=(true|false)',paired)
            events=re.findall(r't=(\d+).* framework event=(true|false)',paired)
            assert len(req)==len(events)==4 and [a for _,a in req]==[a for _,a in events]
            times=[int(e)-int(r) for (r,_),(e,_) in zip(req,events)]
            print("  request to broadcast",times,stats(times))
            print("  app PSS after role assignment (KiB)",re.findall(r'TOTAL PSS: +(\d+)',v)[0])
    # Require the negative controls as well as the successful cases.
    lost = s.split('cycle loss')[1].split('cycle manager')[0]
    assert 'no server' in lost and 'entry=alarm target=false' in lost
    assert re.search(r'after explicit recovery entry .*adbWifi 0 ',lost)
    assert 'after reboot no server' in s
    assert 'manager force stop' in s
    assert re.search(r'entry=alarm target=false .*grant=-1 owed=true.*permission=0.*target=false workerUid=2000',s,re.S)
    race=Path(f'evidence/voice-swipe-{api}.txt').read_text()
    fix=Path(f'evidence/voice-controlled-{api}.txt').read_text()
    def span(trace, a, b):
        x,y=re.search(r't=(\d+)[^\n]*'+a+r'.*?t=(\d+)[^\n]*'+b,trace,re.S).groups()
        return int(y)-int(x)
    print("  OFF before natural readiness ms",span(race,' active=false [^\n]*request on=false',' ready'))
    assert re.search('after original OFF .*adbWifi 1 ',race)
    assert 'locked=true' in fix and 'voice action on=false' in fix and 'framework event=false' in fix
    assert re.search('after original OFF .*adbWifi 0 .*mVoiceRegState=0 mDataRegState=0 .*Active default network: [0-9]',fix)
    print("  controlled OFF wait to re-evaluation ms",span(fix,'pending OFF awaiting role','resume same OFF after ready'))
