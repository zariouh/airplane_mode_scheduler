package lab.voice;

import android.content.Intent;
import android.speech.RecognitionService;
import android.speech.SpeechRecognizer;

// Required metadata. This disposable role holder cannot recognize or record speech.
public final class NoAudio extends RecognitionService {
    protected void onStartListening(Intent i, Callback cb) {
        try { cb.error(SpeechRecognizer.ERROR_CLIENT); } catch (android.os.RemoteException ignored) {}
    }
    protected void onCancel(Callback cb) {}
    protected void onStopListening(Callback cb) {}
}
