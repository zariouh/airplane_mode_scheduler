package org.goairplane.optimal;

import android.app.*;
import android.app.job.*;
import android.content.*;
import android.os.*;
import android.provider.Settings;
import java.util.UUID;

/** Read-only receiver and service paths. The host owns the disposable AVD's content mutation. */
public class StartContext extends Activity {
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        if(state!=null)return;
        Context c=getApplicationContext();
        String path=getIntent().getStringExtra("path");
        String token=UUID.randomUUID().toString();
        Probe.prefs(c).edit().clear().putString("token",token).putInt("boot",Probe.boot(c)).putLong("due",Probe.now())
            .putLong("end",Probe.now()+720000)
            .putBoolean("split",getIntent().getBooleanExtra("split",false))
            .putLong("observerMs",getIntent().getLongExtra("observerMs",360000))
            .commit();
        AlarmManager a=c.getSystemService(AlarmManager.class);
        boolean exempt=c.getSystemService(PowerManager.class).isIgnoringBatteryOptimizations(c.getPackageName());
        Probe.log(c,"arm_start source="+path+" exactAccess="+a.canScheduleExactAlarms()+" exempt="+exempt);
        if(path.equals("content")){
            JobInfo j=new JobInfo.Builder(72,new ComponentName(c,Change.class))
                .addTriggerContentUri(new JobInfo.TriggerContentUri(Settings.Global.getUriFor(Settings.Global.AIRPLANE_MODE_ON),0))
                .setTriggerContentUpdateDelay(1000).setTriggerContentMaxDelay(3000).build();
            Probe.log(c,"content_job_result="+c.getSystemService(JobScheduler.class).schedule(j));
        }else{
            PendingIntent pi=PendingIntent.getBroadcast(c,1,new Intent(c,Alarm.class).setAction(path),PendingIntent.FLAG_IMMUTABLE);
            long at=Probe.now()+90000;
            if(path.equals("exact") && a.canScheduleExactAlarms())
                a.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,at,pi);
            else if(path.equals("inexact")) a.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,at,pi);
            else Probe.log(c,"missing_exact_access");
        }
    }
    static void start(Context c,String source){
        String token=Probe.prefs(c).getString("token",null);
        if(token==null)return;
        Probe.log(c,"fgs_request source="+source);
        try{
            boolean split=Probe.prefs(c).getBoolean("split",false);
            long observerMs=Probe.prefs(c).getLong("observerMs",360000);
            c.startForegroundService(new Intent(c,split ? Probe.Split.class : Probe.Watch.class)
                .putExtra("due",Probe.now())
                .putExtra("end",Probe.now()+300000+observerMs)
                .putExtra("ticket",Probe.ticket(c,token,"live")));
            Probe.log(c,"fgs_api_accepted");
        }catch(RuntimeException e){Probe.log(c,"fgs_api_rejected "+e);}
    }
    public static class Change extends JobService{
        public boolean onStartJob(JobParameters p){start(this,"content");return false;}
        public boolean onStopJob(JobParameters p){return false;}
    }
    public static class Alarm extends BroadcastReceiver{
        public void onReceive(Context c,Intent i){start(c,i.getAction());}
    }
}
