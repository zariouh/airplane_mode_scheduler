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
            DatabaseHelper(this).use { db ->
                repeat(24) { index ->
                    db.save(mapOf("id" to "fixture-$index", "name" to "Schedule ${index + 1}",
                        "enableTime" to """{"hour":20,"minute":0}""",
                        "disableTime" to """{"hour":7,"minute":0}""",
                        "daysOfWeek" to "[true,true,true,true,true,true,true]"), java.time.Instant.now())
                }
            }
        }
        super.onCreate(savedInstanceState)
        startupMark("activityCreated")
    }

    override fun onResume() {
        super.onResume()
        startupMark("androidResume")
    }
''')
change(kotlin, '                when (call.method) {', '''                when (call.method) {
                    "benchmarkMetric" -> {
                        val event = call.arguments as String
                        if (event == "actionable") reportFullyDrawn()
                        startupMark(event)
                        result.success(null)
                    }''')
change(kotlin, '                        result.success(it)', '''                        if (call.method == "snapshot") startupMark("nativeSnapshotResult")
                        result.success(it)''')

baseline = '--baseline' in __import__('sys').argv
dart = 'lib/main.dart'
change(dart, '  WidgetsFlutterBinding.ensureInitialized();', '''  WidgetsFlutterBinding.ensureInitialized();
  const metrics = MethodChannel('com.airplane.scheduler/scheduler');
  metrics.invokeMethod<void>('benchmarkMetric', 'dartEntry');
  WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) {
    metrics.invokeMethod<void>('benchmarkMetric', 'rasterized');
  });''')
# The candidate exposes a single awaited launch preference read as well.
if baseline:
    change(dart, '  runApp(', '''  metrics.invokeMethod<void>('benchmarkMetric', 'bootstrapComplete');
  runApp(''')
else:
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
