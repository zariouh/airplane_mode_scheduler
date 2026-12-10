package org.goairplane.optimal;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.os.Bundle;
import android.os.Process;
import android.os.SystemClock;
import android.util.Log;

/** Read-only, explicitly opened report in the disposable fixture, never a scheduler entry. */
public class LifetimeDiagnostics extends Activity {
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        Log.i("RESUME_LIFETIME","current pid="+Process.myPid()+" createdElapsed="+Process.getStartElapsedRealtime()+
            " elapsed="+SystemClock.elapsedRealtime()+" uptime="+SystemClock.uptimeMillis()+" boot="+Probe.boot(this));
        try {
            for(ApplicationExitInfo exit:getSystemService(ActivityManager.class)
                    .getHistoricalProcessExitReasons(getPackageName(),0,8)){
                Log.i("RESUME_LIFETIME","exit pid="+exit.getPid()+" wallMs="+exit.getTimestamp()+
                    " reason="+exit.getReason()+" importance="+exit.getImportance()+" status="+exit.getStatus());
            }
        } catch(RuntimeException unavailable) {
            Log.i("RESUME_LIFETIME","exitHistory=unavailable "+unavailable.getClass().getSimpleName());
        }
        finish();
    }
}
