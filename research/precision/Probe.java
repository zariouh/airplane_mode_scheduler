package org.goairplane.precision;

import android.app.*;
import android.content.*;
import android.os.*;
import android.util.Log;

// Disposable timing fixture. No switching permission or command interface.
public final class Probe extends Activity {
    static long now(){return SystemClock.elapsedRealtime();}
    static void mark(String data){
        Log.i("Precision",data+" pid="+android.os.Process.myPid()+
            " cpu="+android.os.Process.getElapsedCpuTime()+" uptime="+SystemClock.uptimeMillis());
    }
    public void onCreate(Bundle b){
        super.onCreate(b);
        if(b!=null){finish();return;}
        String mode=getIntent().getStringExtra("mode");
        int count=getIntent().getIntExtra("count",1);
        long first=now()+300000;
        long end=first+(count-1)*310000L+getIntent().getIntExtra("gap",5)*60000L;
        AlarmManager am=getSystemService(AlarmManager.class);
        if(!am.canScheduleExactAlarms())throw new IllegalStateException();
        // Register an ordinary exact RTC transition first and keep its identity independent.
        long rtc=System.currentTimeMillis()+end-now();
        am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,rtc,ticket(0,end,end));
        for(int i=1;i<=count;i++){
            long due=first+(i-1)*310000L;
            PendingIntent p=ticket(i,due,end);
            int clock=AlarmManager.ELAPSED_REALTIME_WAKEUP;
            if("exact".equals(mode))am.setExactAndAllowWhileIdle(clock,due,p);
            else if("plain".equals(mode))am.setExact(clock,due,p);
            else am.setAndAllowWhileIdle(clock,due,p);
        }
        mark("armed mode="+mode+" first="+first+" off="+end+" rtc="+rtc+" count="+count);
        finish();
    }
    PendingIntent ticket(int id,long due,long end){
        return PendingIntent.getBroadcast(this,id,new Intent(this,Tick.class)
           .putExtra("id",id).putExtra("due",due).putExtra("end",end),PendingIntent.FLAG_IMMUTABLE);
    }
    public static final class Tick extends BroadcastReceiver {
        public void onReceive(Context c,Intent i){
            long received=now(),due=i.getLongExtra("due",0);
            int id=i.getIntExtra("id",-1);
            PowerManager pm=c.getSystemService(PowerManager.class);
            boolean interactive=pm.isInteractive(),locked=c.getSystemService(KeyguardManager.class).isKeyguardLocked();
            long check=now();
            mark("id="+id+" due="+due+" received="+received+" late="+(received-due)+
                " check="+check+" interactive="+interactive+" locked="+locked+" idle="+pm.isDeviceIdleMode()+
                " saver="+pm.isPowerSaveMode()+" smart="+(id>0 && !interactive && locked &&
                check>=due && i.getLongExtra("end",0)-check>=300000));
        }
    }
}
