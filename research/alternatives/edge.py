"""Prepare one late failure and one conditional OFF retry on a disposable copy."""
from pathlib import Path

def patch(file, old, new):
    p=Path(file)
    text=p.read_text()
    assert text.count(old)==1
    p.write_text(text.replace(old,new))

# Insert into the scheduler completion, only after a failed original OFF with ownership.
patch('src/Lab.java','pending.finish();','''try {
                    if (!on && "scheduled".equals(op) && setting(c)==1 &&
                            store(c).getBoolean("owed",false)) {
                        long due=t()+13000;
                        Intent retry=new Intent(c,Tick.class).putExtra("due",due)
                            .putExtra("start",store(c).getLong("start",-1)).putExtra("retry",true);
                        c.getSystemService(AlarmManager.class).setExactAndAllowWhileIdle(
                            AlarmManager.ELAPSED_REALTIME_WAKEUP,due,
                            PendingIntent.getBroadcast(c,3,retry,PendingIntent.FLAG_IMMUTABLE));
                        log("one simulated retry due="+due);
                    }
                } finally { pending.finish(); }''')
patch('src/Tick.java','?"watch":"scheduled"', '?"watch":i.getBooleanExtra("retry",false)?"retry":"scheduled"')
p=Path('loss.py')
s=p.read_text()
s=s[:s.index('    if one(False)')]+'''    # Sample cold stationary cost of the required processes, then challenge readiness.
    sh('am kill '+pkg)
    for app in (owner,'shizuku_server','libshizuku.so'):
        pid=sh('pidof '+app)
        if pid.isdigit():
            log('PSS KiB',app,pid,sh('dumpsys meminfo '+pid+" | grep 'TOTAL PSS:'"))
    sh("dumpsys battery unplug; cmd power set-mode 1")
    time.sleep(3)
    t=time.monotonic()
    host('arm')
    sh('am kill '+pkg+'; input keyevent SLEEP')
    off=t+(29.5 if os.environ["API"]=="36" else 24.5)
    sleep_until(off-10)
    assert sample('scheduled ON')=='1'
    # Request cached-process trimming. Check PIDs, Android can decline the request.
    log('trim',sh('am send-trim-memory '+owner+' RUNNING_LOW'))
    sh('am kill '+pkg+'; am kill '+owner)
    processes('after manager trim and background kill request')
    pid=sh('pidof shizuku_server')
    assert pid.isdigit()
    sleep_until(off-0.8)
    log('inject late server death',pid,sh('kill -9 '+pid))
    sleep_until(off+5)
    sample('after original OFF')
    processes('early')
    sleep_until(off+11)
    processes('before retry')
    sleep_until(off+24)
    sample('after retry')
''' + s[s.index('try:\n    main()'):]
p.write_text(s)
