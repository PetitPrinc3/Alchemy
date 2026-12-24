package io.github.petitprinc3.alchemy.surfaces;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.media.audiofx.Visualizer;
import android.util.Log;

/**
 * Loudness of the low sounds of the player. Only reads what the app itself plays, never the
 * microphone, although Android asks for the same permission.
 */
final class BeatListener {
    private static final String TAG = "BeatListener";

    private Visualizer visualizer;
    private int session;
    private byte[] bins;
    private float loudest;

    /** Follows the player, or stops listening. */
    void follow(Context context, int newSession) {
        if (newSession == session) return;
        release();
        session = newSession;
        if (newSession <= 0) return;
        if (context.checkSelfPermission(Manifest.permission.RECORD_AUDIO)
                != PackageManager.PERMISSION_GRANTED) return;
        try {
            Visualizer v = new Visualizer(newSession);
            v.setEnabled(false);
            int size = Math.min(1024, Visualizer.getCaptureSizeRange()[1]);
            v.setCaptureSize(size);
            v.setEnabled(true);
            bins = new byte[size];
            visualizer = v;
        } catch (RuntimeException e) {
            // Refused by some devices: the wave follows the song without its beat
            Log.w(TAG, "No visualizer for session " + newSession, e);
            visualizer = null;
        }
    }

    /** Between 0 and 1, relative to the loudest moments of the last seconds. */
    float read(float seconds) {
        if (visualizer == null) return 0;
        try {
            if (visualizer.getFft(bins) != Visualizer.SUCCESS) return 0;
        } catch (IllegalStateException e) {
            release();
            return 0;
        }
        return measure(bins, seconds);
    }

    private float measure(byte[] fft, float seconds) {
        // First pairs of the spectrum: about 40 to 260 Hz, where the beat is
        double sum = 0;
        for (int i = 1; i <= 6; i++) {
            double re = fft[i * 2];
            double im = fft[i * 2 + 1];
            sum += re * re + im * im;
        }
        float heard = (float) Math.sqrt(sum);
        loudest = Math.max(heard, loudest * (float) Math.exp(-seconds * 0.35));
        if (loudest < 12) return 0; // Silence, or almost
        float relative = heard / loudest;
        return relative * relative;
    }

    void release() {
        session = 0;
        loudest = 0;
        if (visualizer == null) return;
        try {
            visualizer.setEnabled(false);
        } catch (IllegalStateException ignored) {
            // Already gone
        }
        visualizer.release();
        visualizer = null;
    }
}
