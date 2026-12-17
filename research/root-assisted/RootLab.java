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
    static Uri uri(){return Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON);}
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        if(saved!=null){finish();return;}
        String id=UUID.randomUUID().toString();
        String mode=getIntent().getStringExtra("mode");
        boolean radio=getIntent().getBooleanExtra("radio",false);
        boolean early=getIntent().getBooleanExtra("early",false);
        long start=now(), end=start+65000, min=start+(early?15000:0);
        mark("start mode="+mode+" radio="+radio+" min="+min+" end="+end);
        try {
            getSharedPreferences("lab",0).edit().putString("id",id).putLong("end",end)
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
            } else if(!"none".equals(mode)) {
                sendBroadcast(new Intent(this,Anchor.class).putExtra("ticket",pi).putExtra("end",end)
                    .putExtra("revision",revision(this)).putExtra("radio",radio).putExtra("public","public".equals(mode)));
            }
        } catch(Exception e){mark("setup_error "+e.getClass().getSimpleName());}
        finish();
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
                mark("receipt valid="+valid+" rest="+rest+" accepted="+ok);
                if(ok) p.edit().remove("id").commit();
            }catch(Exception e){mark("rejected");}
        }
    }
    public static class Anchor extends BroadcastReceiver {
        static final Handler main=new Handler(Looper.getMainLooper());
        static final ServiceConnection connection=new ServiceConnection(){
            public void onServiceConnected(ComponentName n, IBinder b){mark("connected");}
            public void onServiceDisconnected(ComponentName n){mark("disconnected");}
        };
        public void onReceive(Context c,Intent i){
            Context app=c.getApplicationContext();
            if(i.getBooleanExtra("public",false)){
                new Probe(app).begin(i);
            }else{
                // The disposable host runs only the pinned libsu bootstrap. No daemon category.
                RootService.bindOrTask(i.setComponent(new ComponentName(app,Watch.class)),Runnable::run,connection);
                mark("await_bootstrap");
            }
        }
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
        long deadline,version;
        boolean radio,closed;
        Probe(Context c){this.c=c;}
        void begin(Intent i){
            pi=i.getParcelableExtra("ticket",PendingIntent.class);
            deadline=i.getLongExtra("end",0);
            version=i.getLongExtra("revision",-1);
            radio=i.getBooleanExtra("radio",false);
            if(pi==null || !pi.isImmutable() || !c.getPackageName().equals(pi.getCreatorPackage())
                || c.getApplicationInfo().uid!=pi.getCreatorUid() || deadline<=now() || deadline>now()+65000){
                mark("invalid");close();return;
            }
            h.postDelayed(this::close,deadline-now());
            try{
                if(radio)c.getContentResolver().registerContentObserver(uri(),false,change);
                else{
                    c.getSystemService(DisplayManager.class).registerDisplayListener(this,h);
                    if(Process.myUid()==0)c.getSystemService(KeyguardManager.class).addKeyguardLockedStateListener(h::post,key);
                }
                mark("ready radio="+radio);
                check("initial");
            }catch(RuntimeException e){mark("subscription_error "+e.getClass().getSimpleName());close();}
        }
        public void onDisplayAdded(int id){}
        public void onDisplayRemoved(int id){}
        public void onDisplayChanged(int id){if(id==Display.DEFAULT_DISPLAY)check("display");}
        void check(String src){
            if(closed)return;
            try{
                if(now()>=deadline){close();return;}
                boolean interactive=c.getSystemService(PowerManager.class).isInteractive();
                boolean locked=c.getSystemService(KeyguardManager.class).isKeyguardLocked();
                int value=radio?setting(c):-1;
                mark("edge="+src+" interactive="+interactive+" locked="+locked+" setting="+value);
                if(!radio && !interactive && !locked && src.equals("display") && Process.myUid()!=0){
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
                if(radio)c.getContentResolver().unregisterContentObserver(change);
                else{
                    c.getSystemService(DisplayManager.class).unregisterDisplayListener(this);
                    if(Process.myUid()==0)c.getSystemService(KeyguardManager.class).removeKeyguardLockedStateListener(key);
                }
            }finally{
                mark("closed");
                if(c instanceof Watch)((Watch)c).stopSelf();
            }
        }
    }
}
