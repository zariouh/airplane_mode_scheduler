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
        'val earliest = elapsed + if (LabTransport.write != null) '
        '12_000L else minutes * RESUME_MINUTE')
replace('AutomaticResume', '1 -> 15 * RESUME_MINUTE',
        '1 -> if (LabTransport.write != null) 8_000L else 15 * RESUME_MINUTE')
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
# Fault injection in this disposable debug checkout only. Drop both wake hints
# between an early lock and the eligible lock. Do not alter actual phone reads,
# the eligibility rule, the edge reducer or the pre-write guard.
replace('SmartResumeObserver', 'val interactive = power.isInteractive', '''if (java.io.File(noBackupFilesDir, "omit-wake").exists() && (intent.action == Intent.ACTION_SCREEN_ON || intent.action == Intent.ACTION_USER_PRESENT)) {
                        history.record("Fixture omitted $action")
                        return
                    }
                    val interactive = power.isInteractive''')
shutil.copy(Path(__file__).with_name('RealSession.kt'), Path('android/app/src/androidTest/kotlin/com/airplane/scheduler/RealSession.kt'))
