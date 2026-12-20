package lab.voice;

import android.content.Intent;
import android.os.Bundle;
import android.provider.Settings;
import android.service.voice.*;
import static lab.voice.Assistant.*;

public final class Sessions extends VoiceInteractionSessionService {
    public VoiceInteractionSession onNewSession(Bundle args) {
        return new VoiceInteractionSession(this) {
            @Override public void onShow(Bundle b,int flags) {
                super.onShow(b,flags);
                if (current==null || b==null || token==null || !token.equals(b.getString("ticket")) ||
                        now()>expires || state(getContext())!=(target?0:1)) {finish();return;}
                token=null;
                if(target && !prefs(getContext()).edit().putBoolean("owed",true).commit()){finish();return;}
                log(getContext(),"voice action on="+target);
                startVoiceActivity(new Intent(Settings.ACTION_VOICE_CONTROL_AIRPLANE_MODE)
                        .setPackage("com.android.settings").putExtra(Settings.EXTRA_AIRPLANE_MODE_ENABLED,target));
            }
            @Override public void onTaskFinished(Intent i,int taskId){
                log(getContext(),"voice task finished");
                super.onTaskFinished(i,taskId);
            }
        };
    }
}
