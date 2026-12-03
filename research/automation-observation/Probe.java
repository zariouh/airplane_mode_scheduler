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
        report("event=" + event + " entry_ms=" + entered + " read_ms=" + readAt + " state=" + state + " interactive=" + power.isInteractive()
                + " keyguard=" + lock.isKeyguardLocked() + " doze=" + power.isDeviceIdleMode());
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

    public static final class Jobs extends JobService {
        @Override public boolean onStartJob(JobParameters params) {
            if (params.getJobId() == IDLE) {
                observe(this, "idle_job");
                return false;
            }
            observe(this, "content_job");
            report("event=content_uris uris=" + java.util.Arrays.toString(params.getTriggeredContentUris()));
            if (getSharedPreferences(TAG, MODE_PRIVATE).getBoolean(CONTENT_ENABLED, false)) {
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
