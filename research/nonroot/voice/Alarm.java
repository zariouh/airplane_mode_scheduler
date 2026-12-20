package lab.voice;

import android.content.*;
import static lab.voice.Assistant.*;

public final class Alarm extends BroadcastReceiver {
    public void onReceive(Context c,Intent i){
        long id=i.getLongExtra("id",-1);
        boolean on=i.getBooleanExtra("on",false);
        if(id<=0 || prefs(c).getLong("armed",0)!=id || on && now()>id+9500)return;
        if (!on && current==null && prefs(c).getBoolean("owed",false) && state(c)==1) {
            awaitingEnd=id;
            waitingUntil=now()+2500;
            log(c,"pending OFF awaiting role");
            return;
        }
        request(c,on);
    }
}
