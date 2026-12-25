package com.airplane.scheduler

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.UserManager
import android.util.Log
import androidx.annotation.VisibleForTesting
import java.time.Clock
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import org.json.JSONArray
import org.json.JSONObject

internal class SchedulerRuntime private constructor(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val boot by lazy { android.provider.Settings.Global.getInt(context.contentResolver, android.provider.Settings.Global.BOOT_COUNT, -1) }
    private val db by lazy { DatabaseHelper(context) }
    private val alarms = AlarmScheduler(context)
    private val mode = AirplaneModeManager(context)
    private val userManager = requireNotNull(context.getSystemService(UserManager::class.java))
    private val diagnostics = SchedulerDiagnostics(prefs, context)
    private var initializedAlarms = false
    private var authorization: Pair<Boolean, Boolean>? = null
    private val localRecovery = mutableMapOf<String, Pair<Instant, Runnable>>()
    private var settlement: Pair<String, Runnable>? = null
    private var snapshotRevision = 0L
    private var lastSnapshot: Map<String, Any?>? = null
    private var deferredWhileCheckingRoot = false

    // Installed and invoked on Android's main thread.
    var listener: ((Map<String, Any?>) -> Unit)? = null

    private val automaticFence = AtomicLong()
    // Instruments delayed keyguard reporting without replacing the independent pre-write read.
    @VisibleForTesting @Volatile
    internal var readPhoneRest = { PhoneRest.read(context) }
    private val notices by lazy { ScheduleNotifications(context, prefs, log = diagnostics::add) }
    private val wifi by lazy { SessionWifi(context, prefs, mode, alarms, notices, diagnostics::add) }
    private val monitor by lazy { SessionMonitor(context, prefs, log = diagnostics::add) }
    private var foreground = false
    private var opening = false
    private var listening = false
    private var listeningForResume = false
    private val observerScreenEdge by lazy { ObserverSignal(context, "edge") }
    private var observerCommand: Pair<ScreenOffOpportunity, Long>? = null
    private val screenCycle = AtomicLong()
    private var lastScreenOffCycle: Long? = null
    private data class PendingResumeSettling(val opportunity: ScreenOffOpportunity, val callback: Runnable)
    private var pendingResumeSettling: PendingResumeSettling? = null
    private val screenState = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == Intent.ACTION_SCREEN_ON) {
                // Fence already-queued checks as soon as Android delivers screen-on.
                onBroadcast(intent, goAsync(), screenCycle.incrementAndGet())
            } else if (intent.action == Intent.ACTION_SCREEN_OFF) {
                onBroadcast(intent, goAsync(), screenCycle.get())
            }
        }
    }
    private val observationQueued = AtomicBoolean()
    private val radioObserver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_AIRPLANE_MODE_CHANGED || !observationQueued.compareAndSet(false, true)) return
            // A burst of broadcasts needs one current setting read. The worker checks
            // eligibility again, including when the activity leaves the foreground.
            main.postDelayed({
                enqueue("airplane event", safetyRecovery = false) {
                    observationQueued.set(false)
                    reconcile("airplane event", monitorTick = true)
                }
            }, 120)
        }
    }

    private var nightListening = false
    @Synchronized fun listenForNight() {
        if (!nightListening && mode.method == Switching.NIGHT) {
            nightListening = true
            Night.listen(context)
        }
    }
    fun authorityChanged() = enqueue("switching access", safetyRecovery = false) {
        if (mode.method == Switching.ROOT || mode.busy()) return@enqueue emptyMap()
        val state = loadSession()
        val ready = mode.available()
        diagnostics.add("Switching method=${mode.method.wire} available=$ready")
        if (ready && (state.owned || state.scheduledOffAt != null)) reconcile("switching access")
        else reconcile("switching access", observationOnly = true)
    }

    fun visible(value: Boolean) = enqueue("activity visibility", safetyRecovery = false) {
        if (value && !foreground) opening = true
        notices.visible(value)
        foreground = value
        configureObserver()
        emptyMap()
    }

    private fun configureObserver(startSeparate: Boolean = false) {
        pendingResumeSettling?.let { pending ->
            val opportunity = pending.opportunity
            if (monitor.liveRequest(opportunity.ticket, opportunity.separate) == null ||
                opportunity.separate && !sameScreenCycle(opportunity)) cancelResumeSettling("request no longer eligible")
        }
        if (pendingResumeSettling == null) monitor.finishLiveOpportunity()
        val hold = observerCommand?.takeIf { it.second == automaticFence.get() && mode.busy() }
        observerCommand = hold
        val separate = monitor.configureOnDemand(startSeparate, pendingResumeSettling?.opportunity?.separate == true, hold != null)
        val liveRequest = if (separate) null else monitor.liveRequest()
        val resumeOpportunity = liveRequest != null || pendingResumeSettling?.opportunity?.separate == false
        if (resumeOpportunity != listeningForResume) {
            if (resumeOpportunity) {
                val filter = IntentFilter(Intent.ACTION_SCREEN_OFF).apply { addAction(Intent.ACTION_SCREEN_ON) }
                // After process death we may have missed the previous screen-on. If the
                // display is already off and a check was spent, wait for a new cycle.
                lastScreenOffCycle = screenCycle.get().takeIf {
                    liveRequest?.liveOpportunities?.let { it > 0 } == true && PhoneRest.read(context).interactive != true
                }
                if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(screenState, filter, Context.RECEIVER_NOT_EXPORTED)
                else {
                    @Suppress("DEPRECATION")
                    context.registerReceiver(screenState, filter)
                }
                // Close the gap between the initial check and registering this listener.
                if (liveRequest?.immediate == true && liveRequest.liveOpportunities == 0 &&
                    PhoneRest.read(context).interactive == false) {
                    val cycle = screenCycle.get()
                    val elapsed = SystemClock.elapsedRealtime()
                    val at = Instant.now()
                    enqueue("lock at registration", safetyRecovery = false) {
                        if (listeningForResume && monitor.liveRequest()?.pause == liveRequest.pause) {
                            screenOffOpportunity(cycle, elapsed, at)
                        }
                        emptyMap()
                    }
                }
            } else context.unregisterReceiver(screenState)
            listeningForResume = resumeOpportunity
            diagnostics.add("Smart Resume screen-state listener registered=$resumeOpportunity " +
                "liveUsed=${monitor.window?.resumeRequest?.liveOpportunities} settling=${pendingResumeSettling != null}")
        }
        val needed = foreground
        if (needed == listening) return
        if (needed) {
            val filter = IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED)
            if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(radioObserver, filter, Context.RECEIVER_EXPORTED)
            else {
                @Suppress("DEPRECATION")
                context.registerReceiver(radioObserver, filter)
            }
        } else context.unregisterReceiver(radioObserver)
        listening = needed
        diagnostics.add("Observer registered=$needed foreground=$foreground")
    }

    private fun sameScreenCycle(opportunity: ScreenOffOpportunity) =
        if (opportunity.separate) observerScreenEdge.matches(opportunity.ticket, opportunity.delivered)
        else opportunity.cycle == screenCycle.get()

    private fun currentOpportunity(opportunity: ScreenOffOpportunity, now: Long) =
        if (opportunity.separate) now - opportunity.delivered in 0..LIVE_CHECK_VALID_MS && sameScreenCycle(opportunity)
        else opportunity.isCurrent(screenCycle.get(), now)

    private fun observerSignal(intent: Intent, at: Instant) {
        val lease = ObserverLease.read(context, intent) ?: return
        if (intent.action != SmartResumeObserver.LOCK) {
            monitor.observerStatus(lease, intent.action == SmartResumeObserver.READY, intent)
            configureObserver()
            if (foreground) lastSnapshot?.let { publishSnapshot(it) }
            return
        }
        val elapsed = intent.data?.lastPathSegment?.toLongOrNull() ?: return
        val opportunity = ScreenOffOpportunity(lease.ticket, elapsed, elapsed, separate = true)
        val request = monitor.separateRequest(lease, elapsed)
        if (request == null || !currentOpportunity(opportunity, SystemClock.elapsedRealtime())) {
            diagnostics.add("Smart Resume observer rejected stale or ineligible lock elapsed=$elapsed " +
                "ageMs=${SystemClock.elapsedRealtime() - elapsed} sameEdge=${sameScreenCycle(opportunity)}")
            configureObserver()
            return
        }
        cancelResumeSettling("new observer lock")
        diagnostics.add("Smart Resume observer lock accepted elapsed=$elapsed schedulerPid=${android.os.Process.myPid()}")
        reconcile("Smart Resume observer lock", requestedAuto = request, autoTrigger = ResumeTrigger.OPPORTUNITY,
            autoDeliveryElapsed = elapsed, autoDeliveryAt = at, live = opportunity)
    }

    private fun screenOffOpportunity(cycle: Long, elapsed: Long, deliveredAt: Instant) {
        val request = monitor.liveRequest() ?: return
        if (cycle == lastScreenOffCycle) {
            diagnostics.add("Smart Resume duplicate screen-off ignored cycle=$cycle")
            return
        }
        val opportunity = ScreenOffOpportunity(request.liveTicket(requireNotNull(monitor.window).id), cycle, elapsed)
        if (!opportunity.isCurrent(screenCycle.get(), SystemClock.elapsedRealtime())) return
        cancelResumeSettling("new screen-off cycle")
        lastScreenOffCycle = cycle
        diagnostics.add("Smart Resume screen-off opportunity=${request.liveOpportunities + 1}/$MAX_LIVE_OPPORTUNITIES " +
            "cycle=$cycle deliveredAt=$deliveredAt elapsed=$elapsed")
        reconcile("Smart Resume screen off", requestedAuto = request, autoTrigger = ResumeTrigger.OPPORTUNITY,
            autoDeliveryElapsed = elapsed, autoDeliveryAt = deliveredAt, live = opportunity)
    }

    private fun scheduleResumeSettling(opportunity: ScreenOffOpportunity) {
        val scheduled = SystemClock.elapsedRealtime()
        val callback = Runnable {
            val delivered = SystemClock.elapsedRealtime()
            val at = Instant.now()
            enqueue("Smart Resume settling", safetyRecovery = false) {
                if (pendingResumeSettling?.opportunity != opportunity) return@enqueue emptyMap()
                pendingResumeSettling = null
                val request = monitor.liveRequest(opportunity.ticket, opportunity.separate)
                val current = currentOpportunity(opportunity, SystemClock.elapsedRealtime())
                if (request == null || !current) {
                    diagnostics.add("Smart Resume settling expired or obsolete deliveredAt=$at elapsedDelayMs=${delivered - scheduled}")
                    monitor.finishLiveOpportunity(opportunity.ticket)
                    configureObserver()
                    return@enqueue emptyMap()
                }
                diagnostics.add("Smart Resume settling delivered at=$at elapsedDelayMs=${delivered - scheduled}")
                reconcile("Smart Resume keyguard settling", requestedAuto = request, autoTrigger = ResumeTrigger.SETTLING,
                    autoDeliveryElapsed = delivered, autoDeliveryAt = at, live = opportunity)
            }
        }
        pendingResumeSettling = PendingResumeSettling(opportunity, callback)
        main.postDelayed(callback, KEYGUARD_SETTLE_MS)
        diagnostics.add("Smart Resume settling scheduled delayMs=$KEYGUARD_SETTLE_MS cycle=${opportunity.cycle} " +
            "validUntilElapsed=${opportunity.delivered + LIVE_CHECK_VALID_MS}")
    }

    private fun cancelResumeSettling(reason: String) {
        val pending = pendingResumeSettling ?: return
        pendingResumeSettling = null
        main.removeCallbacks(pending.callback)
        monitor.finishLiveOpportunity(pending.opportunity.ticket)
        diagnostics.add("Smart Resume settling cancelled reason=$reason cycle=${pending.opportunity.cycle}")
    }

    fun contentChanged(delivery: ContentDelivery, finished: () -> Unit) =
        enqueue("Android content observation", result = { finished() }, safetyRecovery = false) {
            if (delivery.stopped) return@enqueue emptyMap()
            diagnostics.add("Content job delivered at=${delivery.at} elapsed=${delivery.elapsed} " +
                "session=${delivery.ticket.session} generation=${delivery.ticket.generation} " +
                "interactive=${delivery.interactive} keyguard=${delivery.keyguard} doze=${delivery.doze}")
            reconcile("Android content observation", content = delivery)
        }

    fun deferredResume(delivery: DeferredResumeDelivery, finished: () -> Unit) =
        enqueue("Smart Resume idle job", result = { finished() }, safetyRecovery = false) {
            if (delivery.stopped || !userManager.isUserUnlocked) return@enqueue emptyMap()
            val request = monitor.beginDeferred(delivery.ticket)
            if (request == null) {
                diagnostics.add("Smart Resume deferred job ignored reason=stale request generation=${delivery.ticket.generation}")
                return@enqueue emptyMap()
            }
            try {
                diagnostics.add("Smart Resume deferred job delivered at=${delivery.at} elapsed=${delivery.elapsed} " +
                    "generation=${delivery.ticket.generation}")
                reconcile("Smart Resume idle job", requestedAuto = request, autoTrigger = ResumeTrigger.IDLE_JOB,
                    autoDeliveryElapsed = delivery.elapsed, autoDeliveryAt = delivery.at, deferred = delivery)
            } finally {
                monitor.endDeferred()
            }
        }

    fun deferredStopped(ticket: DeferredResumeTicket, reason: Int?, retry: Boolean) =
        diagnostics.add("Smart Resume deferred job stopped generation=${ticket.generation} androidReason=$reason retry=$retry")

    fun call(method: String, args: Map<*, *>, result: (Map<String, Any?>) -> Unit) {
        if (method == "requestRoot" || method == "diagnostic") {
            control(method, result)
            return
        }
        enqueue(method, result, safetyRecovery = method !in setOf("detectionNotice", "smartResumeFollowUp", "temporaryPreview", "diagnosticReport")) {
            when (method) {
                "snapshot" -> reconcile("foreground")
                "selectSwitching" -> {
                    val next = Switching.entries.single { it.wire == args["method"] }
                    val session = loadSession()
                    require(!mode.busy() && !session.owned && !session.pendingOn && session.command == null &&
                        temporaryPlan(db.schedules(), Instant.now()).plan().active.isEmpty()) {
                        "Finish the current session before changing switching methods."
                    }
                    require(mode.method != Switching.ASSISTANT || !AirAssistant.selected(context)) {
                        "Choose another assistant in Android settings first."
                    }
                    next.select(context, prefs)
                    diagnostics.add("Selected switching method=${next.wire}")
                    reconcile("switching method")
                }
                "saveSchedule" -> if (db.sameSchedule(args)) {
                    // No schedule mutation alarm, revision or attempt fence for a Wi-Fi-only edit.
                    val id = db.save(args, Instant.now())
                    reconcile("Wi-Fi choices", observationOnly = true) + ("savedId" to id)
                } else edit {
                    rememberLegacyPresetBeforeEdit(args["id"] as? String)
                    val id = db.save(args, Instant.now())
                    reconcile("schedule edit") + ("savedId" to id)
                }
                "setEnabled" -> edit {
                    db.setEnabled(args["id"] as String, args["enabled"] as Boolean)
                    reconcile("schedule edit")
                }
                "deleteSchedule" -> edit {
                    db.delete(args["id"] as String)
                    reconcile("schedule edit")
                }
                "quickSleep", "enablePreset" -> edit {
                    val preset = if (method == "quickSleep") SchedulePreset.QUICK_SLEEP
                        else SchedulePreset.fromId(args["presetId"])
                    val id = db.enablePreset(preset, prefs.getString(LEGACY_QUICK_SLEEP_ID, null), Instant.now())
                    reconcile("schedule edit") + ("savedId" to id)
                }
                "temporaryPreview" -> previewTemporary(args)
                "temporaryApply" -> applyTemporary(args)
                "manual" -> manual(args["enabled"] as Boolean)
                "recoverConnectivity" -> manual(false, recover = true)
                "keepAirplaneOn" -> manual(true, takeOver = true)
                "resumeAutomation" -> reconcile("user resumed automation", resume = true)
                "stayPaused" -> stayPaused(args["session"] as? String, args["pause"] as? String)
                "interruptionPreferences" -> {
                    val policy = requireNotNull(ResumePolicy.entries.find { it.wire == args["policy"] })
                    val minutes = if ("minutes" in args) requireNotNull((args["minutes"] as? Int)?.takeIf { policy.accepts(it) }) else monitor.delay(policy)
                    if (policy != monitor.policy() || minutes != monitor.delay()) automaticFence.incrementAndGet()
                    monitor.changePolicy(policy, minutes)
                    reconcile("interruption preferences", observationOnly = true)
                }
                "detectionNotice" -> {
                    val show = prefs.getBoolean("detectionChangeNotice", false)
                    if (show) prefs.edit().remove("detectionChangeNotice").apply()
                    mapOf("show" to show)
                }
                "smartResumeFollowUp" -> {
                    val next = SmartFollowUp.entries.firstOrNull { it.wire == args["mode"] }
                    if (next == null) {
                        diagnostics.add("Smart Resume follow-up selection ignored: unknown selection")
                        return@enqueue reconcile("follow-up preference", observationOnly = true)
                    }
                    if (monitor.policy() == ResumePolicy.SMART && next != monitor.followUp()) automaticFence.incrementAndGet()
                    monitor.changeFollowUp(next)
                    reconcile("follow-up preference", observationOnly = true)
                }
                "diagnosticReport" -> {
                    val state = loadSession()
                    val deadline = alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at ?: state.scheduledOffAt
                    val timing = temporaryPlan(db.schedules(), Instant.now())
                    val next = timing.plan()
                    mapOf("report" to (diagnostics.report(state, mode.observe()) +
                        "\nProtected OFF deadline=$deadline" +
                        "\nQuick session=${timing.temporary.quick?.id} quickEnd=${timing.temporary.quick?.end} " +
                        "effectiveOff=${next.nextOff} nextOn=${next.nextOn} nextEnd=${next.nextSessionEnd} " +
                        "oneTimeChanges=${timing.temporary.exceptions.map { "${it.schedule.hashCode()}/${it.date}/${it.delay ?: "skip"}" }}\n" +
                        "\nProcess setting reads=${mode.reads.get()} switching method=${mode.method.wire} status=${mode.method.status(context)} ${mode.method.wire} switching jobs=${mode.jobs.get()} " +
                        "observation wake locks=0 last monitor read=${time("sessionReadAt")} " +
                        "setting=${prefs.getString("sessionReadValue", "unknown")}\n" +
                        monitor.report() + diagnostics.processHistory()))
                }
                "configureNotifications" -> {
                    val edit = prefs.edit().putBoolean("sessionControls", args["session"] == true)
                        .putBoolean("notifications", args["results"] == true)
                    (args["problems"] as? Boolean)?.let { edit.putBoolean("problemNotifications", it) }
                    check(edit.commit())
                    reconcile("notification preferences", observationOnly = true)
                }
                "notifications", "sessionControls", "problemNotifications" -> {
                    val edit = prefs.edit()
                    if (!prefs.contains("sessionControls")) edit.putBoolean("sessionControls", monitor.controls())
                    check(edit.putBoolean(method, args["enabled"] == true).commit())
                    reconcile("notification preferences", observationOnly = true)
                }
                else -> error("Unknown scheduler operation")
            }
        }
    }

    private fun control(method: String, result: (Map<String, Any?>) -> Unit) {
        enqueue(method, { response -> if ("error" in response) result(response) }) {
            val authorize = method == "requestRoot"
            require(!authorize || mode.method == Switching.ROOT) { "Choose root access first." }
            val started = mode.control(if (authorize) RootControl.AUTHORIZE else RootControl.PROBE) { operation ->
                enqueue("$method completion", result) {
                    mode.finishControl()
                    if (authorize && operation.outcome == Outcome.SUCCESS) {
                        val state = loadSession()
                        saveSession(state.copy(retryCount = 0, retryAt = null))
                    }
                    diagnostics.add("Root control action=$method outcome=${operation.outcome} ${operation.evidence.orEmpty()}")
                    val refresh = deferredWhileCheckingRoot || authorize
                    deferredWhileCheckingRoot = false
                    val snapshot = if (refresh) reconcile("root control completion") else emptyMap()
                    snapshot + ("operation" to operation.wire())
                }
            }
            if (!started) main.post { result(mapOf("error" to "An airplane-mode command is still pending")) }
            emptyMap()
        }
    }

    private fun rememberLegacyPresetBeforeEdit(id: String?) {
        val preset = SchedulePreset.QUICK_SLEEP
        if (id.isNullOrBlank() || id == preset.id || !id.all(Char::isDigit)) return
        val remembered = prefs.getString(LEGACY_QUICK_SLEEP_ID, null)
        if (remembered != id && preset.find(db.schedules(), remembered)?.get("id") == id) {
            check(prefs.edit().putString(LEGACY_QUICK_SLEEP_ID, id).commit())
        }
    }

    private fun edit(action: () -> Map<String, Any?>): Map<String, Any?> {
        // An accepted root job may still be acquiring its shell. Invalidate its
        // pre-write permission before changing any live schedule rows.
        automaticFence.incrementAndGet()
        // A pending repair survives a killed process between the SQLite write and
        // registration. Set it before touching rows so there is no mutation gap.
        check(setRecovery(AlarmScheduler.MUTATION, Instant.now().plusSeconds(30), allowInexact = true)) {
            "Could not schedule protection for a schedule edit"
        }
        val response = action()
        setRecovery(AlarmScheduler.MUTATION, null)
        return response
    }

    private fun temporaryPlan(rows: List<Map<String, Any?>>, now: Instant, clean: Boolean = false): TemporaryPlan {
        val clock = Clock.systemDefaultZone()
        val planner = SchedulePlanner(clock)
        val recurring = rules(rows)
        val elapsed = SystemClock.elapsedRealtime()
        val stored = TemporarySchedules.read(prefs)
        val valid = stored.valid(recurring, planner, now, boot, elapsed)
        val shift = if (stored.quick != null && valid.quick != null) {
            valid.quick.startWall.toEpochMilli() - stored.quick.startWall.toEpochMilli()
        } else 0L
        if (clean && valid != stored) {
            check(prefs.edit().also(valid::write).commit())
            if (shift != 0L) monitor.projectQuickClock(requireNotNull(valid.quick).id, shift)
            diagnostics.add("Temporary schedules cleaned expiredQuick=${stored.quick != null && valid.quick == null} " +
                "oneTimeChanges=${valid.exceptions.size}")
        }
        return TemporaryPlan(recurring, valid, planner, clock.zone, now, elapsed, boot, shift,
            quickExpired = stored.quick != null && valid.quick == null)
    }

    private fun temporaryChange(args: Map<*, *>, timing: TemporaryPlan = temporaryPlan(db.schedules(), Instant.now())): TemporaryChange {
        val state = loadSession()
        return timing.change(args, state, mode.observe(), mode.authorizedBefore() && alarms.hasExactAccess(),
            mode.busy() || state.pendingOn || state.command?.waiting == true || state.command?.phase == CommandPhase.SETTLING)
    }

    private fun previewTemporary(args: Map<*, *>): Map<String, Any?> = try {
        temporaryChange(args).preview
    } catch (error: TemporaryDurationUnavailable) {
        error.preview
    }

    private fun applyTemporary(args: Map<*, *>): Map<String, Any?> {
        val timing = temporaryPlan(db.schedules(), Instant.now())
        if (timing.quickExpired || timing.quickClockShift != 0L) {
            val snapshot = reconcile("temporary timing review")
            return snapshot + ("temporaryPreview" to previewTemporary(args))
        }
        val change = try {
            temporaryChange(args, timing)
        } catch (error: TemporaryDurationUnavailable) {
            return mapOf("temporaryPreview" to error.preview)
        }
        if (change.preview["token"] != args["token"]) {
            return reconcile("temporary review", observationOnly = true) + ("temporaryPreview" to change.preview)
        }
        // Use the existing mutation alarm and keep the old OFF until both the
        // replacement is registered and its temporary data is committed with it.
        return edit {
            val saved = if (change.protect) {
                alarms.setRecovery(AlarmScheduler.RESTORE, requireNotNull(change.plan.nextOff),
                    writeTogether = change.data::write)
            } else prefs.edit().also(change.data::write).commit()
            require(saved) { "Couldn’t protect the new ending time. Your original schedule is still in place." }
            if (timing.temporary.quick != null && change.data.quick == null) {
                monitor.continueAcrossQuickEnd(timing.plan(), change.plan, timing.now)
            }
            diagnostics.add("Temporary schedule change action=${change.action} quickEnd=${change.data.quick?.end} " +
                "effectiveOff=${change.plan.nextOff} protectedOff=${alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at}")
            reconcile("temporary window", resume = change.resume, adoptObservedOn = change.adopt)
        }
    }


    fun onBroadcast(intent: Intent, pending: BroadcastReceiver.PendingResult, liveCycle: Long? = null) {
        val deliveredAt = Instant.now()
        val entry = SystemClock.elapsedRealtime()
        val receiverId = UUID.randomUUID().toString().take(8)
        diagnostics.add("Receiver entry id=$receiverId action=${intent.action} delivered=$deliveredAt")
        val finished = AtomicBoolean()
        val finish = { deadline: Boolean ->
            if (finished.compareAndSet(false, true)) {
                pending.finish()
                diagnostics.add("Receiver finish id=$receiverId elapsedMs=${SystemClock.elapsedRealtime() - entry} deadline=$deadline")
            }
        }
        val deadline = Runnable { finish(true) }
        main.postDelayed(deadline, 8500)
        worker.execute {
            try {
                if (userManager.isUserUnlocked) {
                    val source = intent.action
                    if (source == "com.airplane.scheduler.OBSERVE") return@execute
                    if (source in setOf(SessionMonitor.REPAIR, SessionMonitor.RESUME, SessionMonitor.DISMISS,
                            SessionMonitor.AUTO_RESUME, SessionMonitor.STAY_PAUSED)) {
                        val path = intent.data?.pathSegments.orEmpty()
                        if (intent.data?.scheme != "scheduler-session" || intent.data?.authority != context.packageName) return@execute
                        if (source == SessionMonitor.RESUME || source == SessionMonitor.STAY_PAUSED) {
                            if (path.size != 3 || path[2].toLongOrNull() != monitor.window?.end) {
                                diagnostics.add("Notification action rejected: stale deadline")
                                return@execute
                            }
                        } else if (path.size != 2) return@execute
                        when (source) {
                            SessionMonitor.REPAIR -> reconcile(SessionMonitor.RECOVERY_SOURCE, repairTicket = path)
                            SessionMonitor.AUTO_RESUME -> {
                                if (monitor.validResumeAlarm(path[0], path[1])) {
                                    monitor.evaluation(opportunistic = false)?.let { reconcile("automatic resume alarm",
                                        requestedAuto = it, autoDeliveryElapsed = entry, autoDeliveryAt = deliveredAt) }
                                } else diagnostics.add("Ignored stale or early automatic-resume wakeup elapsed=$entry")
                            }
                            SessionMonitor.STAY_PAUSED -> if (monitor.enabled()) stayPaused(path[0], path[1], fromNotice = true)
                            SessionMonitor.DISMISS -> {
                                val (id, token) = path
                                if (id == "problem" || token.startsWith("active:") && monitor.window?.id == id || monitor.dismiss(id, token)) {
                                    notices.dismiss(id, token)
                                } else diagnostics.add("Notification dismissal ignored: stale")
                            }
                            SessionMonitor.RESUME -> {
                                val keyguard = context.getSystemService(android.app.KeyguardManager::class.java)!!
                                if (!keyguard.isDeviceLocked && monitor.enabled() && monitor.window?.id == path[0] &&
                                    monitor.window?.interruption == path[1]) {
                                    reconcile("notification resume", resume = true, guard = path.take(2))
                                } else diagnostics.add("Resume rejected: stale, disabled or device locked")
                            }
                        }
                    } else if (source == SmartResumeObserver.LOCK || source == SmartResumeObserver.READY ||
                        source == SmartResumeObserver.STOPPED) {
                        observerSignal(intent, deliveredAt)
                    } else if (source == Intent.ACTION_SCREEN_OFF) {
                        if (liveCycle != null) screenOffOpportunity(liveCycle, entry, deliveredAt)
                    } else if (source == Intent.ACTION_SCREEN_ON) {
                        if (pendingResumeSettling?.opportunity?.let { !it.separate && it.cycle != liveCycle } == true) {
                            cancelResumeSettling("screen on")
                        }
                        configureObserver()
                    } else if (source == AlarmScheduler.ACTION) dispatchAlarm(intent, deliveredAt)
                    else {
                        initializedAlarms = false
                        alarms.invalidateRecovery()
                        localRecovery.values.forEach { main.removeCallbacks(it.second) }
                        localRecovery.clear()
                        diagnostics.add("Android lifecycle alarm repair source=$source delivered=$deliveredAt")
                        reconcile(source ?: "recovery")
                    }
                }
            } catch (error: Exception) {
                if (intent.action == SmartResumeObserver.LOCK) {
                    diagnostics.add("Smart Resume observer ticket failed receiver=$receiverId type=${error.javaClass.simpleName}")
                }
                Log.e(TAG, "Scheduler broadcast failed", error)
                if (intent.component?.className != SessionActionReceiver::class.java.name &&
                    liveCycle == null) recoverFromStorageError()
            } finally {
                main.removeCallbacks(deadline)
                finish(false)
            }
        }
    }

    private fun dispatchAlarm(intent: Intent, deliveredAt: Instant) {
        val uri = intent.data ?: return
        if (uri.scheme != "scheduler" || uri.authority != context.packageName) return
        val path = uri.pathSegments
        if (path.size in setOf(2, 4) && path[0] == "recovery" &&
            path[1] in setOf(AlarmScheduler.RESTORE, AlarmScheduler.RETRY, AlarmScheduler.MUTATION)
        ) {
            val type = path[1]
            val current = alarms.expectedRecovery(type)
            val occurrence = if (path.size == 4) {
                val at = path[3].toLongOrNull()?.let(Instant::ofEpochMilli) ?: return
                RecoveryOccurrence(type, path[2], at)
            } else null
            val accepted = occurrence?.let { alarms.deliveredRecovery(it, deliveredAt) } ?: (current == null)
            diagnostics.add("Recovery delivery type=$type occurrence=${occurrence?.id?.take(8)} " +
                "expected=${occurrence?.at} delivered=$deliveredAt current=${current?.id?.take(8)} accepted=$accepted")
            if (!accepted) return
            reconcile(when (path[1]) {
                AlarmScheduler.RESTORE -> "restoration alarm"
                AlarmScheduler.RETRY -> "restoration retry"
                else -> "schedule edit recovery"
            })
            return
        }
        if (path.size !in setOf(3, 5) || path[0] != "schedule") return
        val generation = path.getOrNull(3) ?: intent.getStringExtra(AlarmScheduler.GENERATION)
        val occurrenceAt = path.getOrNull(4)?.toLongOrNull()?.let(Instant::ofEpochMilli)
        val event = loadArmed().firstOrNull { it.id == path[1] && it.edge.name == path[2] }
        if (event == null) {
            diagnostics.add("Schedule alarm rejected: no registration, schedule=${path[1].hashCode()} edge=${path[2]} " +
                "expected=$occurrenceAt generation=${generation?.take(8)} delivered=$deliveredAt")
            return
        }
        val raw = TemporarySchedules.read(prefs)
        val timing = temporaryPlan(db.schedules(), deliveredAt)
        val quick = raw.quick?.takeIf { it.id == event.id }
        val rule = timing.recurring.firstOrNull { it.id == event.id }
        val matched = if (quick != null) {
            event.edge == Edge.OFF && generation != null && generation == event.generation &&
                event.revision == quick.rule(timing.zone).revision && boot == quick.boot && timing.elapsed >= quick.endElapsed
        } else {
            validDelivery(generation, event.generation, event, rule, deliveredAt) &&
                timing.plan(raw.copy(quick = null), event.at.minusMillis(1)).nextEdges.any(event::matches)
        }
        val accepted = (path.size == 3 || occurrenceAt == event.at) && matched
        diagnostics.add("Schedule delivery schedule=${event.id.hashCode()} edge=${event.edge} expected=$occurrenceAt " +
            "delivered=$deliveredAt generation=${generation?.take(8)} current=${event.generation?.take(8)} " +
            "currentExpected=${event.at} accepted=$accepted")
        if (!accepted) return
        reconcile("alarm", event)
    }

    private fun stayPaused(session: String?, pause: String?, fromNotice: Boolean = false): Map<String, Any?> {
        val now = Instant.now()
        val plan = temporaryPlan(db.schedules(), now).plan()
        val state = loadSession()
        val window = monitor.window
        if (window == null || session != window.id || pause == null || pause != window.interruption ||
            fromNotice && window.dismissed || !window.continues(plan, now) || !state.interrupted() ||
            window.resumeRequest == null) {
            diagnostics.add("Stay paused rejected: stale or inactive request")
            return mapOf("error" to "This pause is no longer active")
        }
        automaticFence.incrementAndGet()
        monitor.suppress("Stay paused")
        return reconcile("stay paused", observationOnly = true)
    }

    // Evaluate only after the pause is durable and observation has been configured.
    // The same serialized entry handles an already locked device, including cold delivery.
    private fun immediateRequest(state: SessionState): ResumeRequest? =
        monitor.evaluation(opportunistic = false)?.takeIf {
            it.initialImmediate && state.command == null && !mode.busy()
        }

    private fun reconcile(
        source: String,
        event: AlarmEvent? = null,
        resume: Boolean = false,
        guard: List<String>? = null,
        observationOnly: Boolean = false,
        monitorTick: Boolean = false,
        repairTicket: List<String>? = null,
        requestedAuto: ResumeRequest? = null,
        content: ContentDelivery? = null,
        autoTrigger: ResumeTrigger = ResumeTrigger.ALARM,
        autoDeliveryElapsed: Long = SystemClock.elapsedRealtime(),
        autoDeliveryAt: Instant = Instant.now(),
        deferred: DeferredResumeDelivery? = null,
        adoptObservedOn: Boolean = false,
        live: ScreenOffOpportunity? = null,
    ): Map<String, Any?> {
        val rows = db.schedules()
        val now = Instant.now()
        val timing = temporaryPlan(rows, now, clean = repairTicket == null)
        val rules = timing.rules
        val plan = timing.plan()
        val prior = loadSession()
        val saved = if (timing.quickClockShift != 0L && prior.manualUntil != null &&
            timing.temporary.quick?.id in plan.active) {
            prior.copy(manualUntil = plan.nextOff ?: prior.manualUntil.plusMillis(timing.quickClockShift)).also(::saveSession)
        } else prior
        val state = if (source == Intent.ACTION_TIME_CHANGED && saved.retryAt != null) {
            saved.copy(retryAt = now).also(::saveSession)
        } else saved
        val scheduleEdited = source in setOf("schedule edit", "schedule edit recovery", "temporary window")
        val window = monitor.window
        val established = window?.continues(plan, now, edit = scheduleEdited) == true
        val confirmedWindow = established && window?.eligible == true
        if (content != null || repairTicket != null) {
            if (repairTicket != null) {
                if (!monitor.claimRecovery(repairTicket[0], repairTicket[1], state, plan, now)) {
                    diagnostics.add("Detection recovery stale or restored")
                    updateNotices(state, plan, now, fresh = false)
                    return emptyMap()
                }
            } else if (content != null && !monitor.acceptsContent(content, state, plan, now)) {
                diagnostics.add("Content observation ignored: stale or ineligible session=${content.ticket.session}")
                monitor.discardContent(content)
                return emptyMap()
            }
            val sampledAt = Instant.now()
            val setting = mode.observe()
            monitor.sampled(sampledAt, setting, source)
            val current = SchedulerEngine(port(source, null, setting, hasSample = true)).reconcile(
                state, plan, sampledAt, alarmsReady = false, confirmedWindow = confirmedWindow, observationOnly = true,
            )
            diagnostics.add("Content observation reconciliation owned=${current.owned} " +
                "protectedOff=${alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at}")
            val reconciled = updateMonitor(current, plan, sampledAt, source, content = content)
            if (repairTicket != null) diagnostics.add("Detection recovery result setting=${reconciled.observed} " +
                "armed=${monitor.window?.contentArmed} interruption=${monitor.window?.interruption} " +
                "protectedOff=${alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at}")
            immediateRequest(reconciled)?.let {
                return reconcile("immediate lock check", requestedAuto = it, autoTrigger = ResumeTrigger.OBSERVATION)
            }
            return emptyMap()
        }
        var readOnly = observationOnly || monitorTick
        var checkedSetting: Boolean? = null
        var opportunisticAuto: ResumeRequest? = null
        if (monitorTick) {
            if (!foreground) return emptyMap()
            checkedSetting = mode.observe()
            monitor.sampled(now, checkedSetting, source)
            opportunisticAuto = monitor.evaluation(opportunistic = true)?.takeIf { it.alarmAt == null && !it.initialImmediate }
        } else if (observationOnly) checkedSetting = mode.observe()

        listenForNight()
        val authorized = mode.authorizedBefore()
        if (mode.checkingRoot()) deferredWhileCheckingRoot = true
        val exact = alarms.hasExactAccess()
        val access = authorized to exact
        if (authorization != access) {
            diagnostics.add("Capabilities method=${mode.method.wire} authorized=$authorized exact=$exact source=$source")
            if (!exact || authorization?.second == false) alarms.invalidateRecovery()
            authorization = access
        }
        val previous = loadArmed()
        val registered = previous.associateBy { it.id to it.edge }
        // A temporary loss of the selected service must not remove existing OFF protection.
        val protect = mode.method != Switching.ROOT && (state.owned || state.scheduledOffAt != null)
        val armed = if (exact && (authorized || protect)) plan.nextEdges.mapNotNull { transition ->
            val old = registered[transition.rule.id to transition.edge]
            if (initializedAlarms && old?.matches(transition) == true) return@mapNotNull old
            val generation = UUID.randomUUID().toString()
            val success = alarms.register(transition, generation)
            diagnostics.add("Schedule registration schedule=${transition.rule.id.hashCode()} edge=${transition.edge} " +
                "expected=${transition.at} generation=${generation.take(8)} accepted=$success")
            if (success) AlarmEvent(transition.rule.id, transition.rule.name, transition.edge,
                transition.rule.revision, transition.at, generation) else null
        } else emptyList()
        initializedAlarms = true
        if (armed != previous) saveArmed(armed)
        val keys = armed.mapTo(mutableSetOf()) { it.id to it.edge }
        val currentAlarms = armed.associateBy { it.id to it.edge }
        previous.filter { currentAlarms[it.id to it.edge] != it }.forEach { old ->
            diagnostics.add("Schedule cancellation schedule=${old.id.hashCode()} edge=${old.edge} " +
                "expected=${old.at} generation=${old.generation?.take(8)} accepted=${alarms.cancel(old)}")
        }
        val registeredAll = exact && armed.size == plan.nextEdges.size
        val ready = registeredAll && authorized
        val rebase = scheduleEdited || source in setOf(Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED)
        var outcome: Operation? = null
        var resumeNow = resume
        var beforeWrite: (() -> Operation?)? = null
        if (scheduleEdited || source in setOf(Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED)) {
            val old = monitor.window
            // Relevant edits include revisions to an active member, even when its end stays fixed.
            val revised = plan.active.any { id ->
                val before = registered[id to Edge.OFF]?.revision
                val after = rules.firstOrNull { it.id == id }?.revision
                before != null && before != after
            }
            if (!scheduleEdited ||
                old?.let { it.members != plan.active || it.end != plan.nextOff?.toEpochMilli() } == true || revised) {
                automaticFence.incrementAndGet()
                monitor.cancelResume(source)
            }
        }
        val auto = requestedAuto ?: opportunisticAuto
        if (auto != null) {
            val trigger = if (requestedAuto != null) autoTrigger else ResumeTrigger.OBSERVATION
            val sample = if (readOnly) checkedSetting else mode.observe()
            val checkAt = Instant.now()
            checkedSetting = sample
            readOnly = true
            val rest = readPhoneRest()
            val reason = monitor.evaluationBlock(auto, state, plan, checkAt) ?: when {
                live != null && (!currentOpportunity(live, SystemClock.elapsedRealtime()) ||
                    live.separate && !auto.canCheckLive(SystemClock.elapsedRealtime(), separate = true)) ->
                    "screen-off opportunity expired or changed"
                deferred?.stopped == true -> "deferred job interrupted"
                !authorized -> "missing switching authorization"
                !exact -> "missing exact-alarm permission"
                !ready -> "protected schedule alarms unavailable"
                mode.busy() -> "command already pending"
                sample == null -> "unknown airplane-mode setting"
                else -> null
            }
            val separateEvent = live?.takeIf { it.separate }?.delivered
            val suitability = rest.rejection.takeIf { auto.policy == ResumePolicy.SMART }
            diagnostics.add("Auto-resume check source=${trigger.name.lowercase()} detail=$source " +
                "minimumMinutes=${(auto.earliest - auto.detectedElapsed) / RESUME_MINUTE} " +
                "earliestElapsed=${auto.earliest} deliveredAt=$autoDeliveryAt deliveredElapsed=$autoDeliveryElapsed " +
                "delayMs=${autoDeliveryElapsed - auto.detectedElapsed} interactive=${rest.interactive} " +
                "keyguard=${rest.keyguard} doze=${rest.doze} remainingMs=${plan.nextOff?.toEpochMilli()?.minus(checkAt.toEpochMilli())}")
            when {
                sample == true -> diagnostics.add("Auto-resume decision=already ON submitted=false")
                reason == "deferred job interrupted" -> diagnostics.add("Auto-resume decision=$reason submitted=false")
                live != null && reason == null && rest.interactive == true -> {
                    diagnostics.add("Smart Resume stale observer edge: interactive, no opportunity spent")
                }
                reason == "screen-off opportunity expired or changed" -> {
                    diagnostics.add("Auto-resume decision=$reason submitted=false")
                    if (live != null) monitor.finishLiveOpportunity(live.ticket)
                }
                reason != null -> {
                    diagnostics.add("Auto-resume decision=$reason submitted=false")
                    monitor.cancelResume(reason)
                }
                suitability != null -> {
                    val settle = trigger == ResumeTrigger.OPPORTUNITY && live != null && rest.keyguardMayBeSettling &&
                        hasResumeTime(plan.nextOff, checkAt.plusMillis(KEYGUARD_SETTLE_MS)) &&
                        currentOpportunity(live, SystemClock.elapsedRealtime() + KEYGUARD_SETTLE_MS)
                    monitor.evaluated(auto, launched = false, reason = suitability, trigger = trigger,
                        settlingPending = settle || pendingResumeSettling != null, separateEvent = separateEvent)
                    if (settle && monitor.liveRequest(live.ticket, live.separate) != null) scheduleResumeSettling(live)
                }
                !port(source, null).armRestoration(plan.nextOff) -> {
                    diagnostics.add("Auto-resume decision=protected OFF unavailable submitted=false")
                    monitor.cancelResume("protected OFF unavailable")
                }
                !hasResumeTime(plan.nextOff, Instant.now()) -> {
                    diagnostics.add("Auto-resume decision=insufficient remaining session time submitted=false")
                    monitor.cancelResume("insufficient remaining session time")
                }
                else -> {
                    val epoch = automaticFence.get()
                    val end = requireNotNull(plan.nextOff)
                    if (live?.separate == true) {
                        observerCommand = live to epoch
                        runCatching {
                            ObserverLease.handoff(context,
                                ObserverLease(live.ticket, auto.earliest, requireNotNull(auto.observerUntil)))
                        }.onFailure { diagnostics.add("Smart Resume observer handoff watchdog unavailable: ${it.javaClass.simpleName}") }
                    }
                    beforeWrite = {
                        try {
                            val observed = mode.observe()
                            val blocked = when {
                                deferred?.stopped == true -> "deferred job interrupted"
                                live != null && !currentOpportunity(live, SystemClock.elapsedRealtime()) ->
                                    "screen-off opportunity expired or changed"
                                live?.separate == true && !SmartResumeObserver.registered(context, live.ticket) -> "observer stopped"
                                separateEvent != null && auto.observerUntil?.let { SystemClock.elapsedRealtime() >= it } != false ->
                                    "observer lease expired"
                                automaticFence.get() != epoch -> "request or schedule changed"
                                !alarms.hasExactAccess() -> "missing exact-alarm permission"
                                alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at != end -> "protected OFF unavailable"
                                !end.isAfter(Instant.now()) -> "session expired"
                                !hasResumeTime(end, Instant.now()) -> "insufficient remaining session time"
                                observed == null -> "unknown airplane-mode setting"
                                observed -> "airplane mode already ON"
                                auto.policy == ResumePolicy.SMART -> PhoneRest.read(context).rejection
                                else -> null
                            }
                            blocked?.let { Operation(Outcome.SKIPPED, "Automatic resume skipped: $it", observed) }
                        } finally {
                            if (live?.separate == true) enqueue("observer command handoff", safetyRecovery = false) {
                                if (observerCommand?.first == live) observerCommand = null
                                configureObserver()
                                emptyMap()
                            }
                        }
                    }
                    monitor.evaluated(auto, launched = true, reason = "handed to scheduler", trigger = trigger,
                        separateEvent = separateEvent)
                    checkedSetting = false
                    resumeNow = true
                    readOnly = false
                }
            }
        }
        if (guard != null) {
            val sample = mode.observe()
            val checkAt = Instant.now()
            val permitted = monitor.window?.accepts(guard[0], guard[1], state, plan, checkAt) == true &&
                ready && !context.getSystemService(android.app.KeyguardManager::class.java)!!.isDeviceLocked && !mode.busy() && sample != null && plan.nextOff?.isAfter(checkAt) == true
            if (!permitted || sample == false && !port(source, null).armRestoration(plan.nextOff)) {
                diagnostics.add("Resume rejected: session, readiness, command fence or restoration deadline")
                if (monitor.window?.accepts(guard[0], guard[1], state, plan, checkAt) == true) {
                    updateNotices(state.copy(observed = sample), plan, checkAt, actionsAllowed = false)
                }
                return emptyMap()
            }
            // AlarmManager calls above cross a process boundary. Time and lock state
            // can change while registering the watchdog, even on a serialized worker.
            if (plan.nextOff?.isAfter(Instant.now()) != true ||
                context.getSystemService(android.app.KeyguardManager::class.java)!!.isDeviceLocked) {
                diagnostics.add("Resume rejected after arming: expired or device locked")
                return emptyMap()
            }
            checkedSetting = sample
            diagnostics.add("Resume accepted session=${guard[0]}")
        }
        val engine = SchedulerEngine(port(source, event, checkedSetting, hasSample = readOnly || checkedSetting != null,
            beforeWrite = beforeWrite, previousPause = state.takeIf { beforeWrite != null }) { result ->
            // A successful rollback must not erase the failure that required it.
            if (outcome == null || outcome?.outcome == Outcome.SUCCESS) outcome = result
        })
        var current = engine.reconcile(state, plan, now, ready || (state.owned && protect && registeredAll),
            delegated = mode.method != Switching.ROOT,
            accessRestored = protect && state.retryCount > 0 && plan.active.isEmpty() &&
                (source == "switching access" || state.retryCount > SchedulerEngine.RETRY_DELAYS.size) && mode.available(),
            rebaseOverride = rebase, resume = resumeNow && authorized,
            scheduleEdited = scheduleEdited, confirmedWindow = confirmedWindow,
            observationOnly = readOnly, adoptObservedOn = adoptObservedOn)
        if (adoptObservedOn && !state.owned && current.owned && !established) {
            monitor.confirmed("adopt:${timing.temporary.quick?.id}", plan, now)
        }
        if (readOnly) current = engine.trackScheduledOff(current, plan, now, ready)
        if (current.owned != state.owned || current.manualUntil != state.manualUntil || resumeNow) {
            diagnostics.add("Reconcile source=$source desired=${plan.active.isNotEmpty()} setting=${current.observed} " +
                "owned=${current.owned} pause=${current.overrideReason} until=${current.manualUntil} restore=${plan.nextOff}")
        }
        current = updateMonitor(current, plan, now, source, fresh = true, resume = resumeNow, deliver = false)
        scheduleSettlement(current.command)
        if (event != null && outcome == null && !mode.busy() && current.command?.waiting != true) {
            val result = when {
                !authorized -> Operation(Outcome.UNSUPPORTED, "Switching access is unavailable", current.observed)
                !ready -> Operation(Outcome.FAILED, "Required alarms could not be registered", current.observed)
                else -> Operation(Outcome.SKIPPED, "This transition did not require a state change", current.observed)
            }
            record(source, event, event.edge == Edge.ON, result)
            if (result.outcome != Outcome.SKIPPED) outcome = result
        }
        updateNotices(current, plan, now, fresh = true)
        val operation = outcome
        val statuses = rows.associate { row ->
            val id = row["id"] as String
            val status = when {
                row["isEnabled"] != 1L -> "inactive"
                rules.none { it.id == id } -> "failed"
                !authorized -> "unsupported"
                !exact -> "pending"
                Edge.values().any { (id to it) !in keys } -> "failed"
                id in plan.active && (!ready || plan.nextOff == null ||
                    operation?.outcome?.let { it != Outcome.SUCCESS } == true) -> "failed"
                id in plan.active -> "active"
                else -> "armed"
            }
            id to status
        }
        val legacyQuickSleepId = prefs.getString(LEGACY_QUICK_SLEEP_ID, null)
        val snapshot = mapOf(
            "snapshotRevision" to ++snapshotRevision,
            "presetScheduleIds" to SchedulePreset.entries.mapNotNull { preset ->
                (preset.find(rows, legacyQuickSleepId)?.get("id") as? String)?.let { preset.id to it }
            }.toMap(),
            "schedules" to rows, "statuses" to statuses, "observed" to current.observed,
            "nextOn" to plan.nextOn?.toEpochMilli(), "nextOff" to plan.nextOff?.toEpochMilli(),
            "nextSessionEnd" to plan.nextSessionEnd?.toEpochMilli(),
            "quickSession" to timing.temporary.quick?.let { mapOf("id" to it.id, "end" to it.end.toEpochMilli(),
                "maxExtension" to it.maxExtensionMinutes) },
            "upcomingOccurrences" to timing.upcoming(),
            "occurrenceExceptions" to timing.exceptions(),
            "exact" to exact, "root" to mode.access().name.lowercase(),
            "wifiControls" to (Build.VERSION.SDK_INT >= 35),
            "switchingMethod" to mode.method.wire, "switchingStatus" to mode.method.status(context),
            "restorationFailed" to (current.owned && (current.command?.phase in setOf(CommandPhase.UNCERTAIN, CommandPhase.STALLED) ||
                current.retryCount > 0 && current.command == null)),
            "restorationOwned" to current.owned,
            "scheduledOffAt" to current.scheduledOffAt?.toEpochMilli(),
            "keepOn" to current.keepOn,
            "manualUntil" to current.manualUntil?.toEpochMilli(),
            "overrideReason" to current.overrideReason?.name?.lowercase(),
            "scheduleWantsOn" to plan.active.isNotEmpty(),
            "transitionPending" to (mode.busy() || current.owned &&
                current.command?.let { !it.target && it.phase == CommandPhase.SETTLING } == true ||
                current.command?.waiting == true),
            "commandPhase" to current.command?.phase?.name?.lowercase(),
            "autoResumePending" to (current.command?.purpose == CommandPurpose.SCHEDULE_START &&
                current.pendingOn && mode.awaiting(current.command.id) && monitor.window?.automaticCommand == current.command.id &&
                monitor.window?.interruption != null),
            "commandTarget" to current.command?.target,
            "notifications" to notices.preferences.selected(NoticeChannel.UPDATES),
            "notificationsAllowed" to notices.preferences.appAllowed(),
            "scheduleNotificationsAllowed" to notices.preferences.allowed(NoticeChannel.UPDATES),
            "problemNotifications" to notices.preferences.selected(NoticeChannel.PROBLEMS),
            "problemNotificationsAllowed" to notices.preferences.allowed(NoticeChannel.PROBLEMS),
            "switchingCapability" to mode.switchingCapability(),
            "sessionControls" to monitor.controls(),
            "sessionNotificationsAllowed" to monitor.allowed(),
            "reason" to operation?.reason,
            "outcome" to when {
                statuses.values.any { it == "failed" } -> if (keys.isEmpty()) "failed" else "partial"
                statuses.values.any { it == "unsupported" } -> "unsupported"
                statuses.values.any { it == "pending" } -> "failed"
                operation != null -> operation.outcome.name.lowercase()
                else -> "success"
            },
        )
        // One bounded second pass through the normal authorization and OFF guards.
        // A settling manual command will instead enter here on completion.
        if (auto == null) immediateRequest(current)?.let {
            return reconcile("immediate lock check", requestedAuto = it, autoTrigger = ResumeTrigger.OBSERVATION)
        }
        lastSnapshot = snapshot
        return if (source == "foreground") snapshot + monitor.resumeSnapshot() else publishSnapshot(snapshot)
    }

    private fun publishSnapshot(snapshot: Map<String, Any?>): Map<String, Any?> {
        val updated = snapshot + monitor.resumeSnapshot() + ("snapshotRevision" to ++snapshotRevision)
        main.post { listener?.invoke(updated) }
        return updated
    }

    private fun resumablePause(state: SessionState, plan: SchedulePlan, now: Instant) =
        state.interrupted() && !mode.busy() && monitor.window?.canResumePause(state, plan, now,
            monitor.boot, alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at) == true

    // All samples pass through the serialized scheduler. Treat the Android event
    // as a reason to read, never as proof of the writer or the direction.
    private fun reconcileExternalOn(state: SessionState, plan: SchedulePlan, now: Instant, source: String): SessionState {
        val active = state.resumeConfirmedOn() ?: return state
        if (!resumablePause(state, plan, now)) return state
        automaticFence.incrementAndGet()
        saveSession(active)
        runCatching { wifi.resumed(monitor.window) }.onFailure { diagnostics.add("Wi-Fi resume unavailable") }
        diagnostics.add("External resume confirmed source=$source pause=${monitor.window?.interruption} " +
            "remaining=${monitor.window?.remainingAttempts} submitted=false protectedOff=${plan.nextOff}")
        return active
    }

    private fun updateMonitor(
        state: SessionState,
        plan: SchedulePlan,
        now: Instant,
        source: String,
        fresh: Boolean = true,
        resume: Boolean = false,
        content: ContentDelivery? = null,
        deliver: Boolean = true,
    ): SessionState {
        var reconciled = state
        runCatching {
            if (resume && (state.pendingOn || !state.interrupted())) monitor.cancelResume("explicit or automatic resume")
            val previousPause = monitor.window?.resumeRequest?.pause
            val entry = if (source == "foreground" && opening) {
                opening = false
                SessionMonitor.OPEN_SOURCE
            } else source
            if (fresh) reconciled = reconcileExternalOn(state, plan, now, source)
            monitor.update(reconciled, plan, now, entry, reconciled.observed, fresh, content)
            // Close the read/register gap once, on the same serialized worker.
            if (monitor.registeredNow) {
                val value = mode.observe()
                val at = Instant.now()
                if (value != (monitor.window?.interruption == null) && monitor.window?.continues(plan, at) == true) {
                    monitor.sampled(at, value, "registration verification")
                    if (value != null) {
                        val latest = SchedulerEngine(port(source, null, value, hasSample = true)).reconcile(
                            reconciled, plan, at, alarmsReady = false, confirmedWindow = true, observationOnly = true)
                        reconciled = reconcileExternalOn(latest, plan, at, "registration verification")
                        monitor.update(reconciled, plan, at, "registration verification", value)
                    }
                }
            }
            configureObserver(startSeparate = monitor.window?.resumeRequest?.let { it.pause != previousPause } == true)
        }.onFailure { diagnostics.add("Observation configuration failed type=${it.javaClass.simpleName}") }
        if (fresh) runCatching { wifi.reconcile(monitor.window, reconciled, plan, now) }
            .onFailure { diagnostics.add("Wi-Fi reconciliation unavailable") }
        if (deliver) updateNotices(reconciled, plan, now, fresh)
        return reconciled
    }

    private fun updateNotices(state: SessionState, plan: SchedulePlan, now: Instant, fresh: Boolean = true, actionsAllowed: Boolean = true) {
        runCatching {
            notices.render(state, monitor.window, plan, alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at,
                now, mode.available(), alarms.hasExactAccess(), monitor.policy(), fresh, actionsAllowed)
        }.onFailure { diagnostics.add("Notification projection failed type=${it.javaClass.simpleName}") }
    }

    private fun manual(enable: Boolean, takeOver: Boolean = false, recover: Boolean = false): Map<String, Any?> {
        val now = Instant.now()
        val plan = temporaryPlan(db.schedules(), now).plan()
        val state = loadSession()
        if (enable && !takeOver && !recover && resumablePause(state, plan, now)) {
            return reconcile("manual", resume = true, adoptObservedOn = !state.owned)
        }
        val (after, operation) = SchedulerEngine(port("manual", null))
            .manual(state, plan, now, enable, takeOver, recover)
        diagnostics.add("Manual action target=$enable handover=$takeOver recovery=$recover result=${operation.outcome}")
        if ((recover || takeOver) && (operation.outcome == Outcome.SUCCESS ||
                after.command?.purpose == CommandPurpose.RESTORE && operation.pending)) {
            automaticFence.incrementAndGet()
            runCatching { wifi.abandon() }
            monitor.suppress("explicit recovery or handover", handover = true)
        }
        return reconcile("manual") + ("operation" to operation.wire())
    }

    private fun port(source: String, event: AlarmEvent?, checkedSetting: Boolean? = null, hasSample: Boolean = false,
        beforeWrite: (() -> Operation?)? = null, previousPause: SessionState? = null, onResult: (Operation) -> Unit = {}): SchedulerPort = object : SchedulerPort {
        override fun save(state: SessionState) = saveSession(state)
        override fun observe() = if (hasSample) checkedSetting else mode.observe()
        override fun execute(command: ModeCommand): Operation {
            val id = command.id
            val submitted = SystemClock.elapsedRealtime()
            val soft = Runnable {
                enqueue("root soft deadline") {
                    if (mode.awaiting(id)) {
                        diagnostics.add("Command id=$id slow source=soft-deadline elapsedMs=${SystemClock.elapsedRealtime() - submitted}; still pending")
                    }
                    emptyMap()
                }
            }
            val hard = Runnable {
                enqueue("root hard deadline") {
                    val session = loadSession()
                    if (session.command?.id == id && mode.expire(id)) {
                        diagnostics.add("Command id=$id stalled source=executor-deadline elapsedMs=${SystemClock.elapsedRealtime() - submitted}; writes fenced")
                        saveSession(session.copy(command = session.command.copy(phase = CommandPhase.STALLED)))
                        reconcile("root stalled")
                    }
                    emptyMap()
                }
            }
            val guard = beforeWrite.takeIf { command.target && command.purpose == CommandPurpose.SCHEDULE_START }
            if (guard != null) monitor.reserveAutomatic(id)
            val protected = if (mode.method != Switching.ROOT && command.target &&
                command.purpose == CommandPurpose.SCHEDULE_START) alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at else null
            val epoch = automaticFence.get()
            val finalCheck: (() -> Operation?)? = if (mode.method != Switching.ROOT && command.target &&
                command.purpose == CommandPurpose.SCHEDULE_START) ({
                if (protected == null || protected <= Instant.now() || !alarms.hasExactAccess() ||
                    alarms.expectedRecovery(AlarmScheduler.RESTORE)?.at != protected || epoch != automaticFence.get())
                    Operation(Outcome.SKIPPED, "Session protection changed.", mode.observe())
                else guard?.invoke()
            }) else guard
            val operation = mode.submit(command, { diagnostics.add("Command id=$id $it") }, finalCheck) { result ->
                enqueue("root completion") {
                    main.removeCallbacks(soft)
                    main.removeCallbacks(hard)
                    val unwritten = guard != null && mode.definitelyUnwritten(id)
                    if (!mode.consume(id)) {
                        diagnostics.add("Rejected root completion id=$id; executor slot changed")
                        return@enqueue emptyMap()
                    }
                    if (unwritten) monitor.releaseUnwritten(id)
                    val now = Instant.now()
                    val plan = runCatching { temporaryPlan(db.schedules(), now).plan() }
                        .getOrElse { SchedulePlan(emptySet(), emptyList(), null, null) }
                    val current = loadSession()
                    if (guard != null && previousPause != null && current.command?.id == id && result.outcome == Outcome.SKIPPED) {
                        saveSession(previousPause.copy(observed = result.observed))
                        if (!previousPause.owned) port(source, event).armRestoration(previousPause.scheduledOffAt)
                        port(source, event).armRetry(previousPause.retryAt)
                        diagnostics.add("Automatic ON skipped before write id=$id reason=${result.reason} off=${plan.nextOff}")
                    } else SchedulerEngine(port(source, event)).complete(current, id, result, plan, now)
                    reconcile("root completion")
                }
            }
            if (guard != null && !operation.pending) monitor.releaseUnwritten(id)
            if (guard != null) diagnostics.add("Auto-resume command id=$id submitted=${operation.pending}")
            if (operation.pending) {
                main.postDelayed(soft, 4000)
                main.postDelayed(hard, SchedulerEngine.COMMAND_LIMIT_SECONDS * 1000)
            }
            return operation
        }
        override fun awaiting(command: ModeCommand) = mode.awaiting(command.id)
        override fun now() = Instant.now()
        override fun busy() = mode.busy()
        override fun trace(message: String) = diagnostics.add(message)
        override fun armRestoration(at: Instant?): Boolean {
            val accepted = setRecovery(AlarmScheduler.RESTORE, at)
            if (accepted || at == null) scheduleLocalRecovery(AlarmScheduler.RESTORE, at)
            return accepted
        }
        override fun armRetry(at: Instant?): Boolean {
            scheduleLocalRecovery(AlarmScheduler.RETRY, at)
            return setRecovery(AlarmScheduler.RETRY, at, allowInexact = true)
        }
        override fun record(enable: Boolean, result: Operation) {
            onResult(result)
            this@SchedulerRuntime.record(source, event, enable, result)
        }
    }

    private fun scheduleLocalRecovery(type: String, at: Instant?) {
        if (localRecovery[type]?.first == at) return
        localRecovery.remove(type)?.second?.let(main::removeCallbacks)
        if (at == null) return
        val task = Runnable {
            enqueue("in-process $type") {
                if (localRecovery[type]?.first != at) return@enqueue emptyMap()
                localRecovery.remove(type)
                val occurrence = alarms.expectedRecovery(type)
                diagnostics.add("In-process wake type=$type deadline=$at occurrence=${occurrence?.id?.take(8)}")
                reconcile("in-process $type")
            }
        }
        localRecovery[type] = at to task
        main.postDelayed(task, (at.toEpochMilli() - System.currentTimeMillis()).coerceAtLeast(1))
    }

    private fun scheduleSettlement(command: ModeCommand?) {
        if (command?.phase != CommandPhase.SETTLING || settlement?.first == command.id) return
        settlement?.second?.let(main::removeCallbacks)
        val task = Runnable {
            enqueue("setting settled") {
                if (loadSession().command?.id != command.id) return@enqueue emptyMap()
                reconcile("setting settled")
            }
        }
        settlement = command.id to task
        val deadline = command.startedAt.plusSeconds(SchedulerEngine.SETTLING_SECONDS)
        main.postDelayed(task, (deadline.toEpochMilli() - System.currentTimeMillis()).coerceAtLeast(1))
    }

    private fun setRecovery(type: String, at: Instant?, allowInexact: Boolean = false): Boolean {
        val before = alarms.expectedRecovery(type)
        val accepted = alarms.setRecovery(type, at, allowInexact)
        val after = alarms.expectedRecovery(type)
        if (before != after || !accepted) diagnostics.add("Recovery alarm type=$type previous=$before occurrence=$after requested=$at accepted=$accepted")
        return accepted
    }

    private fun recoverFromStorageError() {
        runCatching {
            val saved = loadSession()
            if (saved.owned || saved.pendingOn) {
                val empty = SchedulePlan(emptySet(), emptyList(), null, null)
                SchedulerEngine(port("storage recovery", null)).reconcile(saved, empty, Instant.now(), false)
            }
        }.onFailure { Log.e(TAG, "Connectivity recovery after storage failure failed", it) }
    }

    private fun record(source: String, event: AlarmEvent?, enable: Boolean, operation: Operation) {
        runCatching {
            if (enable && operation.outcome in setOf(Outcome.FAILED, Outcome.PARTIAL, Outcome.UNSUPPORTED) && !operation.pending &&
                (event?.edge == Edge.ON || source != "manual" && loadSession().command?.purpose != CommandPurpose.MANUAL)) {
                notices.failedStart()
            }
        }.onFailure { diagnostics.add("Notification outcome unavailable type=${it.javaClass.simpleName}") }
    }

    private fun loadSession(): SessionState {
        val observed = if (prefs.contains("observed")) prefs.getBoolean("observed", false) else null
        val command = prefs.getString("commandId", null)?.let { id ->
            time("commandAt")?.let { at ->
                ModeCommand(id, prefs.getBoolean("commandTarget", false), at,
                    CommandPhase.valueOf(prefs.getString("commandPhase", CommandPhase.RUNNING.name)!!),
                    prefs.getString("commandPurpose", null)?.let(CommandPurpose::valueOf)
                        ?: if (prefs.getBoolean("pendingOn", false)) CommandPurpose.SCHEDULE_START else CommandPurpose.RESTORE)
            }
        }
        return SessionState(
            prefs.getBoolean("owned", false), prefs.getBoolean("pendingOn", false), observed,
            time("manualUntil"), prefs.getInt("retryCount", 0), time("retryAt"),
            prefs.getString("overrideReason", null)?.let(OverrideReason::valueOf), command,
            time("scheduledOffAt"), prefs.getBoolean("keepOn", false),
        )
    }

    private fun saveSession(state: SessionState) {
        val confirmed = state.command
        val establish = confirmed?.purpose == CommandPurpose.SCHEDULE_START && confirmed.phase == CommandPhase.SETTLING &&
            state.observed == true && prefs.getString("commandId", null) == confirmed.id &&
            prefs.getString("commandPhase", null) in setOf("RUNNING", "STALLED")
        val edit = prefs.edit().putBoolean("owned", state.owned).putBoolean("pendingOn", state.pendingOn)
            .putInt("retryCount", state.retryCount)
        if (state.observed == null) edit.remove("observed") else edit.putBoolean("observed", state.observed)
        edit.putLong("manualUntil", state.manualUntil?.toEpochMilli() ?: 0)
        edit.putString("overrideReason", state.overrideReason?.name)
        edit.putLong("retryAt", state.retryAt?.toEpochMilli() ?: 0)
        edit.putLong("scheduledOffAt", state.scheduledOffAt?.toEpochMilli() ?: 0)
        edit.putBoolean("keepOn", state.keepOn)
        val command = state.command
        edit.putString("commandId", command?.id)
            .putString("commandPhase", command?.phase?.name)
            .putString("commandPurpose", command?.purpose?.name)
            .putBoolean("commandTarget", command?.target == true)
            .putLong("commandAt", command?.startedAt?.toEpochMilli() ?: 0)
        check(edit.commit()) { "Could not save connectivity ownership" }
        if (establish) runCatching {
            val at = confirmed.startedAt // finish() sets this to actual confirmed completion.
            val rows = db.schedules()
            val plan = temporaryPlan(rows, at).plan()
            monitor.confirmed(confirmed.id, plan, at)
            runCatching { wifi.confirmed(monitor.window, confirmed.id, plan, rows) }
                .onFailure { diagnostics.add("Wi-Fi start unavailable") }
        }.onFailure { diagnostics.add("Could not persist observation start type=${it.javaClass.simpleName}") }
    }

    private fun time(key: String) = prefs.getLong(key, 0).takeIf { it != 0L }?.let(Instant::ofEpochMilli)

    private fun saveArmed(armed: List<AlarmEvent>) {
        val encoded = JSONArray(armed.map { event ->
            JSONArray(listOf(event.id, event.name, event.edge.name, event.revision, event.at.toEpochMilli(), event.generation))
        })
        check(prefs.edit().putString("armed", encoded.toString()).remove("generation").commit())
    }

    private fun loadArmed(): List<AlarmEvent> {
        val values = JSONArray(prefs.getString("armed", "[]"))
        return (0 until values.length()).map { index ->
            val item = values.getJSONArray(index)
            AlarmEvent(item.getString(0), item.getString(1), Edge.valueOf(item.getString(2)),
                item.getString(3), Instant.ofEpochMilli(item.getLong(4)),
                if (item.length() > 5) item.getString(5) else prefs.getString("generation", null))
        }
    }

    private fun rules(rows: List<Map<String, Any?>>) = rows.filter { it["isEnabled"] == 1L }
        .mapNotNull(DatabaseHelper::parseRule)

    private fun enqueue(source: String, result: ((Map<String, Any?>) -> Unit)? = null, safetyRecovery: Boolean = true, action: () -> Map<String, Any?>) {
        worker.execute {
            val response = try {
                if (userManager.isUserUnlocked) action()
                else mapOf("outcome" to "failed", "error" to "Unlock Android to access schedules")
            } catch (error: IllegalArgumentException) {
                mapOf("outcome" to "failed", "error" to (error.message ?: "Invalid schedule"))
            } catch (error: Exception) {
                Log.e(TAG, "Scheduler operation failed: $source", error)
                if (safetyRecovery) recoverFromStorageError()
                mapOf("outcome" to "failed", "error" to "Scheduler storage or Android service unavailable")
            }
            if (result != null) main.post { result(response) }
        }
    }

    companion object {
        private const val TAG = "SchedulerRuntime"
        private const val LEGACY_QUICK_SLEEP_ID = "legacy_quick_sleep_schedule_id"

        @Volatile private var instance: SchedulerRuntime? = null

        fun get(context: Context): SchedulerRuntime = instance ?: synchronized(this) {
            instance ?: SchedulerRuntime(context.applicationContext).also { instance = it }
        }
    }
}
