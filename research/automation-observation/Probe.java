package com.airplane.research.observation;

import android.app.Activity;
import android.app.KeyguardManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.Service;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.BroadcastReceiver;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.SharedPreferences;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Bundle;
import android.os.IBinder;
import android.os.PowerManager;
import android.os.Process;
import android.os.SystemClock;
import android.provider.Settings;
import android.util.Log;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

public final class Probe {
    private static final String TAG = "AirplaneObservationProbe";
    private static final String CONTENT_ENABLED = "contentEnabled";
    private static final String CHANNEL = "observation-probe";
    private static final int CONTENT = 81;
    private static final int IDLE = 82;

    private static void report(String message) {
        Log.i(TAG, "elapsed=" + SystemClock.elapsedRealtime() + " pid=" + Process.myPid() + " " + message);
    }

    private static void observe(Context context, String event) {
        long entered = SystemClock.elapsedRealtime();
        PowerManager power = context.getSystemService(PowerManager.class);
        KeyguardManager lock = context.getSystemService(KeyguardManager.class);
        int state = Settings.Global.getInt(context.getContentResolver(),
                Settings.Global.AIRPLANE_MODE_ON, -1);
        long readAt = SystemClock.elapsedRealtime();
        String sample = "event=" + event + " entry_ms=" + entered + " read_ms=" + readAt
                + " state=" + state + " interactive=" + power.isInteractive()
                + " keyguard=" + lock.isKeyguardLocked() + " doze=" + power.isDeviceIdleMode();
        report(sample);
        if (Lab.installed(context)) Lab.record(context, sample);
    }

    private static JobInfo.Builder content(Context context) {
        return new JobInfo.Builder(CONTENT, new ComponentName(context, Jobs.class))
                .addTriggerContentUri(new JobInfo.TriggerContentUri(
                        Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON), 0))
                .setTriggerContentUpdateDelay(1000)
                .setTriggerContentMaxDelay(5000);
    }

    private static void arm(Context context, String reason) {
        int result = context.getSystemService(JobScheduler.class).schedule(content(context).build());
        report("event=arm reason=" + reason + " result=" + result);
        if (Lab.installed(context)) Lab.record(context, reason + " registration " +
                (result == JobScheduler.RESULT_SUCCESS ? "accepted" : "failed"));
    }

    public static final class Setup extends Activity {
        @Override protected void onCreate(Bundle savedInstanceState) {
            super.onCreate(savedInstanceState);
            TextView label = new TextView(this);
            label.setText("Airplane observation probe");
            setContentView(label);

            Intent intent = getIntent();
            if (intent.hasExtra("content")) {
                boolean enabled = intent.getBooleanExtra("content", false);
                getSharedPreferences(TAG, MODE_PRIVATE).edit().putBoolean(CONTENT_ENABLED, enabled).apply();
                if (enabled) {
                    arm(this, "activity");
                    try {
                        content(this).setPersisted(true).build();
                        report("event=unexpected_persisted_trigger_acceptance");
                    } catch (IllegalArgumentException rejected) {
                        report("event=persisted_trigger_rejected");
                    }
                } else {
                    getSystemService(JobScheduler.class).cancel(CONTENT);
                }
            }
            if (intent.hasExtra("listener")) {
                Intent service = new Intent(this, Listener.class);
                if (intent.getBooleanExtra("listener", false)) {
                    if (Build.VERSION.SDK_INT >= 26) startForegroundService(service);
                    else startService(service);
                } else {
                    stopService(service);
                }
            }
            if (intent.getBooleanExtra("idle", false)) {
                JobInfo job = new JobInfo.Builder(IDLE, new ComponentName(this, Jobs.class))
                        .setRequiresDeviceIdle(true)
                        .setMinimumLatency(5000)
                        .build();
                int result = getSystemService(JobScheduler.class).schedule(job);
                report("event=idle_arm result=" + result);
            }
        }
    }

    public static final class Lab extends Activity {
        private static final long TRIAL_MS = 2L * 60 * 60 * 1000;
        private static final int LOG_LIMIT = 40;
        private TextView status;
        private TextView history;

        private static boolean installed(Context context) {
            return "com.airplane.research.lab".equals(context.getPackageName());
        }

        private static SharedPreferences trial(Context context) {
            return context.getSharedPreferences("observation_trial", MODE_PRIVATE);
        }

        private static int boot(Context context) {
            return Settings.Global.getInt(context.getContentResolver(), Settings.Global.BOOT_COUNT, -1);
        }

        private static boolean active(Context context) {
            SharedPreferences prefs = trial(context);
            int boot = boot(context);
            return boot >= 0 && prefs.getInt("boot", -1) == boot
                    && SystemClock.elapsedRealtime() < prefs.getLong("until", 0L);
        }

        private static void record(Context context, String event) {
            SharedPreferences prefs = trial(context);
            java.text.SimpleDateFormat date = new java.text.SimpleDateFormat(
                    "yyyy-MM-dd HH:mm:ss.SSS Z", java.util.Locale.ROOT);
            String line = date.format(new java.util.Date()) + " | " + event;
            String[] previous = prefs.getString("log", "").split("\n");
            StringBuilder log = new StringBuilder();
            for (int i = Math.max(0, previous.length - LOG_LIMIT + 1); i < previous.length; i++) {
                if (!previous[i].isEmpty()) log.append(previous[i]).append('\n');
            }
            prefs.edit().putString("log", log.append(line).toString()).apply();
        }

        @Override protected void onCreate(Bundle savedInstanceState) {
            super.onCreate(savedInstanceState);
            ScrollView scroll = new ScrollView(this);
            scroll.setFitsSystemWindows(true);
            LinearLayout pane = new LinearLayout(this);
            pane.setOrientation(LinearLayout.VERTICAL);
            int padding = Math.round(20 * getResources().getDisplayMetrics().density);
            pane.setPadding(padding, padding, padding, padding);
            scroll.addView(pane);
            TextView title = new TextView(this);
            title.setText("Go Airplane Observation Lab");
            title.setTextSize(24);
            pane.addView(title);
            TextView description = new TextView(this);
            description.setText("Read-only, content-triggered detection. Arm the trial, then change airplane mode in Android Quick Settings. The lab cannot switch radios, change schedules, or start a service.");
            pane.addView(description);
            status = new TextView(this);
            pane.addView(status);
            action(pane, "Arm a new two-hour trial", () -> {
                if (boot(this) < 0) {
                    record(this, "Android boot count unavailable. Trial not armed.");
                } else {
                    trial(this).edit().putInt("boot", boot(this))
                            .putLong("until", SystemClock.elapsedRealtime() + TRIAL_MS)
                            .remove("log").apply();
                    observe(this, "arm_baseline");
                    arm(this, "initial");
                }
                refresh();
            });
            action(pane, "Stop trial", () -> {
                trial(this).edit().remove("until").apply();
                getSystemService(JobScheduler.class).cancel(CONTENT);
                record(this, "Stopped");
                refresh();
            });
            action(pane, "Refresh log", this::refresh);
            action(pane, "Copy log", () -> getSystemService(ClipboardManager.class)
                    .setPrimaryClip(ClipData.newPlainText("Observation log", trial(this).getString("log", ""))));
            history = new TextView(this);
            history.setTextIsSelectable(true);
            pane.addView(history);
            setContentView(scroll);
        }

        private void action(LinearLayout pane, String label, Runnable operation) {
            Button button = new Button(this);
            button.setText(label);
            button.setOnClickListener(view -> operation.run());
            pane.addView(button);
        }

        @Override protected void onResume() {
            super.onResume();
            refresh();
        }

        private void refresh() {
            JobScheduler scheduler = getSystemService(JobScheduler.class);
            boolean active = active(this);
            if (!active) scheduler.cancel(CONTENT);
            String label = active && scheduler.getPendingJob(CONTENT) != null
                    ? "Content-only trial armed" : "Trial inactive";
            String log = trial(this).getString("log", "");
            String[] lines = log.split("\n");
            for (int i = lines.length - 1; i >= 0; i--) {
                if (lines[i].contains("event=content_job")) {
                    label += "\nLatest callback at " + lines[i].substring(0, lines[i].indexOf(" | "));
                    break;
                }
            }
            status.setText(label);
            history.setText(log);
        }
    }

    public static final class Jobs extends JobService {
        @Override public boolean onStartJob(JobParameters params) {
            if (params.getJobId() == IDLE) {
                observe(this, "idle_job");
                return false;
            }
            if (Lab.installed(this) && !Lab.active(this)) {
                Lab.record(this, "Trial expired before delivery. No setting read or rearm.");
                return false;
            }
            observe(this, "content_job");
            report("event=content_uris uris=" + java.util.Arrays.toString(params.getTriggeredContentUris()));
            if (Lab.installed(this) || getSharedPreferences(TAG, MODE_PRIVATE).getBoolean(CONTENT_ENABLED, false)) {
                // Process first, then replace the running job under the same ID as documented.
                arm(this, "callback");
            }
            return false;
        }

        @Override public boolean onStopJob(JobParameters params) {
            report("event=job_stop id=" + params.getJobId());
            return false;
        }
    }

    public static final class Boot extends BroadcastReceiver {
        @Override public void onReceive(Context context, Intent intent) {
            if (Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())
                    && context.getSharedPreferences(TAG, Context.MODE_PRIVATE)
                            .getBoolean(CONTENT_ENABLED, false)) {
                arm(context, "boot");
            }
        }
    }

    public static final class Listener extends Service {
        private final BroadcastReceiver receiver = new BroadcastReceiver() {
            @Override public void onReceive(Context context, Intent intent) {
                observe(context, "broadcast");
            }
        };

        @Override public void onCreate() {
            super.onCreate();
            Notification.Builder notification;
            if (Build.VERSION.SDK_INT >= 26) {
                getSystemService(NotificationManager.class).createNotificationChannel(
                        new NotificationChannel(CHANNEL, "Observation probe", NotificationManager.IMPORTANCE_LOW));
                notification = new Notification.Builder(this, CHANNEL);
            } else {
                notification = new Notification.Builder(this);
            }
            startForeground(1, notification.setSmallIcon(android.R.drawable.ic_menu_compass)
                    .setContentTitle("Observation probe").build());
            IntentFilter filter = new IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED);
            if (Build.VERSION.SDK_INT >= 33) registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED);
            else registerReceiver(receiver, filter);
            report("event=listener_start");
        }

        @Override public int onStartCommand(Intent intent, int flags, int startId) {
            return START_NOT_STICKY;
        }

        @Override public void onDestroy() {
            unregisterReceiver(receiver);
            report("event=listener_stop");
            super.onDestroy();
        }

        @Override public IBinder onBind(Intent intent) {
            return null;
        }
    }
}
