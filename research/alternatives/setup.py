"""Prepare a runner-local copy of the Phase 10.1 fixture."""
import os,sys,json,hashlib,zipfile,subprocess
from pathlib import Path
p=Path
manager=os.environ['MANAGER']
def fetch(key,dest):
    url,sha=json.loads(p('pins.json').read_text())[key]
    subprocess.run(['curl','--max-time','60','--retry','1','-fsSL',url,'-o',dest],check=True)
    assert hashlib.sha256(p(dest).read_bytes()).hexdigest()==sha
fetch(manager,'manager.apk')
if manager=='night': fetch('stub','stub.apk')
if manager=='shevery':
    p('stub.apk').write_bytes(zipfile.ZipFile('manager.apk').read('assets/shevery-stub.apk'))
build=p('build.sh')
lines=build.read_text().splitlines()
build.write_text('\n'.join('cp manager.apk "$out/manager.apk"' if 'RikkaApps/Shizuku/releases' in l else l for l in lines)+'\n')
h=p('SHA256SUMS')
h.write_text('\n'.join(h.read_text().splitlines()[1:])+'\n')
f=p('avd.sh')
f.write_text(f.read_text().replace('focused.py','loss.py'))
