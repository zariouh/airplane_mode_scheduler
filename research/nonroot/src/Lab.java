package lab.airprobe;

import android.app.*;
import android.content.*;
import android.os.*;
import android.provider.Settings;
import android.util.Log;
import java.util.concurrent.*;
import rikka.shizuku.Shizuku;

final class Lab {
    static boolean emulator() {
        return Build.HARDWARE.equals("ranchu") || Build.HARDWARE.equals("goldfish");
    }
    static long t() { return SystemClock.elapsedRealtime(); }
    static void log(String s) {
        Log.i("AirProbe", "t="+t()+" pid="+android.os.Process.myPid()+" uid="+android.os.Process.myUid()+" "+s);
    }
    static int setting(Context c) {
        return Settings.Global.getInt(c.getContentResolver(), Settings.Global.AIRPLANE_MODE_ON, -1);
    }
    static SharedPreferences store(Context c) { return c.getSharedPreferences("lab",0); }
    static void describe(Context c, String action) {
        PowerManager p = c.getSystemService(PowerManager.class);
        log("entry="+action+" setting="+setting(c)+" interactive="+p.isInteractive()+" locked="+
                c.getSystemService(KeyguardManager.class).isKeyguardLocked()+" saver="+p.isPowerSaveMode()+
                " idle="+p.isDeviceIdleMode()+" wss="+c.checkSelfPermission("android.permission.WRITE_SECURE_SETTINGS")+
                " grant="+c.checkSelfPermission("moe.shizuku.manager.permission.API_V23")+" owed="+store(c).getBoolean("owed",false));
    }
    static void probe(Context c, String op, boolean on) throws Exception {
        int before = setting(c);
        if (op.equals("ordinary")) {
            try { log("ordinary cmd exit="+Switch.command(true)); }
            catch (Exception e) { log("ordinary cmd denied="+e); }
        }
        if (op.equals("ordinary") || op.equals("raw")) {
            try { log("put="+Settings.Global.putInt(c.getContentResolver(),Settings.Global.AIRPLANE_MODE_ON,on?1:0)); }
            catch (SecurityException e) { log("put denied="+e.getClass().getSimpleName()); }
            try {
                c.sendBroadcast(new Intent(Intent.ACTION_AIRPLANE_MODE_CHANGED).putExtra("state",on));
                log("broadcast submitted");
            } catch (SecurityException e) { log("broadcast denied="+e.getClass().getSimpleName()); }
            return;
        }
        boolean owed = store(c).getBoolean("owed",false);
        if (op.equals("check")) {
            log("binder="+Shizuku.pingBinder());
            return;
        }
        if ((op.equals("resume") ? !owed || before!=0 : (!on && !owed) || (on && (owed || before != 0)))) { log("skip ownership"); return; }
        if (!on && before == 0) { store(c).edit().putBoolean("owed",false).commit(); log("already off"); return; }
        if (c.checkSelfPermission("moe.shizuku.manager.permission.API_V23")!=0) {
            log("blocked by local Android grant check"); return;
        }
        CountDownLatch ready = new CountDownLatch(1);
        Shizuku.OnBinderReceivedListener received = ready::countDown;
        Shizuku.addBinderReceivedListenerSticky(received);
        try {
            if (!ready.await(2500,TimeUnit.MILLISECONDS)) { log("no server"); return; }
        } finally { Shizuku.removeBinderReceivedListener(received); }
        int uid = Shizuku.getUid(), access = Shizuku.checkSelfPermission();
        log("serverUid="+uid+" permission="+access);
        if (uid!=2000 || access!=0) return;
        Shizuku.UserServiceArgs args = new Shizuku.UserServiceArgs(new ComponentName(c,Switch.class))
                .daemon(false).processNameSuffix("once").version(1);
        ArrayBlockingQueue<IBinder> result = new ArrayBlockingQueue<>(1);
        ServiceConnection client = new ServiceConnection() {
            public void onServiceConnected(ComponentName name, IBinder b) { result.offer(b); }
            public void onServiceDisconnected(ComponentName name) { log("disconnected"); }
        };
        long start = t();
        Shizuku.bindUserService(args,client);
        try {
            IBinder service = result.poll(2300,TimeUnit.MILLISECONDS);
            if (service==null) { log("bind timeout"); return; }
            log("boundMs="+(t()-start));
            Parcel data = Parcel.obtain(), reply = Parcel.obtain();
            try {
                if (setting(c)!=before || !Shizuku.pingBinder() ||
                        c.checkSelfPermission("moe.shizuku.manager.permission.API_V23")!=0) return;
                if (on && (c.getSystemService(PowerManager.class).isInteractive() ||
                        !c.getSystemService(KeyguardManager.class).isKeyguardLocked())) return;
                if (on && !store(c).edit().putBoolean("owed", true).commit()) return;
                data.writeInterfaceToken(Switch.TAG);
                data.writeLong(t()+1800);
                if (!service.transact(on?1:2,data,reply,0)) throw new IllegalStateException("transaction");
                reply.readException();
                log("target="+on+" workerUid="+reply.readInt()+" exit="+reply.readInt()+" totalMs="+(t()-start));
                if (op.equals("watch") && setting(c)==1) Change.watch(c);
                if (!on && setting(c)==0) store(c).edit().putBoolean("owed",false).commit();
            } finally { data.recycle(); reply.recycle(); }
        } finally { Shizuku.unbindUserService(args,client,true); }
    }
    static void run(Context c, BroadcastReceiver.PendingResult pending, String op, boolean on) {
        new Thread(() -> {
            CountDownLatch signal = new CountDownLatch(1);
            BroadcastReceiver receiver = new BroadcastReceiver() {
                public void onReceive(Context context, Intent i) {
                    log("framework event="+i.getBooleanExtra("state",false)+" senderUid="+getSentFromUid());
                    signal.countDown();
                }
            };
            try {
                c.registerReceiver(receiver, new IntentFilter(Intent.ACTION_AIRPLANE_MODE_CHANGED), Context.RECEIVER_EXPORTED);
                probe(c,op,on);
                if (!op.equals("check")) signal.await(850,TimeUnit.MILLISECONDS);
            } catch (Exception e) { log("failure="+e); }
            finally {
                log("end="+op+" target="+on+" event="+(signal.getCount()==0)+" setting="+setting(c)+" owed="+store(c).getBoolean("owed",false));
                c.unregisterReceiver(receiver);
                pending.finish();
            }
        }).start();
    }
}
