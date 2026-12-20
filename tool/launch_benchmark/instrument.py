"""Add profiling hooks to a disposable checkout."""
from pathlib import Path

def change(file, pattern, replacement):
    p = Path(file)
    text = p.read_text()
    assert text.count(pattern) == 1, (file, pattern)
    p.write_text(text.replace(pattern, replacement))

kotlin = 'android/app/src/main/kotlin/com/airplane/scheduler/MainActivity.kt'
change(kotlin, 'class MainActivity : FlutterActivity() {', '''class MainActivity : FlutterActivity() {
    private var launch = 0L
    private val elapsed get() = android.os.SystemClock.elapsedRealtime() - launch
    private fun startupMark(name: String) = android.util.Log.i("LaunchBenchmark", "$name=$elapsed")

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        launch = android.os.SystemClock.elapsedRealtime()
        if (intent.getBooleanExtra("benchmarkSeed", false)) {
            getSharedPreferences("launch_setup", MODE_PRIVATE).edit().putString("stage", "complete").commit()
            getSharedPreferences("native_scheduler", MODE_PRIVATE).edit()
                .putBoolean("notifications", true).putBoolean("sessionControls", false).commit()
            DatabaseHelper(this).use { db ->
                db.writableDatabase.execSQL("INSERT INTO execution_history(enable, executedAt, outcome, source) VALUES (0,0,'success','benchmark')")
                repeat(24) { index ->
                    db.save(mapOf("id" to "fixture-$index", "name" to "Schedule ${index + 1}",
                        "enableTime" to """{"hour":20,"minute":0}""",
                        "disableTime" to """{"hour":7,"minute":0}""",
                        "daysOfWeek" to "[true,true,true,true,true,true,true]"), java.time.Instant.now())
                }
            }
        }
        intent.getStringExtra("benchmarkStage")?.let {
            getSharedPreferences("launch_setup", MODE_PRIVATE).edit().putString("stage", it).commit()
        }
        if (intent.getBooleanExtra("benchmarkInspect", false)) {
            DatabaseHelper(this).use { db ->
                android.util.Log.i("LaunchBenchmark", "retainedHistory=${android.database.DatabaseUtils.queryNumEntries(db.readableDatabase, "execution_history")}")
            }
            val allowed = getSharedPreferences("native_scheduler", MODE_PRIVATE).getBoolean("notifications", false)
            android.util.Log.i("LaunchBenchmark", "retainedNotificationPreference=$allowed")
        }
        super.onCreate(savedInstanceState)
        startupMark("activityCreated")
    }

    override fun onResume() {
        super.onResume()
        startupMark("androidResume")
    }
''')
change(kotlin, '                when (call.method) {\n                    "airplaneSettings"',  '''                when (call.method) {
                    "benchmarkMetric" -> {
                        val event = call.arguments as String
                        if (event == "actionable") reportFullyDrawn()
                        startupMark(event)
                        result.success(null)
                    }
                    "airplaneSettings"''')
change(kotlin, '                        result.success(it)', '''                        if (call.method == "snapshot") {
                            startupMark("nativeSnapshotResult")
                            val count = (it["schedules"] as? List<*>)?.size ?: -1
                            android.util.Log.i("LaunchBenchmark", "rowCount=$count")
                        }
                        result.success(it)''')

dart = 'lib/main.dart'
change(dart, '  WidgetsFlutterBinding.ensureInitialized();', '''  WidgetsFlutterBinding.ensureInitialized();
  const metrics = MethodChannel('com.airplane.scheduler/scheduler');
  metrics.invokeMethod<void>('benchmarkMetric', 'dartEntry');
  WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) {
    metrics.invokeMethod<void>('benchmarkMetric', 'rasterized');
  });''')
# The candidate exposes a single awaited launch preference read as well.
change(dart, '  runApp(', '''  metrics.invokeMethod<void>('benchmarkMetric', 'bootstrapComplete');
  runApp(''')

provider = 'lib/providers/schedule_provider.dart'
p = Path(provider)
p.write_text("import 'package:flutter/services.dart';\n" + p.read_text())
change(provider, '    final snapshot = SchedulerSnapshot(response);', '''    final snapshot = SchedulerSnapshot(response);
    if (method == 'snapshot') {
      const MethodChannel('com.airplane.scheduler/scheduler').invokeMethod<void>('benchmarkMetric', 'dartSnapshot');
    }''')

home = 'lib/screens/home_screen.dart'
p = Path(home)
p.write_text("import 'package:flutter/services.dart';\n" + p.read_text())
change(home, '  int _tab = 0;', '''  bool _reportedLaunch = false;
  int _tab = 0;''')
change(home, '    final snapshot = ref.watch(scheduleProvider);', '''    final snapshot = ref.watch(scheduleProvider);
    if (!_reportedLaunch && snapshot.hasValue) {
      _reportedLaunch = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        const MethodChannel('com.airplane.scheduler/scheduler').invokeMethod<void>('benchmarkMetric', 'actionable');
      });
    }''')


# Stopwatch measurements inside the same foreground transaction as the UI's first snapshot.
runtime = Path('android/app/src/main/kotlin/com/airplane/scheduler/SchedulerRuntime.kt')
source = runtime.read_text()
start = source.index('    private fun reconcile(')
head, reconcile = source[:start], source[start:]
reconcile = reconcile.replace('        val rows = db.schedules()', """        val benchmarkStart = android.os.SystemClock.elapsedRealtime()
        val rows = db.schedules()
        if (source == "foreground") Log.i("LaunchBenchmark", "dbQueryMs=${android.os.SystemClock.elapsedRealtime() - benchmarkStart}")""", 1)
reconcile = reconcile.replace('        val plan = planner.plan(rules, now)', """        val beforePlan = android.os.SystemClock.elapsedRealtime()
        val plan = planner.plan(rules, now)
        if (source == "foreground") Log.i("LaunchBenchmark", "planMs=${android.os.SystemClock.elapsedRealtime() - beforePlan}")""", 1)
reconcile = reconcile.replace('        val ready = exact && authorized', """        if (source == "foreground") Log.i("LaunchBenchmark", "queryPlanAlarmMs=${android.os.SystemClock.elapsedRealtime() - benchmarkStart}")
        val ready = exact && authorized""", 1)
runtime.write_text(head + reconcile)

app = 'lib/app.dart'
p = Path(app)
s = p.read_text()
s = "import 'package:flutter/services.dart';\n" + s
s = s.replace('    return MaterialApp(', """    final watch = Stopwatch()..start();
    final application = MaterialApp(""", 1)
a = s.rfind('    );')
s = s[:a] + s[a:].replace('    );', """    );
    const MethodChannel('com.airplane.scheduler/scheduler').invokeMethod<void>(
      'benchmarkMetric', 'themeMs=${watch.elapsedMilliseconds}',
    );
    return application;""", 1)
p.write_text(s)
# Preserve the activity-origin metrics while recording local durations separately.
p = Path(kotlin)
p.write_text(p.read_text().replace('                        startupMark(event)', """                        if (event.contains('=')) android.util.Log.i("LaunchBenchmark", event)
                        else startupMark(event)"""))

onboarding = 'lib/screens/onboarding_screen.dart'
p = Path(onboarding)
p.write_text("import 'package:flutter/services.dart';\n" + p.read_text())
change(onboarding, 'class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {',
       """class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  bool _reportedWelcome = false;
""")
change(onboarding, '    final state = ref.watch(scheduleProvider);', """    if (!_reportedWelcome) {
      _reportedWelcome = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        const channel = MethodChannel('com.airplane.scheduler/scheduler');
        channel.invokeMethod<void>('benchmarkMetric', 'welcome');
        channel.invokeMethod<void>('benchmarkMetric', 'actionable');
      });
    }
    final state = ref.watch(scheduleProvider);""")
