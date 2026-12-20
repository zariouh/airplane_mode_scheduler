package lab.airprobe;

import android.app.*;
import android.app.job.*;
import android.content.*;
import android.provider.Settings;

// One content trigger, then one accelerated eligibility alarm. No polling.
public final class Change extends JobService {
    static void watch(Context c) {
        JobInfo job = new JobInfo.Builder(710,new ComponentName(c,Change.class))
            .addTriggerContentUri(new JobInfo.TriggerContentUri(Settings.Global.getUriFor(
                Settings.Global.AIRPLANE_MODE_ON),0))
            .setTriggerContentUpdateDelay(500).setTriggerContentMaxDelay(1000).build();
        Lab.log("watch="+c.getSystemService(JobScheduler.class).schedule(job));
    }
    @Override public boolean onStartJob(JobParameters p) {
        Lab.describe(this,"content");
        long start=Lab.store(this).getLong("start",0), due=Lab.t()+6000;
        if (Lab.emulator() && Lab.setting(this)==0 && Lab.store(this).getBoolean("owed",false)
                && start>0 && due<start+38000) {
            Intent i=new Intent(this,Tick.class).putExtra("due",due).putExtra("on",true)
                    .putExtra("start",start).putExtra("resume",true);
            getSystemService(AlarmManager.class).setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    due,PendingIntent.getBroadcast(this,3,i,PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT));
            Lab.log("synthetic resume due="+due);
        }
        return false;
    }
    @Override public boolean onStopJob(JobParameters p){ return false; }
}
