// Read-only Android event-delivery fixture. It owns no radio or restoration operations.
package org.goairplane.optimal;

import android.app.*;
import android.app.job.*;
import android.content.*;
import android.hardware.display.DisplayManager;
import android.net.Uri;
import android.os.*;
import android.os.Process;
import android.provider.Settings;
import android.view.Display;
import java.io.*;
import java.util.UUID;

public class Probe extends Activity {
    static final Handler main = new Handler(Looper.getMainLooper());
    static BroadcastReceiver listener;
    static long cycle;
    static long lastOff = -1;
    static int boot(Context c) { return Settings.Global.getInt(c.getContentResolver(), "boot_count", -1); }
    static long now() { return SystemClock.elapsedRealtime(); }
    static SharedPreferences prefs(Context c) { return c.getSharedPreferences("request", MODE_PRIVATE); }
    static String mode(Context c) {
        String pkg = c.getPackageName();
        return pkg.substring(pkg.lastIndexOf('.') + 1);
    }
    static void log(Context c, String event) {
        try (PrintStream out = new PrintStream(c.openFileOutput("events-" + Process.myPid(), MODE_APPEND))) {
            out.println(now() + " up=" + SystemClock.uptimeMillis() + " cpu=" + Process.getElapsedCpuTime()
                + " start=" + Process.getStartElapsedRealtime() + " pid=" + Process.myPid() + " " + event);
        } catch (IOException e) { throw new IllegalStateException(e); }
    }
    static boolean interactive(Context c) { return c.getSystemService(PowerManager.class).isInteractive(); }
    static boolean locked(Context c) { return c.getSystemService(KeyguardManager.class).isKeyguardLocked(); }
    static PendingIntent ticket(Context c, String token, String source) {
        Intent i = new Intent(c, Evaluate.class).setAction(source)
            .setData(Uri.parse("resume-lab://request/" + token));
        return PendingIntent.getBroadcast(c, 0, i, PendingIntent.FLAG_IMMUTABLE);
    }
    static boolean gated(Context c) {return mode(c).equals("gated") || mode(c).equals("coldgate");}
    static void idleJob(Context c, String token,long minimum) {
        PersistableBundle extras = new PersistableBundle();
        extras.putString("token",token);
        JobInfo.Builder job=new JobInfo.Builder(71,new ComponentName(c,Idle.class))
            .setRequiresDeviceIdle(true).setExtras(extras);
        if(minimum>0) job.setMinimumLatency(minimum);
        int result=c.getSystemService(JobScheduler.class).schedule(job.build());
        log(c,"job_set result="+result+" minimum="+minimum);
    }
    static void conditionalDeadline(Context c,long due) {
        SharedPreferences p=prefs(c);
        String token=p.getString("token",null);
        if(token!=null && !p.getBoolean("done",false) && !p.getBoolean("deadline",false) &&
            p.edit().putBoolean("deadline",true).commit()) alarm(c,token,due,"initial");
    }
    static void alarm(Context c, String token, long when, String source) {
        c.getSystemService(AlarmManager.class).setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,
            when, ticket(c, token, source));
        log(c, "alarm_set " + source + " due=" + when);
    }
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        if (state != null) return;
        Context c = getApplicationContext();
        String token = UUID.randomUUID().toString();
        long due = now() + getIntent().getLongExtra("minMs", 300000);
        long end = now() + getIntent().getLongExtra("windowMs", 9000000);
        prefs(c).edit().clear().putString("token", token).putInt("boot", boot(c))
            .putLong("due", due).putLong("end", end).commit();
        log(c, "arm " + mode(c) + " due=" + due + " end=" + end);
        String m = mode(c);
        if (m.equals("control")) return;
        if (gated(c) || m.equals("idleonly")) {
            idleJob(c,token,Math.max(0,due-now()));
            if(m.equals("idleonly")) return;
            if(!interactive(c)) conditionalDeadline(c,due);
        }
        if (m.equals("retained") || m.equals("split") || m.equals("display") || m.equals("gated")) {
            Intent service = new Intent(c, m.equals("split") ? Split.class : Watch.class)
                .putExtra("due",due).putExtra("end",end).putExtra("ticket",ticket(c, token, "live"));
            c.startForegroundService(service);
        } else if (m.equals("early") || m.equals("exempt") || m.equals("coldgate")) {
            listen(c, due, ticket(c,token,"live"));
        }
        if(!gated(c)) alarm(c,token,due,"initial");
    }
    static void listen(Context c, long due, PendingIntent pi) {
        if(listener != null) return;
        listener = new BroadcastReceiver() {
            public void onReceive(Context ctx, Intent i) {
                if(Intent.ACTION_SCREEN_ON.equals(i.getAction())) { cycle++; return; }
                if(lastOff == cycle) return;
                lastOff = cycle;
                opportunity(c,due,pi);
            }
        };
        IntentFilter f = new IntentFilter(Intent.ACTION_SCREEN_OFF);
        f.addAction(Intent.ACTION_SCREEN_ON);
        c.registerReceiver(listener,f,Context.RECEIVER_NOT_EXPORTED);
        log(c,"listening");
    }
    static void opportunity(Context c, long due, PendingIntent pi) {
        long event = now();
        log(c,"event interactive=" + interactive(c) + " locked=" + locked(c));
        if(event < due) {
            if(gated(c) && !interactive(c)) conditionalDeadline(c,due);
            return;
        }
        if(interactive(c)) return;
        if(locked(c)) send(c,pi);
        else {
            long generation = cycle;
            main.postDelayed(() -> {
                if(cycle == generation && now()-event <= 3000 && !interactive(c) && locked(c)) send(c,pi);
            },1000);
        }
    }
    static void send(Context c, PendingIntent pi) {
        try { pi.send(); } catch (PendingIntent.CanceledException ex) { log(c,"ticket_cancelled"); }
    }
    static void unlisten(Context c) {
        if(listener != null) { c.unregisterReceiver(listener); listener = null; }
    }
    public static class Evaluate extends BroadcastReceiver {
        public void onReceive(Context ctx, Intent intent) {
            Context c = ctx.getApplicationContext();
            handle(c,intent.getData().getLastPathSegment(),intent.getAction());
        }
    }
    static void handle(Context c, String token, String source) {
        SharedPreferences p = prefs(c);
        if (!token.equals(p.getString("token", "")) || p.getBoolean("done",false) ||
            p.getInt("boot",-1) != boot(c) || now()<p.getLong("due",Long.MAX_VALUE)) return;
        boolean enough = p.getLong("end",0)-now()>=300000;
        boolean off = Settings.Global.getInt(c.getContentResolver(),"airplane_mode_on",-1)==0;
        log(c,"check " + source + " interactive=" + interactive(c) + " locked=" + locked(c) + " enough=" + enough);
        if (!enough || !off || (!interactive(c) && locked(c))) {
            p.edit().putBoolean("done",true).commit();
            if(enough && off) log(c,"eligible " + source);
            for(String id:new String[]{"initial","next","last"}) {
                PendingIntent pi=ticket(c,token,id);
                c.getSystemService(AlarmManager.class).cancel(pi);
                pi.cancel();
            }
            ticket(c,token,"live").cancel();
            c.getSystemService(JobScheduler.class).cancel(71);
            unlisten(c);
            c.stopService(new Intent(c,Watch.class));
            c.stopService(new Intent(c,Split.class));
            log(c,"cleanup");
        } else if(mode(c).equals("standard")) {
            if(source.equals("initial")) alarm(c,token,now()+900000,"next");
            if(source.equals("next")) alarm(c,token,now()+1800000,"last");
        } else if(mode(c).equals("hybrid") && source.equals("initial")) {
            listen(c,p.getLong("due",0),ticket(c,token,"live"));
            idleJob(c,token,0);
        }
    }
    public static class Idle extends JobService {
        public boolean onStartJob(JobParameters p) {
            handle(this,p.getExtras().getString("token"),"idle");
            return false;
        }
        public boolean onStopJob(JobParameters p) { return false; }
    }
    public static class Watch extends Service {
        DisplayManager.DisplayListener display;
        Runnable expiry = this::stopSelf;
        public IBinder onBind(Intent i) {return null;}
        public int onStartCommand(Intent i,int flags,int id) {
            NotificationManager nm=getSystemService(NotificationManager.class);
            nm.createNotificationChannel(new NotificationChannel("lab","Research",NotificationManager.IMPORTANCE_LOW));
            startForeground(11,new Notification.Builder(this,"lab")
                .setContentTitle("Smart Resume research").setSmallIcon(android.R.drawable.ic_lock_idle_alarm).build());
            PendingIntent pi=i.getParcelableExtra("ticket",PendingIntent.class);
            long due=i.getLongExtra("due",Long.MAX_VALUE);
            if(mode(this).equals("display")) {
                DisplayManager dm=getSystemService(DisplayManager.class);
                display=new DisplayManager.DisplayListener(){
                    public void onDisplayAdded(int id) {}
                    public void onDisplayRemoved(int id) {}
                    public void onDisplayChanged(int id) {
                        if(id!=Display.DEFAULT_DISPLAY) return;
                        Display d=dm.getDisplay(id);
                        if(d!=null && d.getState()==Display.STATE_OFF) opportunity(Watch.this,due,pi);
                        else cycle++;
                    }
                };
                dm.registerDisplayListener(display,main);
            } else listen(getApplicationContext(),due,pi);
            main.postDelayed(expiry,Math.max(0,i.getLongExtra("end",0)-now()-300000));
            log(this,"service_started");
            return START_NOT_STICKY;
        }
        public void onDestroy() {
            if(display!=null) getSystemService(DisplayManager.class).unregisterDisplayListener(display);
            main.removeCallbacks(expiry);
            unlisten(getApplicationContext());
            log(this,"service_stopped");
            super.onDestroy();
        }
    }
    public static class Split extends Watch {}
}
