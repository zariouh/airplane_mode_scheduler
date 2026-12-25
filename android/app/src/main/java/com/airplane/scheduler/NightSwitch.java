package com.airplane.scheduler;

import android.os.*;
import java.util.concurrent.TimeUnit;

// A single, private Shizuku UserService connection. No strings, file paths
// or shell text from the caller. Only fixed airplane and Wi-Fi transactions are accepted.
@android.annotation.TargetApi(28) // Only bound after checking signing identity on Android 9+.
public final class NightSwitch extends Binder {
    static final String TAG = "com.airplane.scheduler.NightSwitch";
    public NightSwitch() {
        new Handler(Looper.getMainLooper()).postDelayed(() -> System.exit(0), 8000);
    }
    static int command(boolean on, boolean wifi) throws Exception {
        java.lang.Process p = wifi ? new ProcessBuilder("/system/bin/cmd", "wifi", "set-wifi-enabled",
                on ? "enabled" : "disabled").redirectErrorStream(true).start()
                : new ProcessBuilder("/system/bin/cmd", "connectivity", "airplane-mode",
                on ? "enable" : "disable").redirectErrorStream(true).start();
        if (!p.waitFor(3, TimeUnit.SECONDS)) {
            p.destroyForcibly();
            return -100;
        }
        return p.exitValue();
    }
    private boolean used;
    @Override protected synchronized boolean onTransact(int code, Parcel data, Parcel reply, int flags)
            throws RemoteException {
        if (code == 16777115) { System.exit(0); return true; }
        if (code < 1 || code > 4) return super.onTransact(code, data, reply, flags);
        data.enforceInterface(TAG);
        // The binder is only handed out by Shizuku to this app. Also require
        // the app UID that the shell-side package manager resolves.
        if (Build.VERSION.SDK_INT < 28 || used || android.os.Process.myUid() != 2000) throw new SecurityException();
        used = true;
        try {
            java.lang.Process check = new ProcessBuilder("/system/bin/cmd", "package", "list", "packages",
                    "-U", "--user", "0", "com.airplane.scheduler").start();
            if (!check.waitFor(2, TimeUnit.SECONDS) || check.exitValue()!=0 ||
                    !new java.io.BufferedReader(new java.io.InputStreamReader(check.getInputStream())).readLine()
                        .equals("package:com.airplane.scheduler uid:" + getCallingUid())) throw new SecurityException();
            if (SystemClock.elapsedRealtime() > data.readLong()) throw new SecurityException();
            int exit = command(code == 1 || code == 3, code >= 3);
            reply.writeNoException();
            reply.writeInt(android.os.Process.myUid());
            reply.writeInt(exit);
        } catch (Exception ex) { throw new SecurityException("Switch unavailable"); }
        return true;
    }
}
