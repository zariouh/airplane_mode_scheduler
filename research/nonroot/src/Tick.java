package lab.airprobe;

import android.content.*;

public final class Tick extends BroadcastReceiver {
    public void onReceive(Context ctx, Intent i) {
        Context c = ctx.getApplicationContext();
        boolean on = i.getBooleanExtra("on",false);
        long due = i.getLongExtra("due",0);
        long start = Lab.store(c).getLong("start",0);
        Lab.describe(c,"alarm target="+on+" lateMs="+(Lab.t()-due));
        if (!Lab.emulator() || start==0 || i.getLongExtra("start",-1)!=start ||
                (on && (Lab.t()<due || Lab.t()>due+5000))) return;
        Lab.run(c,goAsync(),"scheduled",on);
    }
}
