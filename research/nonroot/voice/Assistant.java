package lab.voice;

import android.app.KeyguardManager;
import android.content.*;
import android.os.*;
import android.provider.Settings;
import android.service.voice.VoiceInteractionService;
import android.util.Log;

public final class Assistant extends VoiceInteractionService {
    static Assistant current;
    // Only bridge a cold process race. Never defer ON, never replay an
    // arbitrary request on a later service connection.
    static long awaitingEnd, waitingUntil;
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
    private boolean registered;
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
        if (prefs(this).getBoolean("delayed",false)) {
            prefs(this).edit().remove("delayed").commit();
            // Controlled ordering in this lab only. Hold readiness until
            // 300ms past the scheduled end (or at least 300ms after bind).
            long delay=Math.max(300, prefs(this).getLong("armed",0)+17800-now());
            log(this,"simulated ready delay="+delay);
            new Handler(getMainLooper()).postDelayed(this::ready,delay);
        } else ready();
    }
    private boolean closed;
    private void ready(){
        if (closed || current==this) return;
        current=this;
        getApplicationContext().registerReceiver(listener,new IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED),Context.RECEIVER_EXPORTED);
        registered=true;
        log(this,"ready");
        long end = awaitingEnd;
        awaitingEnd = 0;
        if (end > 0 && end == prefs(this).getLong("armed",0) && now() <= waitingUntil &&
                prefs(this).getBoolean("owed",false) && state(this)==1) {
            log(this,"resume same OFF after ready");
            request(this,false);
        }
    }
    private void release(){
        closed=true;
        if (current==this) { current=null; token=null; }
        if (registered) { registered=false; getApplicationContext().unregisterReceiver(listener); }
    }
    public void onShutdown() { release(); super.onShutdown(); }
    public void onDestroy() { release(); super.onDestroy(); }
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
