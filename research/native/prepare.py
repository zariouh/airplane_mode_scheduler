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
