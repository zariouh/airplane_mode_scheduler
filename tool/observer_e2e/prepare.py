"""Install the emulated setting transport in the disposable debug-only CI job."""
from pathlib import Path
import shutil

root = Path('android/app/src/main/kotlin/com/airplane/scheduler')
def replace(file, before, after):
    path = root / (file + '.kt')
    source = path.read_text()
    assert source.count(before) == 1, before
    path.write_text(source.replace(before, after))

# The disposable fixture runs one short scheduler journey. A different
# integration check covers the unchanged minimum alarm and cold handoff.
replace('AutomaticResume', 'val earliest = elapsed + minutes * RESUME_MINUTE',
        'val earliest = elapsed + if (LabTransport.write != null && followUp == SmartFollowUp.ON_DEMAND) '
        '12_000L else minutes * RESUME_MINUTE')
# Instrumentation supplies only a Boolean toggle in this build. Keep the executor,
# bounded command wake lock, before-write fence and real setting readbacks.
replace('AirplaneModeManager', 'internal class AirplaneModeManager',
        'internal object LabTransport { @Volatile var write: ((Boolean) -> Unit)? = null }\n\ninternal class AirplaneModeManager')
replace('AirplaneModeManager', 'val shellStart = SystemClock.elapsedRealtime()', '''LabTransport.write?.let { write ->
            check(android.os.Build.HARDWARE in setOf("ranchu", "goldfish") && !run.expired)
            beforeWrite?.invoke()?.let { return it }
            trace("Research transport fixed connectivity command target=$enable")
            run.dispatchStarted = true
            write(enable)
            val first = observe()
            Thread.sleep(150)
            val second = observe()
            return if (first == enable && second == enable) verifyToggle(enable, true, true, second)
                else Operation(Outcome.PARTIAL, "Lab readback did not settle", second)
        }
        val shellStart = SystemClock.elapsedRealtime()''')
shutil.copy(Path(__file__).with_name('RealSession.kt'), Path('android/app/src/androidTest/kotlin/com/airplane/scheduler/RealSession.kt'))
