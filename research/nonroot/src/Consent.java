package lab.airprobe;

import android.app.Activity;
import android.os.Bundle;
import rikka.shizuku.Shizuku;

public final class Consent extends Activity {
    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        if (!Lab.emulator()) { finish(); return; }
        Shizuku.addRequestPermissionResultListener((code,result) -> {
            Lab.log("permission result="+result);
            finish();
        });
        Shizuku.addBinderReceivedListenerSticky(() -> {
            Lab.log("consent serverUid="+Shizuku.getUid()+" permission="+Shizuku.checkSelfPermission());
            if (Shizuku.getUid()==2000 && Shizuku.checkSelfPermission()!=0) Shizuku.requestPermission(11);
            else finish();
        });
    }
}
