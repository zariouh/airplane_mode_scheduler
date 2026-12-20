"""Offline trace assertions. Success means expected outcomes including intentionally failed OFF."""
from pathlib import Path
import re

e = Path(__file__).resolve().parent / 'evidence'

def read(name):
    t = (e / (name+'.txt')).read_text()
    assert 'uid=2000(shell)' in t and 'Enforcing' in t
    return t

def state(t, label):
    rows = [line for line in t.splitlines() if label+' mode/wifi' in line]
    out = []
    for line in rows:
        assert 'Wifi is disabled' in line and line.rstrip().endswith(' 0'), line
        values = re.search(r'adbWifi (\d).*mVoiceRegState=(\d).*mDataRegState=(\d).*Active default network: (\w+)',line)
        assert values, line
        mode,v,d,n = values.groups()
        assert v == d == ('3' if mode=='1' else '0'), line
        out.append((int(mode), n!='none'))
    return out

def ms(t, tag):
    return int(re.search(r't=(\d+) .*?'+tag,t)[1])

for api in ('35','36'):
    for method in ('shevery','night','next'):
        name = ('initial-' if api=='35' and method!='night' else '') + method+'-'+api
        text = read(name)
        parent = method!='next'
        count = 2 if parent else 1
        assert state(text,'scheduled ON') == [(1,False)]*count
        assert state(text,'original OFF') == ([(0,True),(1,False)] if parent else [(1,False)])
        assert text.count('target=true workerUid=2000 exit=0') == count
        assert text.count('target=false workerUid=2000 exit=0') == int(parent)
        assert len(re.findall(r'entry=alarm .*interactive=false locked=true',text)) == 2*count
        ids = re.findall(r'shell\s+(\d+)\s+(\d+)\s+\d+ shizuku_server',text)
        if parent:
            assert ids[0][1]==ids[-1][1] and ids[0][0]!=ids[-1][0]
        ticks = re.findall(r'stat pid usr sys ticks (\d+) (\d+) (\d+)',text)
        assert ticks[0][0]==ticks[1][0]
        late = re.findall(r'entry=alarm target=false lateMs=(\d+)',text)
        print(name,'PID/parent',ids[0],ids[-1],'OFF lateness ms',late,'server PSS KiB',
              re.findall(r'TOTAL PSS:\s+(\d+)', text),'tick delta',
              sum(map(int,ticks[1][1:]))-sum(map(int,ticks[0][1:])))
    ui = read('chooser-voice-'+api)
    assert 'tap disposable assistant experiment' in ui
    assert len(re.findall('interactive=false locked=true idle=true .*voice action on=',ui))==2
    assert state(ui,'after ON')==[(1,False)] and state(ui,'after scheduled OFF')==[(0,True)]
    boot = read('voice-'+api)
    assert state(boot,'before reboot')==[(1,False)] and state(boot,'after reboot')==[(0,False)]
    print('assistant',api,'request to OFF event ms',ms(ui,'framework event=false')-ms(ui,'request on=false'),
          'postboot elapsed from revalidation ms',ms(boot,'framework event=false')-ms(boot,'revalidate overdue OFF'))
    for provider in ('night','shevery'):
        name = 'edge-'+provider+'-'+api
        t=read(name)
        assert state(t,'scheduled ON')==[(1,False)]
        assert state(t,'after original OFF')==[(1,False)]
        assert state(t,'after retry')==[(0,True)]
        assert t.count('one simulated retry')==1 and t.count('no server')==1
        assert t.count('target=false workerUid=2000 exit=0')==1
        cost=[int(n) for n in re.findall(r'PSS KiB .*?TOTAL PSS:\s+(\d+)',t)]
        due=int(re.search(r'alarm target=false due=(\d+)',t)[1])
        print(name,'late OFF reply ms',ms(t,'target=false workerUid')-due,
              'PSS manager, server, parent',cost,'MiB',round(sum(cost)/1024,2))
