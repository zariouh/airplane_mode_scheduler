package lab.voice;

import android.app.*;
import android.content.*;
import static lab.voice.Assistant.*;

public final class Control extends BroadcastReceiver {
    public void onReceive(Context c,Intent i){
        if(!emulator())return;
        log(c,"control");
        if(i.getBooleanExtra("exit",false)){
            prefs(c).edit().putBoolean("delayed",true).commit();
            log(c,"simulate process loss");
            android.os.Process.killProcess(android.os.Process.myPid());
            return;
        }
        if(i.getBooleanExtra("recover",false)){request(c,false);return;}
        if(state(c)!=0 || current==null)return;
        long at=now();
        prefs(c).edit().putLong("armed",at).commit();
        for (boolean on:new boolean[]{false,true}) {
            Intent t=new Intent(c,Alarm.class).putExtra("on",on).putExtra("id",at);
            c.getSystemService(AlarmManager.class).setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,
                at+(on?5500:17500),PendingIntent.getBroadcast(c,on?1:2,t,
                PendingIntent.FLAG_IMMUTABLE|PendingIntent.FLAG_UPDATE_CURRENT));
        }
        log(c,"alarm pair armed");
    }
}
