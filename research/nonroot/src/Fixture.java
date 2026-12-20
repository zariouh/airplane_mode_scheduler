package lab.airprobe;

import android.app.*;
import android.content.*;

public final class Fixture extends BroadcastReceiver {
    public void onReceive(Context ctx, Intent i) {
        if (!Lab.emulator()) return;
        Context c = ctx.getApplicationContext();
        String op = i.getStringExtra("op");
        Lab.describe(c,op);
        if ("arm".equals(op)||"smart".equals(op)) {
            long start = Lab.t();
            if (Lab.setting(c)!=0 || Lab.store(c).getBoolean("owed",false)) return;
            AlarmManager alarms = c.getSystemService(AlarmManager.class);
            if (!alarms.canScheduleExactAlarms()) { Lab.log("missing exact"); return; }
            Lab.store(c).edit().putLong("start",start).commit();
            for (boolean on : new boolean[]{false,true}) {
                long due = start + (on ? 8500 : ("smart".equals(op)?44000:24500));
                Intent event = new Intent(c,Tick.class).putExtra("start",start).putExtra("on",on).putExtra("due",due).putExtra("watch",on && "smart".equals(op));
                PendingIntent pi = PendingIntent.getBroadcast(c,on?1:2,event,
                        PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT);
                alarms.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,due,pi);
                Lab.log("alarm target="+on+" due="+due);
            }
            return;
        }
        if ("raw".equals(op)||"ordinary".equals(op)||"check".equals(op)||"recover".equals(op))
            Lab.run(c,goAsync(),op,!"recover".equals(op) && i.getBooleanExtra("on",false));
    }
}
