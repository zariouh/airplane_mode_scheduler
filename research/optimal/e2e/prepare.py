"""Apply the research variant only in a temporary CI checkout before compiling debug."""
from pathlib import Path
import shutil

root = Path('android/app/src/main/kotlin/com/airplane/scheduler')
def replace(file, before, after):
    path = root / (file + '.kt')
    source = path.read_text()
    assert source.count(before) == 1, before
    path.write_text(source.replace(before, after))

# Separate receiver subscription from permission to spend an opportunity.
replace('SchedulerRuntime', 'val resumeOpportunity = liveRequest != null',
        'val resumeOpportunity = monitor.liveRequest(subscribe = true) != null')
replace('SessionMonitor', 'fun liveRequest(ticket: LiveResumeTicket? = null)', 
        'fun liveRequest(ticket: LiveResumeTicket? = null, subscribe: Boolean = false)')
replace('SessionMonitor', 'if (ticket == null) request.canUseOpportunity(elapsed)',
        'if (subscribe) request.managed && request.policy == ResumePolicy.SMART && request.liveOpportunities < MAX_LIVE_OPPORTUNITIES else if (ticket == null) request.canUseOpportunity(elapsed)')
replace('AutomaticResume', 'fun canCheckLive(elapsed: Long) = waiting &&',
        'fun canCheckLive(elapsed: Long) = managed && policy == ResumePolicy.SMART &&')
replace('SessionMonitor', 'it.interruption == null && it.eligible && monitoring()', 
        '(it.interruption == null || serviceRequested && liveRequest(subscribe = true) != null) && it.eligible && monitoring()')
replace('SchedulerRuntime', 'val request = monitor.liveRequest() ?: return',
        'val request = monitor.liveRequest() ?: return\n        if (elapsed < request.earliest) return')
replace('SessionMonitor', '(!it.managed || it.deferredGeneration != null || it.canUseOpportunity(elapsed)',
        '(!it.managed || it.alarmAt != null || it.deferredGeneration != null || it.canUseOpportunity(elapsed)')
# Instrumentation supplies only a Boolean toggle in this build. Keep the executor,
# bounded command wake lock, before-write fence and real setting readbacks.
replace('AirplaneModeManager', 'internal class AirplaneModeManager', 
        'internal object LabTransport { @Volatile var write: ((Boolean) -> Unit)? = null }\n\ninternal class AirplaneModeManager')
replace('AirplaneModeManager', 'val shellStart = SystemClock.elapsedRealtime()', '''LabTransport.write?.let { write ->
            check(android.os.Build.HARDWARE in setOf("ranchu", "goldfish") && !run.expired)
            beforeWrite?.invoke()?.let { return it }
            trace("Research transport fixed connectivity command target=$enable")
            write(enable)
            val first = observe()
            Thread.sleep(150)
            val second = observe()
            return if (first == enable && second == enable) verifyToggle(enable, true, true, second)
                else Operation(Outcome.PARTIAL, "Lab readback did not settle", second)
        }
        val shellStart = SystemClock.elapsedRealtime()''')
shutil.copy(Path(__file__).with_name('RealSession.kt'), Path('android/app/src/androidTest/kotlin/com/airplane/scheduler/RealSession.kt'))
