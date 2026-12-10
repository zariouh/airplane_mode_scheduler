// Emulator delivery probe. It reads Android state and never switches radios.
package org.goairplane.lifetime;

import android.app.*;
import android.app.job.*;
import android.content.*;
import android.os.*;
import android.os.Process;
import android.provider.Settings;
import android.view.Gravity;
import android.widget.TextView;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.UUID;

public class Probe extends Activity {
    private static final int IDLE = 71;
    private static final int OPPORTUNITY = 72;
    private static final int NOTICE = 73;
    private static final long CREATED = SystemClock.elapsedRealtime();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static BroadcastReceiver receiver;
    private static long cycle;
    private static boolean screenOff;
    private static boolean started;
    private static int wakeups;

    private static long now() { return SystemClock.elapsedRealtime(); }
    private static SharedPreferences state(Context c) {
        return c.getSharedPreferences("trial", MODE_PRIVATE);
    }

    private static String phone(Context c) {
        PowerManager power = c.getSystemService(PowerManager.class);
        return " interactive=" + power.isInteractive()
            + " keyguard=" + c.getSystemService(KeyguardManager.class).isKeyguardLocked()
            + " doze=" + power.isDeviceIdleMode()
            + " airplane=" + Settings.Global.getInt(c.getContentResolver(), "airplane_mode_on", -1);
    }

    private static synchronized void log(Context c, String message) {
        ActivityManager.RunningAppProcessInfo proc = new ActivityManager.RunningAppProcessInfo();
        ActivityManager.getMyMemoryState(proc);
        String line = "elapsed=" + now() + " uptime=" + SystemClock.uptimeMillis()
            + " wall=" + System.currentTimeMillis() + " pid=" + Process.myPid()
            + " created=" + CREATED + " importance=" + proc.importance
            + " cpu_ms=" + Process.getElapsedCpuTime() + " " + message + "\n";
        try (FileOutputStream out = c.openFileOutput("events.txt", MODE_APPEND)) {
            out.write(line.getBytes(StandardCharsets.UTF_8));
        } catch (IOException e) { android.util.Log.e("LifetimeProbe", "trace", e); }
    }

    private static void process(Context c, String source) {
        if (started) return;
        started = true;
        log(c, "process_entry source=" + source);
        for (ApplicationExitInfo exit : c.getSystemService(ActivityManager.class)
                .getHistoricalProcessExitReasons(c.getPackageName(), 0, 4)) {
            log(c, "exit_info old_pid=" + exit.getPid() + " timestamp=" + exit.getTimestamp()
                + " reason=" + exit.getReason() + " status=" + exit.getStatus()
                + " importance=" + exit.getImportance() + " description=" + exit.getDescription());
        }
    }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        Context c = getApplicationContext();
        process(c, "activity");
        TextView title = new TextView(this);
        title.setText("Smart Resume delivery lab\nRead-only emulator fixture");
        title.setGravity(Gravity.CENTER);
        setContentView(title);
        Intent intent = getIntent();
        if (saved == null && intent.hasExtra("mode")) {
            String mode = intent.getStringExtra("mode");
            String life = UUID.randomUUID().toString();
            long delay = intent.getLongExtra("delay", 0) * 1000;
            long expires = now() + intent.getLongExtra("expiry", 900) * 1000;
            long backup = intent.getLongExtra("backup", 0) * 1000;
            state(c).edit().clear().putString("token", life).putString("mode", mode)
                .putLong("due", now() + delay).putLong("end", expires)
                .putLong("backup", backup).commit();
            log(c, "armed mode=" + mode + " token=" + life + " delay_ms=" + delay + " backup_ms=" + backup);
            if (delay == 0) {
                // Repeated trials control the already-eligible first evaluation.
                // Only the long trial below uses an actual first AlarmManager callback.
                evaluate(c, life, "initial_controlled");
            } else {
                setAlarm(c, life, "initial_alarm", state(c).getLong("due", -1));
            }
        } else {
            String token = state(c).getString("token", "");
            log(c, "foreground_entry token=" + token + phone(c));
            if (state(c).getBoolean("follow", false) && !state(c).getBoolean("done", false)) {
                register(c, token);
            }
        }
    }

    private static void setAlarm(Context c, String token, String source, long due) {
        c.getSystemService(AlarmManager.class).setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP, due, pending(c, token, source));
        wakeups++;
        log(c, "alarm_set source=" + source + " due=" + due + " process_alarm_count=" + wakeups);
    }

    private static PendingIntent pending(Context c, String token, String source) {
        return PendingIntent.getBroadcast(c, 0, new Intent(c, Alarm.class).setAction(source)
            .setData(android.net.Uri.parse("lifetime://evaluation/" + token)).putExtra("token", token),
            PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private static void evaluate(Context c, String token, String source) {
        long entered = now();
        SharedPreferences p = state(c);
        log(c, "evaluate source=" + source + " token=" + token + phone(c)
            + " remaining_ms=" + (p.getLong("end", 0) - entered));
        if (!token.equals(p.getString("token", null)) || p.getBoolean("done", false)
                || entered < p.getLong("due", Long.MAX_VALUE)) {
            log(c, "excluded source=" + source + " reason=stale_done_or_early");
            return;
        }
        if (p.getLong("end", 0) - entered < 300_000) {
            log(c, "excluded source=" + source + " reason=near_end");
            finish(c, token);
            return;
        }
        PowerManager power = c.getSystemService(PowerManager.class);
        KeyguardManager keys = c.getSystemService(KeyguardManager.class);
        boolean interactive = power.isInteractive();
        boolean locked = keys.isKeyguardLocked();
        if (!interactive && locked && Settings.Global.getInt(c.getContentResolver(), "airplane_mode_on", -1) == 0) {
            p.edit().putBoolean("done", true).commit();
            log(c, "would_evaluate_resume source=" + source + " work_ms=" + (now() - entered));
            finish(c, token);
            return;
        }
        log(c, "withheld source=" + source + " reason=phone_state_or_radio");
        String mode = p.getString("mode", "");
        long interval = p.getLong("backup", 0);
        if (source.startsWith("initial")) {
            p.edit().putBoolean("follow", true).commit();
            long close = p.getLong("end", 0) - now() - 300_000;
            MAIN.postDelayed(() -> finish(c, token), Math.max(0, close));
            if (mode.equals("standard")) {
                setAlarm(c, token, "standard_first", now() + interval);
            } else if (!mode.equals("control")) {
                register(c, token);
                schedule(c, token, IDLE, true, 0);
                if (mode.equals("backup")) setAlarm(c, token, "backup", now() + interval);
                if (mode.equals("entry")) schedule(c, token, OPPORTUNITY, false, interval);
                if (mode.startsWith("foreground")) startWatch(c);
            }
        }
        if (source.equals("standard_first") && p.getLong("end", 0) - now() >= interval * 2 + 300_000) {
            setAlarm(c, token, "standard_second", now() + interval * 2);
        }
        if (source.equals("screen_off") && !interactive && !locked) {
            long ticket = cycle;
            MAIN.postDelayed(() -> {
                if (cycle != ticket || now() - entered > 3000) {
                    log(c, "ignored reason=settling_stale_or_sleep");
                } else evaluate(c, token, "settling");
            }, 1000);
        }
    }

    private static void finish(Context c, String token) {
        if (!token.equals(state(c).getString("token", null))) return;
        state(c).edit().putBoolean("done", true).commit();
        c.getSystemService(JobScheduler.class).cancel(IDLE);
        c.getSystemService(JobScheduler.class).cancel(OPPORTUNITY);
        for (String alarm : new String[]{"initial_alarm", "backup", "standard_first", "standard_second"}) {
            c.getSystemService(AlarmManager.class).cancel(pending(c, token, alarm));
        }
        if (receiver != null) {
            c.unregisterReceiver(receiver);
            receiver = null;
            log(c, "receiver_removed");
        }
        c.stopService(new Intent(c, Watch.class));
    }

    private static void register(Context c, String token) {
        if (receiver != null) return;
        receiver = new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) {
                boolean off = Intent.ACTION_SCREEN_OFF.equals(intent.getAction());
                long arrival = now();
                log(c, "screen_delivery off=" + off + " cycle=" + cycle + phone(c));
                if (!off) {
                    cycle++;
                    screenOff = false;
                    return;
                }
                int spent = state(c).getInt("live", 0);
                if (screenOff || spent >= 3 || now() - arrival > 3000) {
                    log(c, "ignored reason=duplicate_limit_or_expired");
                    return;
                }
                screenOff = true;
                state(c).edit().putInt("live", spent + 1).commit();
                evaluate(c, token, "screen_off");
            }
        };
        IntentFilter filter = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        c.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
        log(c, "receiver_registered token=" + token + " live=" + state(c).getInt("live", 0));
    }

    private static void schedule(Context c, String token, int id, boolean idle, long delay) {
        PersistableBundle extras = new PersistableBundle();
        extras.putString("token", token);
        JobInfo.Builder builder = new JobInfo.Builder(id, new ComponentName(c, Idle.class))
            .setExtras(extras).setRequiresDeviceIdle(idle);
        if (!idle) builder.setMinimumLatency(delay);
        JobScheduler scheduler = c.getSystemService(JobScheduler.class);
        int result = scheduler.schedule(builder.build());
        log(c, "job_set id=" + id + " requires_idle=" + idle + " result=" + result
            + " pending_reason=" + scheduler.getPendingJobReason(id));
    }

    private static void startWatch(Context c) {
        try {
            c.startForegroundService(new Intent(c, Watch.class));
            log(c, "fgs_start_requested");
        } catch (RuntimeException e) {
            log(c, "fgs_start_rejected " + e.getClass().getSimpleName() + " " + e.getMessage());
        }
    }

    public static class Alarm extends BroadcastReceiver {
        @Override public void onReceive(Context context, Intent intent) {
            Context c = context.getApplicationContext();
            process(c, intent.getAction());
            evaluate(c, intent.getStringExtra("token"), intent.getAction());
        }
    }

    public static class Idle extends JobService {
        @Override public boolean onStartJob(JobParameters parameters) {
            Context c = getApplicationContext();
            process(c, "job");
            log(c, "job_delivery id=" + parameters.getJobId());
            evaluate(c, parameters.getExtras().getString("token"),
                parameters.getJobId() == IDLE ? "idle_job" : "existing_entry_proxy");
            return false;
        }
        @Override public boolean onStopJob(JobParameters parameters) {
            log(this, "job_stop id=" + parameters.getJobId() + " reason=" + parameters.getStopReason());
            return false;
        }
    }

    public static class Watch extends Service {
        private final Runnable expiration = this::stopSelf;
        @Override public IBinder onBind(Intent intent) { return null; }
        @Override public int onStartCommand(Intent intent, int flags, int startId) {
            NotificationManager notices = getSystemService(NotificationManager.class);
            notices.createNotificationChannel(new NotificationChannel("lab", "Delivery lab", NotificationManager.IMPORTANCE_LOW));
            startForeground(NOTICE, new Notification.Builder(this, "lab")
                .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                .setContentTitle("Smart Resume delivery lab").setOngoing(true).build());
            log(this, "fgs_enter");
            MAIN.removeCallbacks(expiration);
            MAIN.postDelayed(expiration, 90_000);
            return START_NOT_STICKY;
        }
        @Override public void onTimeout(int startId) { stopSelf(); }
        @Override public void onDestroy() {
            MAIN.removeCallbacks(expiration);
            log(this, "fgs_exit");
            super.onDestroy();
        }
    }
}
