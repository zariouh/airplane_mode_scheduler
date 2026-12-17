// Disposable userdebug images only. No switching port. No app-accessible command transport.
package org.goairplane.rootlab;

import android.app.*;
import android.app.job.*;
import android.content.*;
import android.database.ContentObserver;
import android.hardware.display.DisplayManager;
import android.net.Uri;
import android.os.*;
import android.os.Process;
import android.provider.Settings;
import android.util.Log;
import android.view.Display;
import com.topjohnwu.superuser.ipc.RootService;
import java.io.File;
import java.util.UUID;

public class RootLab extends Activity {
    static long now() { return SystemClock.elapsedRealtime(); }
    static void mark(String text) {
        Log.i("PHASE9", now()+" up="+SystemClock.uptimeMillis()+" pid="+Process.myPid()+
            " uid="+Process.myUid()+" cpu="+Process.getElapsedCpuTime()+" "+text);
    }
    static long revision(Context c) throws Exception {
        return c.getPackageManager().getPackageInfo(c.getPackageName(),0).lastUpdateTime;
    }
    static int boot(Context c) {return Settings.Global.getInt(c.getContentResolver(),"boot_count",-1);}
    static int setting(Context c) {
        try { return Settings.Global.getInt(c.getContentResolver(),Settings.Global.AIRPLANE_MODE_ON,-1); }
        catch(RuntimeException e){mark("read_error "+e.getClass().getSimpleName());return -1;}
    }
    // Only a fixed, empty app-created file for this random capability.
    // No directory watch or arbitrary path. Only the app creates or deletes it.
    static File marker(Context c, String id) {
        String name = UUID.fromString(id).toString();
        return new File(c.getApplicationInfo().dataDir, "files/phase9-"+name);
    }
    static Uri uri(){return Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON);}
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        if(saved!=null){finish();return;}
        String id=UUID.randomUUID().toString();
        String mode=getIntent().getStringExtra("mode");
        if("cold".equals(mode)){
            PersistableBundle data=new PersistableBundle();
            data.putString("arm",getIntent().getStringExtra("arm"));
            data.putBoolean("real",getIntent().getBooleanExtra("real",false));
            JobInfo job=new JobInfo.Builder(710,new ComponentName(this,Cold.class))
                .addTriggerContentUri(new JobInfo.TriggerContentUri(uri(),0))
                .setTriggerContentUpdateDelay(1000).setTriggerContentMaxDelay(5000).setExtras(data).build();
            mark("cold_armed result="+getSystemService(JobScheduler.class).schedule(job));
            finish();return;
        }
        if("cancel".equals(mode)){
            invalidate(this);
            finish();return;
        }
        boolean radio=getIntent().getBooleanExtra("radio",false);
        boolean early=getIntent().getBooleanExtra("early",false);
        boolean extended=getIntent().getBooleanExtra("extended",false);
        long start=now(), end=start+(extended?96*60000L:65000L), min=start+(early?(getIntent().getBooleanExtra("real",false)?300000:15000):0);
        boolean guarded=getIntent().getBooleanExtra("identified",false);
        if(early && getIntent().getBooleanExtra("real",false))end=min+180000L;
        mark("start mode="+mode+" radio="+radio+" min="+min+" end="+end);
        try {
            if(guarded){
                getFilesDir();
                if(!marker(this,id).createNewFile())throw new IllegalStateException();
            }
            getSharedPreferences("lab",0).edit().putBoolean("guarded",guarded).putString("id",id).putLong("end",end)
                .putLong("min",min).putLong("revision",revision(this)).putInt("boot",boot(this)).commit();
            PendingIntent pi=PendingIntent.getBroadcast(this,0,new Intent(this,Result.class)
                .setData(Uri.parse("lab://"+(radio?"off":"lock")+"/"+id)),
                PendingIntent.FLAG_ONE_SHOT|PendingIntent.FLAG_IMMUTABLE);
            if(radio){
                JobInfo job=new JobInfo.Builder(710,new ComponentName(this,Change.class))
                    .addTriggerContentUri(new JobInfo.TriggerContentUri(uri(),0))
                    .setTriggerContentUpdateDelay(1000).setTriggerContentMaxDelay(5000).build();
                mark("job="+getSystemService(JobScheduler.class).schedule(job));
            }
            if(early){
                AlarmManager am=getSystemService(AlarmManager.class);
                if("exact".equals(mode)) am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,min,pi);
                else am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,min,pi);
                mark("alarm_registered");
            } else if("service".equals(mode)){
                startForegroundService(new Intent(this,Control.class).putExtra("ticket",pi)
                    .putExtra("end",end).putExtra("revision",revision(this)));
            } else if(!"none".equals(mode)) {
                sendBroadcast(new Intent(this,Anchor.class).putExtra("ticket",pi).putExtra("end",end)
                    .putExtra("revision",revision(this)).putExtra("radio",radio).putExtra("public","public".equals(mode))
                    .putExtra("guarded",guarded).putExtra("identity",guarded?id:(String)null)
                    .putExtra("broadcast",getIntent().getBooleanExtra("broadcast",false)));
            }
        } catch(Exception e){mark("setup_error "+e.getClass().getSimpleName());}
        finish();
    }
    static void invalidate(Context c){
        SharedPreferences p=c.getSharedPreferences("lab",0);
        String old=p.getString("id",null);
        if(old==null)return;
        p.edit().remove("id").commit();
        if(p.getBoolean("guarded",false))mark("removed_marker="+marker(c,old).delete());
        for(String name:new String[]{"lock","wait"}){
            PendingIntent pi=PendingIntent.getBroadcast(c,0,new Intent(c,Result.class)
                .setData(Uri.parse("lab://"+name+"/"+old)),
                PendingIntent.FLAG_NO_CREATE|PendingIntent.FLAG_ONE_SHOT|PendingIntent.FLAG_IMMUTABLE);
            if(pi!=null){
                if(name.equals("wait"))c.getSystemService(AlarmManager.class).cancel(pi);
                pi.cancel();
            }
        }
        c.sendBroadcast(new Intent(c,Anchor.class).putExtra("cancel",old));
        mark("invalidated");
    }
    public static class Cold extends JobService {
        public boolean onStartJob(JobParameters params) {
            if(setting(this)!=0){mark("unchanged");return false;}
            String mode=params.getExtras().getString("arm");
            String id=UUID.randomUUID().toString();
            long start=now(), min=start+(params.getExtras().getBoolean("real")?300000L:16000L), end=min+60000;
            mark("cold_off arm="+mode+" min="+min);
            try{
                getSharedPreferences("lab",0).edit().putString("id",id).putLong("end",end)
                    .putLong("min",min).putLong("revision",revision(this)).putInt("boot",boot(this)).commit();
                PendingIntent alarm=PendingIntent.getBroadcast(this,0,new Intent(this,Result.class)
                    .setData(Uri.parse("lab://wait/"+id)),PendingIntent.FLAG_ONE_SHOT|PendingIntent.FLAG_IMMUTABLE);
                getSystemService(AlarmManager.class).setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,min,alarm);
                mark("independent_alarm");
                PendingIntent pi=PendingIntent.getBroadcast(this,0,new Intent(this,Result.class)
                    .setData(Uri.parse("lab://lock/"+id)),PendingIntent.FLAG_ONE_SHOT|PendingIntent.FLAG_IMMUTABLE);
                boolean service="service".equals(mode);
                Intent i=new Intent(this,service?Control.class:Anchor.class).putExtra("ticket",pi)
                    .putExtra("end",end).putExtra("revision",revision(this)).putExtra("min",min).putExtra("identity",id);
                if(service)startForegroundService(i);else sendBroadcast(i);
            }catch(Exception ex){mark("admission_error "+ex.getClass().getSimpleName());}
            return false;
        }
        public boolean onStopJob(JobParameters p){return false;}
    }
    public static class Change extends JobService {
        public boolean onStartJob(JobParameters p){mark("job_delivery setting="+setting(this));return false;}
        public boolean onStopJob(JobParameters p){return false;}
    }
    public static class Result extends BroadcastReceiver {
        public void onReceive(Context c, Intent i) {
            SharedPreferences p=c.getSharedPreferences("lab",0);
            try {
                boolean valid=i.getData().getLastPathSegment().equals(p.getString("id",null))
                    && now()>=p.getLong("min",Long.MAX_VALUE) && now()<p.getLong("end",0)
                    && boot(c)>=0 && boot(c)==p.getInt("boot",-1) && revision(c)==p.getLong("revision",-1);
                boolean rest=!c.getSystemService(PowerManager.class).isInteractive() &&
                    c.getSystemService(KeyguardManager.class).isKeyguardLocked();
                boolean ok=valid && setting(c)==0 && (rest || "off".equals(i.getData().getHost()));
                mark("receipt valid="+valid+" rest="+rest+" accepted="+ok+" source="+i.getData().getHost());
                if(ok) invalidate(c);
            }catch(Exception e){mark("rejected");}
        }
    }
    public static class Anchor extends BroadcastReceiver {
        static String active;
        static final ServiceConnection connection=new ServiceConnection(){
            public void onServiceConnected(ComponentName n, IBinder b){mark("connected");}
            public void onServiceDisconnected(ComponentName n){mark("disconnected");}
        };
        public void onReceive(Context c,Intent i){
            String cancel=i.getStringExtra("cancel");
            if(cancel!=null){
                if(cancel.equals(active)){
                    active=null;
                    try{RootService.unbind(connection);mark("unbound");}catch(RuntimeException ignored){mark("already_unbound");}
                }
                return;
            }
            Context app=c.getApplicationContext();
            if(i.getBooleanExtra("public",false)){
                new Probe(app).begin(i);
            }else{
                // The disposable host runs only the pinned libsu bootstrap. No daemon category.
                active=i.getStringExtra("identity");
                RootService.bindOrTask(i.setComponent(new ComponentName(app,Watch.class)),Runnable::run,connection);
                mark("await_bootstrap");
            }
        }
    }
    // Matched control for the current foreground listener, with the same
    // private, read-only return path as the root and cached variants.
    public static class Control extends Service {
        Probe probe;
        public IBinder onBind(Intent i){return null;}
        public int onStartCommand(Intent i,int flags,int id){
            getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel("lab","Lock research",NotificationManager.IMPORTANCE_LOW));
            startForeground(1,new Notification.Builder(this,"lab").setSmallIcon(android.R.drawable.ic_lock_idle_lock)
                .setContentTitle("Read-only lock research").build());
            if(probe==null){probe=new Probe(this);probe.begin(i);}
            return START_NOT_STICKY;
        }
        public void onDestroy(){if(probe!=null)probe.close();mark("destroyed");}
    }
    public static class Watch extends RootService {
        Probe probe;
        public IBinder onBind(Intent i){
            if(probe!=null) return null;
            probe=new Probe(this);
            probe.begin(i);
            return new Binder();
        }
        public void onDestroy(){if(probe!=null)probe.close();mark("destroyed");}
    }
    static final class Probe implements DisplayManager.DisplayListener {
        final Context c;
        final Handler h=new Handler(Looper.getMainLooper());
        final ContentObserver change=new ContentObserver(h){
            public void onChange(boolean self){check("content");}
        };
        final KeyguardManager.KeyguardLockedStateListener key=locked->check("keyguard");
        PendingIntent pi;
        long deadline,version,minimum;
        boolean radio,closed,broadcast;
        File grantFile;
        FileObserver revoke;
        Probe(Context c){this.c=c;}
        final BroadcastReceiver off=new BroadcastReceiver(){
            public void onReceive(Context ctx,Intent intent){check(broadcast?"airplane":"screen_off");}
        };
        void begin(Intent i){
            pi=i.getParcelableExtra("ticket",PendingIntent.class);
            minimum=i.getLongExtra("min",0);
            deadline=i.getLongExtra("end",0);
            version=i.getLongExtra("revision",-1);
            broadcast=i.getBooleanExtra("broadcast",false);
            radio=i.getBooleanExtra("radio",false);
            if(pi==null || !pi.isImmutable() || !c.getPackageName().equals(pi.getCreatorPackage())
                || c.getApplicationInfo().uid!=pi.getCreatorUid() || deadline<=now() || deadline>now()+96*60000L){
                mark("invalid");close();return;
            }
            h.postDelayed(this::close,deadline-now());
            try{
                if(i.getBooleanExtra("guarded",false)){
                    grantFile=marker(c,i.getStringExtra("identity"));
                    revoke=new FileObserver(grantFile,FileObserver.DELETE_SELF|FileObserver.MOVE_SELF){
                        public void onEvent(int event,String ignored){
                            h.post(()->{if(!closed){mark("marker_revoked");close();}});
                        }
                    };
                    revoke.startWatching();
                    if(!grantFile.isFile()){mark("no_marker");close();return;}
                }
                if(broadcast)c.registerReceiver(off,new IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED), Context.RECEIVER_EXPORTED);
                else if(radio)c.getContentResolver().registerContentObserver(uri(),false,change);
                else if(c instanceof Control)c.registerReceiver(off,new IntentFilter(Intent.ACTION_SCREEN_OFF), Context.RECEIVER_NOT_EXPORTED);
                else{
                    c.getSystemService(DisplayManager.class).registerDisplayListener(this,h);
                    if(Process.myUid()==0)c.getSystemService(KeyguardManager.class).addKeyguardLockedStateListener(h::post,key);
                }
                mark("ready radio="+radio);
                check("initial");
            }catch(RuntimeException e){mark("subscription_error "+e.getClass().getSimpleName()+" "+e.getMessage());close();}
        }
        public void onDisplayAdded(int id){}
        public void onDisplayRemoved(int id){}
        public void onDisplayChanged(int id){if(id==Display.DEFAULT_DISPLAY)check("display");}
        void check(String src){
            if(closed)return;
            try{
                if(now()>=deadline || (grantFile!=null && !grantFile.isFile())){close();return;}
                boolean interactive=c.getSystemService(PowerManager.class).isInteractive();
                boolean locked=c.getSystemService(KeyguardManager.class).isKeyguardLocked();
                int value=radio?setting(c):-1;
                mark("edge="+src+" interactive="+interactive+" locked="+locked+" setting="+value);
                if(now()<minimum){mark("before_min");return;}
                if(!radio && !interactive && !locked && (src.equals("display") || src.equals("screen_off")) && Process.myUid()!=0){
                    h.removeCallbacks(settle);h.postDelayed(settle,1000);
                }
                if(radio?value!=0:interactive||!locked)return;
                if(version==revision(c) && now()<deadline &&
                    (c.getPackageManager().getApplicationInfo(c.getPackageName(),0).flags &
                    android.content.pm.ApplicationInfo.FLAG_STOPPED)==0) {
                    pi.send();mark("sent");
                }
                close();
            }catch(Exception e){mark("failed "+e.getClass().getSimpleName());close();}
        }
        final Runnable settle=()->check("settle");
        void close(){
            if(closed)return;
            closed=true;h.removeCallbacksAndMessages(null);
            try{
                if(revoke!=null)revoke.stopWatching();
                if(broadcast)c.unregisterReceiver(off);
                else if(radio)c.getContentResolver().unregisterContentObserver(change);
                else if(c instanceof Control)c.unregisterReceiver(off);
                else{
                    c.getSystemService(DisplayManager.class).unregisterDisplayListener(this);
                    if(Process.myUid()==0)c.getSystemService(KeyguardManager.class).removeKeyguardLockedStateListener(key);
                }
            }finally{
                mark("closed");
                if(c instanceof Watch)((Watch)c).stopSelf();
                if(c instanceof Control)((Control)c).stopSelf();
            }
        }
    }
}
