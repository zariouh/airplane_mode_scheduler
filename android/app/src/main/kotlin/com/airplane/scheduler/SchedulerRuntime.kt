package com.airplane.scheduler

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.UserManager
import android.util.Log
import java.time.Clock
import java.time.Instant
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import org.json.JSONArray
import org.json.JSONObject

internal class SchedulerRuntime private constructor(private val context: Context) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val prefs = context.getSharedPreferences("native_scheduler", Context.MODE_PRIVATE)
    private val db = DatabaseHelper(context)
    private val alarms = AlarmScheduler(context)
    private val mode = AirplaneModeManager(context)
    private val userManager = requireNotNull(context.getSystemService(UserManager::class.java))
    private val notifications = requireNotNull(context.getSystemService(NotificationManager::class.java))
    private val diagnostics = SchedulerDiagnostics(prefs, context)
    private var initializedAlarms = false
    private var authorization: Pair<Boolean, Boolean>? = null
    private val localRecovery = mutableMapOf<String, Pair<Instant, Runnable>>()
    private var settlement: Pair<String, Runnable>? = null
    private var snapshotRevision = 0L

    // Installed and invoked on Android's main thread.
    var listener: ((Map<String, Any?>) -> Unit)? = null

    private val radioObserver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val received = Instant.now()
            val hint = intent.getBooleanExtra("state", false).takeIf { intent.hasExtra("state") }
            enqueue("airplane broadcast") {
                diagnostics.add("Broadcast received=$received hint=$hint readback=${mode.observe()} (hint does not identify sender)")
                reconcile("airplane broadcast")
            }
        }
    }

    init {
        val filter = IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED)
        if (Build.VERSION.SDK_INT >= 33) context.registerReceiver(radioObserver, filter, Context.RECEIVER_EXPORTED)
        else {
            @Suppress("DEPRECATION")
            context.registerReceiver(radioObserver, filter)
        }
    }

    fun call(method: String, args: Map<*, *>, result: (Map<String, Any?>) -> Unit) {
        enqueue(method, result) {
            when (method) {
                "snapshot" -> reconcile("foreground")
                "saveSchedule" -> edit {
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
                "quickSleep" -> edit {
                    val existing = db.schedules().firstOrNull {
                        it["id"] == DatabaseHelper.QUICK_SLEEP ||
                            it["name"] == "Quick Sleep Mode" &&
                            (it["id"] as String).all(Char::isDigit) &&
                            it["description"] == LEGACY_QUICK_SLEEP_DESCRIPTION
                    }
                    val id = existing?.get("id") as? String ?: db.save(
                        mapOf(
                            "id" to DatabaseHelper.QUICK_SLEEP, "name" to "Quick Sleep Mode",
                            "description" to LEGACY_QUICK_SLEEP_DESCRIPTION,
                            "enableTime" to """{"hour":22,"minute":0}""",
                            "disableTime" to """{"hour":7,"minute":0}""",
                            "daysOfWeek" to """[true,true,true,true,true,true,true]""",
                        ), Instant.now(),
                    )
                    if (existing?.get("isEnabled") == 0L) db.setEnabled(id, true)
                    reconcile("schedule edit") + ("savedId" to id)
                }
                "requestRoot" -> {
                    val operation = mode.requestRoot()
                    if (operation.outcome == Outcome.SUCCESS) {
                        val state = loadSession()
                        saveSession(state.copy(retryCount = 0, retryAt = null))
                    }
                    reconcile("root setup") + ("operation" to operation.wire())
                }
                "manual" -> manual(args["enabled"] as Boolean)
                "recoverConnectivity" -> manual(false, recover = true)
                "keepAirplaneOn" -> manual(true, takeOver = true)
                "resumeAutomation" -> reconcile("user resumed automation", resume = true)
                "diagnostic" -> {
                    val operation = mode.checkControl()
                    diagnostics.add("Read-only control check: ${operation.outcome} setting=${operation.observed} ${operation.evidence.orEmpty()}")
                    mapOf("operation" to operation.wire())
                }
                "diagnosticReport" -> mapOf("report" to diagnostics.report(loadSession(), mode.observe()))
                "history" -> mapOf("entries" to db.history())
                "clearHistory" -> {
                    db.clearHistory()
                    mapOf("entries" to emptyList<Any>())
                }
                "notifications" -> {
                    check(prefs.edit().putBoolean("notifications", args["enabled"] == true).commit())
                    reconcile("foreground")
                }
                else -> error("Unknown scheduler operation")
            }
        }
    }

    private fun edit(action: () -> Map<String, Any?>): Map<String, Any?> {
        // A pending repair survives a killed process between the SQLite write and
        // registration. Set it before touching rows so there is no mutation gap.
        check(setRecovery(AlarmScheduler.MUTATION, Instant.now().plusSeconds(30), allowInexact = true)) {
            "Could not schedule protection for a schedule edit"
        }
        val response = action()
        setRecovery(AlarmScheduler.MUTATION, null)
        return response
    }

    fun onBroadcast(intent: Intent, pending: BroadcastReceiver.PendingResult) {
        val deliveredAt = Instant.now()
        val finished = AtomicBoolean()
        val finish = Runnable { if (finished.compareAndSet(false, true)) pending.finish() }
        main.postDelayed(finish, 8500)
        worker.execute {
            try {
                if (userManager.isUserUnlocked) {
                    val source = intent.action
                    if (source == AlarmScheduler.ACTION) dispatchAlarm(intent, deliveredAt)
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
                Log.e(TAG, "Scheduler broadcast failed", error)
                recoverFromStorageError()
            } finally {
                main.removeCallbacks(finish)
                finish.run()
            }
        }
    }

    private fun dispatchAlarm(intent: Intent, deliveredAt: Instant) {
        val uri = intent.data ?: return
        if (uri.scheme != "scheduler" || uri.authority != context.packageName) return
        val path = uri.pathSegments
        if (path.size == 2 && path[0] == "recovery" &&
            path[1] in setOf(AlarmScheduler.RESTORE, AlarmScheduler.RETRY, AlarmScheduler.MUTATION)
        ) {
            diagnostics.add("Recovery delivery type=${path[1]} expected=${alarms.expectedRecovery(path[1])} delivered=$deliveredAt")
            alarms.deliveredRecovery(path[1], deliveredAt)
            reconcile(when (path[1]) {
                AlarmScheduler.RESTORE -> "restoration alarm"
                AlarmScheduler.RETRY -> "restoration retry"
                else -> "schedule edit recovery"
            })
            return
        }
        if (path.size != 3 || path[0] != "schedule") return
        val generation = intent.getStringExtra(AlarmScheduler.GENERATION)
        val event = loadArmed().firstOrNull { it.id == path[1] && it.edge.name == path[2] }
        if (event == null) {
            diagnostics.add("Schedule alarm rejected: no registration, schedule=${path[1].hashCode()} edge=${path[2]} delivered=$deliveredAt")
            return
        }
        val rule = rules(db.schedules()).firstOrNull { it.id == event.id }
        val accepted = validDelivery(generation, event.generation, event, rule, deliveredAt)
        diagnostics.add("Schedule delivery schedule=${event.id.hashCode()} edge=${event.edge} expected=${event.at} " +
            "delivered=$deliveredAt generation=${generation?.take(8)} current=${event.generation?.take(8)} accepted=$accepted")
        if (!accepted) return
        reconcile("alarm", event)
    }

    private fun reconcile(source: String, event: AlarmEvent? = null, resume: Boolean = false): Map<String, Any?> {
        val rows = db.schedules()
        val rules = rules(rows)
        val planner = SchedulePlanner(Clock.systemDefaultZone())
        val authorized = mode.verifyAuthorization()
        val exact = alarms.hasExactAccess()
        val access = authorized to exact
        if (authorization != access) {
            diagnostics.add("Capabilities root=$authorized exact=$exact source=$source")
            if (!exact || authorization?.second == false) alarms.invalidateRecovery()
            authorization = access
        }
        val now = Instant.now()
        val plan = planner.plan(rules, now)
        val previous = loadArmed()
        val registered = previous.associateBy { it.id to it.edge }
        val armed = if (exact && authorized) plan.nextEdges.mapNotNull { transition ->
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
        registered.keys.filterNot(keys::contains).forEach { (id, edge) ->
            diagnostics.add("Schedule cancellation schedule=${id.hashCode()} edge=$edge accepted=${alarms.cancel(id, edge)}")
        }
        val ready = exact && authorized && armed.size == plan.nextEdges.size
        val saved = loadSession()
        val state = if (source == Intent.ACTION_TIME_CHANGED && saved.retryAt != null) {
            saved.copy(retryAt = now).also(::saveSession)
        } else saved
        val rebase = source in setOf("schedule edit", "schedule edit recovery",
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED)
        var outcome: Operation? = null
        val current = SchedulerEngine(port(source, event) { result ->
            // A successful rollback must not erase the failure that required it.
            if (outcome == null || outcome?.outcome == Outcome.SUCCESS) outcome = result
        }).reconcile(state, plan, now, ready, rebaseOverride = rebase, resume = resume)
        if (current.owned != state.owned || current.manualUntil != state.manualUntil || resume) {
            diagnostics.add("Reconcile source=$source desired=${plan.active.isNotEmpty()} setting=${current.observed} " +
                "owned=${current.owned} pause=${current.overrideReason} until=${current.manualUntil} restore=${plan.nextOff}")
        }
        scheduleSettlement(current.command)
        if (event != null && outcome == null) {
            val result = when {
                !authorized -> Operation(Outcome.UNSUPPORTED, "Root authorization is unavailable", current.observed)
                !ready -> Operation(Outcome.FAILED, "Required alarms could not be registered", current.observed)
                else -> Operation(Outcome.SKIPPED, "This transition did not require a state change", current.observed)
            }
            record(source, event, event.edge == Edge.ON, result)
            if (result.outcome != Outcome.SKIPPED) outcome = result
        }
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
        val snapshot = mapOf(
            "snapshotRevision" to ++snapshotRevision,
            "schedules" to rows, "statuses" to statuses, "observed" to current.observed,
            "nextOn" to plan.nextOn?.toEpochMilli(), "nextOff" to plan.nextOff?.toEpochMilli(),
            "exact" to exact, "root" to if (authorized) "authorized" else mode.access().name.lowercase(),
            "restorationFailed" to (current.owned && (current.command?.phase == CommandPhase.UNCERTAIN ||
                current.retryCount > 0 && current.command?.phase != CommandPhase.SETTLING)),
            "restorationOwned" to current.owned,
            "manualUntil" to current.manualUntil?.toEpochMilli(),
            "overrideReason" to current.overrideReason?.name?.lowercase(),
            "scheduleWantsOn" to plan.active.isNotEmpty(),
            "transitionPending" to (mode.busy() || current.owned &&
                current.command?.let { !it.target && it.phase == CommandPhase.SETTLING } == true),
            "notifications" to prefs.getBoolean("notifications", false),
            "notificationsAllowed" to notificationsAllowed(),
            "reason" to operation?.reason,
            "outcome" to when {
                statuses.values.any { it == "failed" } -> if (keys.isEmpty()) "failed" else "partial"
                statuses.values.any { it == "unsupported" } -> "unsupported"
                statuses.values.any { it == "pending" } -> "failed"
                operation != null -> operation.outcome.name.lowercase()
                else -> "success"
            },
        )
        if (source != "foreground") main.post { listener?.invoke(snapshot) }
        return snapshot
    }

    private fun manual(enable: Boolean, takeOver: Boolean = false, recover: Boolean = false): Map<String, Any?> {
        val now = Instant.now()
        val plan = SchedulePlanner(Clock.systemDefaultZone()).plan(rules(db.schedules()), now)
        val (_, operation) = SchedulerEngine(port("manual", null))
            .manual(loadSession(), plan, now, enable, takeOver, recover)
        diagnostics.add("Manual action target=$enable handover=$takeOver recovery=$recover result=${operation.outcome}")
        return reconcile("manual") + ("operation" to operation.wire())
    }

    private fun port(source: String, event: AlarmEvent?, onResult: (Operation) -> Unit = {}) = object : SchedulerPort {
        override fun save(state: SessionState) = saveSession(state)
        override fun observe() = mode.observe()
        override fun toggle(enable: Boolean) = mode.toggle(enable)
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
        if (before != at || !accepted) diagnostics.add("Recovery alarm type=$type previous=$before expected=$at accepted=$accepted")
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
        runCatching { db.addHistory(event, enable, operation, Instant.now(), source) }
            .onFailure { Log.e(TAG, "Could not write execution history", it) }
        if (operation.outcome != Outcome.SKIPPED) {
            runCatching { notify(enable, operation) }.onFailure { Log.w(TAG, "Could not post notification", it) }
        }
    }

    private fun notificationsAllowed(): Boolean = notifications.areNotificationsEnabled()

    private fun notify(enable: Boolean, operation: Operation) {
        if (!prefs.getBoolean("notifications", false) || !notificationsAllowed()) return
        val channel = "airplane_execution"
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            notifications.createNotificationChannel(NotificationChannel(channel, "Schedule results", NotificationManager.IMPORTANCE_DEFAULT))
            Notification.Builder(context, channel)
        } else Notification.Builder(context)
        val success = operation.outcome == Outcome.SUCCESS
        val title = when {
            success && enable -> "Android setting reports airplane mode on"
            success -> "Android setting reports airplane mode off"
            enable -> "Airplane mode could not be enabled"
            else -> "Check connectivity restoration"
        }
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        notifications.notify(if (success) 1 else 2, builder.setSmallIcon(R.drawable.ic_stat_airplane)
            .setContentTitle(title).setContentText(operation.reason ?: "Airplane Mode Scheduler")
            .setContentIntent(open).setAutoCancel(true).build())
    }

    private fun loadSession(): SessionState {
        val observed = if (prefs.contains("observed")) prefs.getBoolean("observed", false) else null
        val command = prefs.getString("commandId", null)?.let { id ->
            time("commandAt")?.let { at ->
                ModeCommand(id, prefs.getBoolean("commandTarget", false), at,
                    CommandPhase.valueOf(prefs.getString("commandPhase", CommandPhase.RUNNING.name)!!))
            }
        }
        return SessionState(
            prefs.getBoolean("owned", false), prefs.getBoolean("pendingOn", false), observed,
            time("manualUntil"), prefs.getInt("retryCount", 0), time("retryAt"),
            prefs.getString("overrideReason", null)?.let(OverrideReason::valueOf), command,
        )
    }

    private fun saveSession(state: SessionState) {
        val edit = prefs.edit().putBoolean("owned", state.owned).putBoolean("pendingOn", state.pendingOn)
            .putInt("retryCount", state.retryCount)
        if (state.observed == null) edit.remove("observed") else edit.putBoolean("observed", state.observed)
        edit.putLong("manualUntil", state.manualUntil?.toEpochMilli() ?: 0)
        edit.putString("overrideReason", state.overrideReason?.name)
        edit.putLong("retryAt", state.retryAt?.toEpochMilli() ?: 0)
        val command = state.command
        edit.putString("commandId", command?.id)
            .putString("commandPhase", command?.phase?.name)
            .putBoolean("commandTarget", command?.target == true)
            .putLong("commandAt", command?.startedAt?.toEpochMilli() ?: 0)
        check(edit.commit()) { "Could not save connectivity ownership" }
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

    private fun enqueue(source: String, result: ((Map<String, Any?>) -> Unit)? = null, action: () -> Map<String, Any?>) {
        worker.execute {
            val response = try {
                if (userManager.isUserUnlocked) action()
                else mapOf("outcome" to "failed", "error" to "Unlock Android to access schedules")
            } catch (error: IllegalArgumentException) {
                mapOf("outcome" to "failed", "error" to (error.message ?: "Invalid schedule"))
            } catch (error: Exception) {
                Log.e(TAG, "Scheduler operation failed: $source", error)
                recoverFromStorageError()
                mapOf("outcome" to "failed", "error" to "Scheduler storage or Android service unavailable")
            }
            if (result != null) main.post { result(response) }
        }
    }

    companion object {
        private const val TAG = "SchedulerRuntime"
        private const val LEGACY_QUICK_SLEEP_DESCRIPTION = "Automatically enable airplane mode at bedtime and disable at wake time"

        @Volatile private var instance: SchedulerRuntime? = null

        fun get(context: Context): SchedulerRuntime = instance ?: synchronized(this) {
            instance ?: SchedulerRuntime(context.applicationContext).also { instance = it }
        }
    }
}
