package org.goairplane.precision;

import android.app.*;
import android.content.*;
import android.os.*;
import android.util.Log;

// Disposable emulator only. Reproduce the two existing OFF registrations, no switching.
public final class Probe extends Activity {
    static long now(){return SystemClock.elapsedRealtime();}
    static void mark(Context c,String s){
        PowerManager pm=c.getSystemService(PowerManager.class);
        Log.i("DualOff",s+" elapsed="+now()+" idle="+pm.isDeviceIdleMode()+
            " saver="+pm.isPowerSaveMode()+" pid="+android.os.Process.myPid());
    }
    static PendingIntent ticket(Context c,String action,long due){
        return PendingIntent.getBroadcast(c,0,new Intent(c,Tick.class).setAction(action)
            .putExtra("due",due),PendingIntent.FLAG_UPDATE_CURRENT|PendingIntent.FLAG_IMMUTABLE);
    }
    static void protect(Context c,long end){
        AlarmManager am=c.getSystemService(AlarmManager.class);
        long wall=System.currentTimeMillis()+end-now();
        PendingIntent show=PendingIntent.getActivity(c,0,new Intent(c,Probe.class),PendingIntent.FLAG_IMMUTABLE);
        am.setAlarmClock(new AlarmManager.AlarmClockInfo(wall,show),ticket(c,"restore",end));
        am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP,wall,ticket(c,"ordinary",end));
        mark(c,"protected end="+end+" wall="+wall);
    }
    public void onCreate(Bundle b){
        super.onCreate(b);
        String mode=getIntent().getStringExtra("mode");
        if(b!=null || mode==null){finish();return;}
        AlarmManager am=getSystemService(AlarmManager.class);
        long due=now()+20000, end=due+90*60000L;
        try{
            protect(this,end);
            if(!"access".equals(mode)){
                boolean exact="adaptive".equals(mode) && end-due>3600000;
                PendingIntent p=ticket(this,"minimum",due);
                if(exact)am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,due,p);
                else am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,due,p);
                mark(this,"minimum due="+due+" exact="+exact);
            }
        }catch(SecurityException e){mark(this,"registration denied");}
        finish();
    }
    public static final class Tick extends BroadcastReceiver {
        public void onReceive(Context c,Intent i){
            long t=now();
            mark(c,"received="+i.getAction()+" at="+t+" late="+(t-i.getLongExtra("due",0)));
            if("minimum".equals(i.getAction()))protect(c,t+45000);
        }
    }
}
