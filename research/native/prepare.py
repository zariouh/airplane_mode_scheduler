"""Build on a temporary copy of the previous lab. Never edit the app."""
from pathlib import Path
from shutil import copytree
import sys

lab=Path(__file__).resolve().parent
dst=Path(sys.argv[1])
copytree(lab.parent/'root-assisted',dst,ignore=lambda d,n:['evidence'])
def patch(file, pairs):
    f=dst/file
    s=f.read_text()
    for old,new in pairs:
        assert old in s,old
        s=s.replace(old,new,1)
    f.write_text(s)

patch('RootLab.java',[
    ('mark("closed");','mark("closed source="+new Throwable().getStackTrace()[1]);'),
    ('public static class Watch extends RootService {','''public static class Watch extends RootService {
        public boolean onUnbind(Intent i){mark("unbind");return super.onUnbind(i);}
'''),
    ('h.postDelayed(this::close,deadline-now());','h.postDelayed(()->{mark("deadline");close();},deadline-now());')])
patch('run.py',[
    ('stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL','stdout=(out/"bootstrap.txt").open("a"),stderr=subprocess.STDOUT'),
    ('pssKiB=int', '''rss=int(re.search(r"^Rss:\\s+(\\d+)",pss,re.M)[1]) if match else None,
                uss=sum(map(int,re.findall(r"^Private_(?:Dirty|Clean):\\s+(\\d+)",pss,re.M))),
                parent=stat[1],pssKiB=int'''),
    ('time.sleep(91*60)',(lab/'boundary.inc').read_text().strip()),
    ('time.sleep(55)  # let a freshly booted AVD finish its system setup','time.sleep(int(os.getenv("STABILIZE",0)))'),
    ('proc.wait(timeout=3)','proc.wait(timeout=3)'),
    ('assert not pid(\'phase9-probe\')','''assert not pid('phase9-probe')
    if proc: print("bootstrap_final",proc.returncode,stamp())''')])

if len(sys.argv)>2:
    from shutil import copy
    copy(lab/'gate.c',dst)
    patch('build.sh',[('javac --release', '''mkdir -p lib/x86_64
compiler=$(find "$sdk/ndk" -name x86_64-linux-android33-clang | sort -V | tail -1)
"$compiler" -Os -fPIC -shared -Wl,-z,max-page-size=16384 -o lib/x86_64/libgate.so "$here/gate.c"
javac --release'''),('keytool -genkeypair','zip -q resources.apk lib/x86_64/libgate.so\nkeytool -genkeypair')])
    patch('RootLab.java',[
        ('static long now()', '''static native int expiry(long end);
    static native int edge(long minimum,long end,boolean interactive,boolean locked,boolean allowSettle);
    static long now()'''),
        ('boolean guarded=getIntent()', '''if(extended)min=start+300000L;
        if("expires".equals(mode))end=start+8000;
        boolean guarded=getIntent()'''),
        ('else if("service".equals(mode))','else if(!"bound".equals(mode))'),
        ('new Intent(this,Control.class).putExtra("ticket",pi)','''new Intent(this,Control.class).putExtra("ticket",pi)
                    .putExtra("hybrid",!"service".equals(mode)).putExtra("min",min)
                    .putExtra("guarded",guarded).putExtra("identity",id)'''),
        ('new Intent(this,Anchor.class).putExtra("ticket",pi)','new Intent(this,Anchor.class).putExtra("ticket",pi).putExtra("min",min)'),
        ('boolean radio,closed,broadcast;', 'boolean radio,closed,broadcast,hybrid; ParcelFileDescriptor timer;'),
        ('h.postDelayed(()->{mark("deadline");','hybrid=i.getBooleanExtra("hybrid",false);\n            '+(lab/'hybrid.inc').read_text().strip()+' h.postDelayed(()->{mark("deadline");'),
        ('if(now()<minimum)', '''if(hybrid){
                    int decision=edge(minimum,deadline,interactive,locked,src.equals("screen_off"));
                    mark("gate="+decision);
                    if(decision<0){close();return;}
                    if(decision==2){if(!h.hasCallbacks(settle))h.postDelayed(settle,1000);return;}
                    if(decision!=1)return;
                }
                if(now()<minimum)'''),
        ('if(revoke!=null)', '''if(timer!=null){
                    Looper.myQueue().removeOnFileDescriptorEventListener(timer.getFileDescriptor());
                    try{timer.close();}catch(java.io.IOException e){mark("close_error");}
                    timer=null;
                }
                if(revoke!=null)''')])
    patch('run.py',[
        ("'--ez radio',", "'--ez identified true','--ez radio',"),
        ("if case=='expire':","""if case=='cancel':
        sh('am start -W -n',pkg+'/.RootLab --es mode cancel')
        time.sleep(2)
    elif case=='timeout':
        time.sleep(10)
    elif case=='expire':"""),
        ("assert result['ready'] and root and anchor", "assert result['ready'] and anchor"),
        ('str(proc.poll())','str(proc.poll() if proc else None)'),
        ('for seconds in [300,590,660,720]:','for seconds in [300,900,1800,3600,5400,5580]:'),
        ('result["before"][1]["ms"]','result["before"][0]["ms"]'),
        ("if os.getenv('LONG_WAIT') == 'deadline':", """if os.getenv('LONG_WAIT') == 'screen':
    time.sleep(20)
    for name in ('service-quiet hybrid-quiet bound-quiet bound-lock hybrid-lock service-lock '
                 'hybrid-saver service-saver bound-saver hybrid-cancel expires-timeout '
                 'bound-kill bound-loss hybrid-kill').split():
        trial(name)
elif os.getenv('LONG_WAIT') == 'extended':
    time.sleep(25)
    trial('service-extended')
elif os.getenv('LONG_WAIT') == 'deadline':""")])
if sys.argv[-1]=='long':
    copy(lab/'long.py',dst)
    patch('RootLab.java',[
        ('end=min+60000','end=start+126*60000L'),
        ('deadline>now()+96*60000L','deadline>now()+(c instanceof Control ? 126 : 96)*60000L')])
    patch('run.py',[("if os.getenv('LONG_WAIT') == 'screen':","""if os.getenv('LONG_WAIT') == 'long':
    import long
    long.observe(sys.modules[__name__])
elif os.getenv('LONG_WAIT') == 'screen':""")])
if sys.argv[-1]=='stress':
    patch('RootLab.java',[
        ('if(extended)min=', '''if(getIntent().getBooleanExtra("gate",false))min=start+12000L;
        if(extended)min='''),
        ('public void onDestroy(){if(probe!=null)probe.close();mark("destroyed");}', '''public void onTrimMemory(int level){mark("trim="+level);}
        public void onDestroy(){if(probe!=null)probe.close();mark("destroyed");}''')])
    patch('run.py',[
        ("'--ez identified true',","'--ez gate',str(case=='relatch').lower(),'--ez identified true',"),
        ("if case=='cancel':","""if case=='relatch':
        result['early']=stamp()
        sh('input keyevent KEYCODE_SLEEP')
        time.sleep(2)
        wake()
        time.sleep(11)
        result['event']=stamp()
        sh('input keyevent KEYCODE_SLEEP')
        until('receipt',8)
    elif case=='trim':
        result['trim']=sh('am send-trim-memory',pkg+':anchor','MODERATE')
        time.sleep(2)
        result['postTrim']=sample(anchor)
        result['event']=stamp()
        sh('input keyevent KEYCODE_SLEEP')
        until('receipt',8)
    elif case=='reclaim':
        result['reclaim']=sh('am kill',pkg)
        time.sleep(3)
        (out/(name+'-exit.txt')).write_text(sh('dumpsys activity exit-info',pkg))
        result['event']=stamp()
        sh('input keyevent KEYCODE_SLEEP')
        until('receipt',5)
    elif case=='cancel':"""),
        ("if os.getenv('LONG_WAIT') == 'screen':","""if os.getenv('LONG_WAIT') == 'stress':
    time.sleep(25)
    for name in ('bound-reclaim service-reclaim bound-trim service-trim hybrid-trim '
                 'hybrid-relatch service-relatch bound-relatch hybrid-update bound-update').split():
        trial(name)
elif os.getenv('LONG_WAIT') == 'screen':""")])
if sys.argv[-1]=='load':
    copy(lab/'load.c',dst)
    patch('build.sh',[('javac --release','"$compiler" -Os -o load "$here/load.c"\njavac --release')])
    patch('run.py',[
        ("if case=='cancel':","""if case=='load':
        result['available']=sh('grep MemAvailable /proc/meminfo')
        assert int(result['available'].split()[1])>450000
        pressure=subprocess.Popen(['adb','shell','/data/local/tmp/observer-load'],stdout=subprocess.PIPE,text=True)
        result['load']=pressure.stdout.readline().strip()
        assert 'resident-request' in result['load']
        result['trim']=sh('am send-trim-memory',pkg+':anchor','RUNNING_MODERATE')
        time.sleep(2)
        result['underLoad']=sh('grep MemAvailable /proc/meminfo')
        result['mem']=sh('grep VmRSS /proc/'+result['load'].split('pid=')[1]+'/status')
        result['event']=stamp()
        sh('input keyevent KEYCODE_SLEEP')
        until('receipt',8)
        result['pressureExit']=pressure.wait(timeout=25)
    elif case=='cancel':"""),
        ("if os.getenv('LONG_WAIT') == 'screen':","""if os.getenv('LONG_WAIT') == 'load':
    time.sleep(25)
    adb('push',build/'load','/data/local/tmp/observer-load')
    sh('chmod 0555 /data/local/tmp/observer-load')
    for name in ('service-load','hybrid-load','bound-load'):
        trial(name)
elif os.getenv('LONG_WAIT') == 'screen':""")])
