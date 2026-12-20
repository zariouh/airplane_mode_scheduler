package lab.voice;

import android.app.KeyguardManager;
import android.content.*;
import android.os.*;
import android.provider.Settings;
import android.service.voice.VoiceInteractionService;
import android.util.Log;

public final class Assistant extends VoiceInteractionService {
    static Assistant current;
    static String token;
    static boolean target;
    static long expires;
    static boolean emulator() { return Build.HARDWARE.equals("ranchu") || Build.HARDWARE.equals("goldfish"); }
    static long now() { return SystemClock.elapsedRealtime(); }
    static int state(Context c) {
        return Settings.Global.getInt(c.getContentResolver(),Settings.Global.AIRPLANE_MODE_ON,-1);
    }
    static SharedPreferences prefs(Context c) {return c.getSharedPreferences("voice",0);}
    static void log(Context c,String msg) {
        PowerManager p=c.getSystemService(PowerManager.class);
        Log.i("VoiceLab","t="+now()+" pid="+android.os.Process.myPid()+" uid="+android.os.Process.myUid()+
            " active="+(current!=null)+" interactive="+p.isInteractive()+" locked="+
            c.getSystemService(KeyguardManager.class).isKeyguardLocked()+" idle="+p.isDeviceIdleMode()+
            " saver="+p.isPowerSaveMode()+" mode="+state(c)+" "+msg);
    }
    private final BroadcastReceiver listener=new BroadcastReceiver(){
        public void onReceive(Context c, Intent i){
            boolean on=i.getBooleanExtra("state",false);
            log(c,"framework event="+on);
            if (!on && state(c)==0) prefs(c).edit().putBoolean("owed",false).commit();
        }
    };
    public void onReady() {
        super.onReady();
        if (!emulator() || current==this) return;
        current=this;
        registerReceiver(listener,new IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED),Context.RECEIVER_EXPORTED);
        log(this,"ready");
    }
    public void onShutdown() {
        if (current==this) { current=null;token=null;unregisterReceiver(listener); }
        super.onShutdown();
    }
    static void request(Context c,boolean on){
        log(c,"request on="+on);
        if (!emulator() || current==null || state(c)!=(on?0:1) || prefs(c).getBoolean("owed",false)==on) return;
        target=on;
        expires=now()+3500;
        token=java.util.UUID.randomUUID().toString();
        Bundle b=new Bundle();
        b.putString("ticket",token);
        current.showSession(b,0);
    }
}
