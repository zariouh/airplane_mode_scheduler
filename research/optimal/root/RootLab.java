// Disposable read-only root-service client. The immutable ticket cannot switch any setting.
package org.goairplane.rootlab;

import android.app.*;
import android.hardware.display.DisplayManager;
import android.view.Display;
import android.content.*;
import android.net.Uri;
import android.os.*;
import android.os.Process;
import android.provider.Settings;
import android.util.Log;
import com.topjohnwu.superuser.ipc.RootService;
import com.topjohnwu.superuser.Shell;
import java.util.UUID;

public class RootLab extends Activity {
    static final String TAG = "RESUME_ROOT_LAB";
    static void record(String event) {
        Log.i(TAG, SystemClock.elapsedRealtime()+" up="+SystemClock.uptimeMillis()+" pid="+Process.myPid()+
            " uid="+Process.myUid()+" cpu="+Process.getElapsedCpuTime()+" "+event);
    }
    static int boot(Context c) { return Settings.Global.getInt(c.getContentResolver(),"boot_count",-1); }
    static long revision(Context c) {
        try {return c.getPackageManager().getPackageInfo(c.getPackageName(),0).lastUpdateTime;}
        catch(android.content.pm.PackageManager.NameNotFoundException absent){return -1;}
    }
    final ServiceConnection connection = new ServiceConnection() {
        public void onServiceConnected(ComponentName n, IBinder b) { record("client_connected"); }
        public void onServiceDisconnected(ComponentName n) { record("client_disconnected"); }
    };
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        if(saved != null) return;
        if (getIntent().getBooleanExtra("cancel",false)) {
            android.content.SharedPreferences state=getSharedPreferences("lab",0);
            String old=state.getString("token",null);
            state.edit().remove("token").commit();
            if(old!=null){
                Intent previous=new Intent(this,Result.class).setData(Uri.parse("lab://lock/"+old));
                PendingIntent pi=PendingIntent.getBroadcast(this,0,previous,PendingIntent.FLAG_NO_CREATE|PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_ONE_SHOT);
                if(pi!=null) pi.cancel();
            }
            RootService.stopOrTask(new Intent(this,Watch.class).addCategory(RootService.CATEGORY_DAEMON_MODE));
            record("cancel_requested");return;
        }
        String generation = UUID.randomUUID().toString();
        long now=SystemClock.elapsedRealtime();
        boolean longTrial=getIntent().getBooleanExtra("longTrial",false);
        long expires = now+(longTrial ? 36*60000L : 90000L);
        long earliest=now+(longTrial ? 300000L : 0L);
        getSharedPreferences("lab",0).edit().putString("token",generation).putLong("end",expires)
            .putLong("earliest",earliest).putLong("revision",revision(this)).putInt("boot",boot(this)).commit();
        Intent callback = new Intent(this, Result.class).setData(Uri.parse("lab://lock/"+generation));
        PendingIntent ticket=PendingIntent.getBroadcast(this,0,callback,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_ONE_SHOT);
        Intent request=new Intent(this, Watch.class).putExtra("ticket",ticket).putExtra("end",expires).putExtra("earliest",earliest).putExtra("revision",revision(this))
            .putExtra("observeOnly",getIntent().getBooleanExtra("observeOnly",false));
        if(!"bound".equals(getIntent().getStringExtra("mode"))) request.addCategory(RootService.CATEGORY_DAEMON_MODE);
        // For the debug-shell-assisted trial the laboratory host launches the pinned
        // upstream bootstrap independently. Never run a command supplied by an app.
        if(getIntent().getBooleanExtra("host", false)) {
            Shell.Task launch=RootService.bindOrTask(request,Runnable::run,connection);
            record("client_awaiting_host requested="+(launch != null));
        } else {
            RootService.bind(request,connection);
            Shell.getShell(shell -> record("client_libsu_root="+shell.isRoot()));
        }
    }
    public static class Result extends BroadcastReceiver {
        public void onReceive(Context c,Intent i) {
            android.content.SharedPreferences p=c.getSharedPreferences("lab",0);
            boolean current=i.getData()!=null && i.getData().getLastPathSegment().equals(p.getString("token",null))
                && SystemClock.elapsedRealtime()>=p.getLong("earliest",Long.MAX_VALUE) && revision(c)>=0 && revision(c)==p.getLong("revision",-1) && p.getInt("boot",-1)==boot(c) && SystemClock.elapsedRealtime()<p.getLong("end",0);
            boolean rest=!c.getSystemService(PowerManager.class).isInteractive() && c.getSystemService(KeyguardManager.class).isKeyguardLocked();
            record("private_ticket_received current="+current+" resting="+rest);
            if(current && rest) p.edit().remove("token").commit();
        }
    }
    public static class Watch extends RootService {
        final Handler handler=new Handler(Looper.getMainLooper());
        KeyguardManager.KeyguardLockedStateListener lock;
        BroadcastReceiver screen;
        DisplayManager.DisplayListener display;
        PendingIntent target;
        long expires, earliest, packageRevision;
        boolean observeOnly;
        @Override public IBinder onBind(Intent i) {
            target=i.getParcelableExtra("ticket", PendingIntent.class);
            expires=Math.min(i.getLongExtra("end",0), SystemClock.elapsedRealtime()+36*60000L);
            earliest=i.getLongExtra("earliest",Long.MAX_VALUE);
            packageRevision=i.getLongExtra("revision",-1);
            observeOnly=i.getBooleanExtra("observeOnly",false);
            if (target==null || !target.isImmutable() || !getPackageName().equals(target.getCreatorPackage())
                    || target.getCreatorUid()!=getApplicationInfo().uid || expires<=SystemClock.elapsedRealtime()) {
                record("invalid_ticket"); stopSelf(); return null;
            }
            record("root_bound expiry="+expires);
            handler.postDelayed(this::stopSelf,expires-SystemClock.elapsedRealtime());
            try {
                lock=value -> opportunity("keyguard",value);
                getSystemService(KeyguardManager.class).addKeyguardLockedStateListener(handler::post,lock);
                record("keyguard_subscribed");
            } catch(RuntimeException e) { lock=null;record("keyguard_unavailable "+e); }
            try {
                screen=new BroadcastReceiver(){public void onReceive(Context c,Intent intent){opportunity("screen",true);}};
                registerReceiver(screen,new IntentFilter(Intent.ACTION_SCREEN_OFF),Context.RECEIVER_NOT_EXPORTED);
                record("screen_subscribed");
            } catch(RuntimeException e) { screen=null;record("screen_unavailable "+e); }
            try {
                DisplayManager dm=getSystemService(DisplayManager.class);
                display=new DisplayManager.DisplayListener(){
                    public void onDisplayAdded(int id) {}
                    public void onDisplayRemoved(int id) {}
                    public void onDisplayChanged(int id) {
                        if(id!=Display.DEFAULT_DISPLAY) return;
                        Display d=dm.getDisplay(id);
                        opportunity("display",d!=null && d.getState()==Display.STATE_OFF);
                    }
                };
                dm.registerDisplayListener(display,handler);
                record("display_subscribed");
            } catch(RuntimeException e) {display=null;record("display_unavailable "+e);}
            // One diagnostic sample per binding, never an authorization path.
            if(expires-SystemClock.elapsedRealtime()<=90000) handler.postDelayed(()->opportunity("diagnostic_sample",false),10000);
            return new Binder();
        }
        void opportunity(String source,boolean signaled) {
            try {
                boolean interactive=getSystemService(PowerManager.class).isInteractive();
                boolean locked=getSystemService(KeyguardManager.class).isKeyguardLocked();
                record(source+" signal="+signaled+" interactive="+interactive+" keyguard="+locked);
                if(SystemClock.elapsedRealtime()>=expires) {stopSelf();return;}
                if(signaled && SystemClock.elapsedRealtime()>=earliest && !interactive && locked && target!=null){
                    int flags=getPackageManager().getApplicationInfo(getPackageName(),0).flags;
                    if((flags & android.content.pm.ApplicationInfo.FLAG_STOPPED)!=0){record("app_stopped");stopSelf();return;}
                    if(packageRevision<0 || revision(this)!=packageRevision){record("package_changed");stopSelf();return;}
                    if(observeOnly){record("observe_only_resting_package_unstopped");stopSelf();return;}
                    target.send(); target=null;record("immutable_ticket_sent");stopSelf();
                }
            } catch(Exception e){record("event_failed "+e);stopSelf();}
        }
        @Override public void onDestroy() {
            handler.removeCallbacksAndMessages(null);
            if(lock!=null) getSystemService(KeyguardManager.class).removeKeyguardLockedStateListener(lock);
            if(screen!=null) unregisterReceiver(screen);
            if(display!=null) getSystemService(DisplayManager.class).unregisterDisplayListener(display);
            record("root_destroyed");
        }
    }
}
