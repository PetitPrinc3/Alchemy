package io.github.petitprinc3.alchemy.surfaces;

import android.content.Context;
import android.media.AudioManager;
import android.media.audiofx.Equalizer;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/**
 * The equalizer of Android, on what the app plays, and the level of the tracks.
 *
 * <p>The equalizer only exists once it is turned on. Some phones do not have it, or refuse it: the
 * music must not depend on it.
 */
final class Sound implements MethodChannel.MethodCallHandler {
    private static final String TAG = "Sound";

    private final Context context;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    /** One track is often looked for while the next one is asked. */
    private final ExecutorService background = Executors.newFixedThreadPool(2);
    /** By audio session: there are two while a track fades into the next one. */
    private final Map<Integer, Equalizer> equalizers = new HashMap<>();

    Sound(Context context, BinaryMessenger messenger) {
        this.context = context;
        channel = new MethodChannel(messenger, "alchemy/sound");
        channel.setMethodCallHandler(this);
    }

    void dispose() {
        channel.setMethodCallHandler(null);
        background.shutdown();
        equalize(new ArrayList<>(), null);
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "bands":
                result.success(bands(call.arguments()));
                break;
            case "equalize":
                result.success(equalize(call.argument("sessions"), call.argument("gains")));
                break;
            case "loudness":
                String id = call.argument("id");
                String video = call.argument("video");
                answer(result, () -> ((SurfacesHost) context).loudness(id, video));
                break;
            case "fileLoudness":
                long file = ((Number) call.arguments).longValue();
                answer(result, () -> ReplayGain.loudness(context, file));
                break;
            default:
                result.notImplemented();
        }
    }

    private interface Question {
        Double ask();
    }

    private void answer(MethodChannel.Result result, Question question) {
        background.execute(() -> {
            Double answer = null;
            try {
                answer = question.ask();
            } catch (RuntimeException e) {
                Log.w(TAG, "Level not read", e);
            }
            Double known = answer;
            main.post(() -> result.success(known));
        });
    }

    // ---- Equalizer ----

    /**
     * What the equalizer of this phone can do.
     *
     * @param session the one that plays, or null
     * @return its lowest and highest gains in dB, and the middle of its bands in Hz. Null without
     * an equalizer.
     */
    private Map<String, Object> bands(Integer session) {
        Equalizer known = session == null ? null : equalizers.get(session);
        Equalizer equalizer = known;
        try {
            if (equalizer == null) {
                equalizer = new Equalizer(0, session != null ? session
                        : context.getSystemService(AudioManager.class).generateAudioSessionId());
            }
            short[] range = equalizer.getBandLevelRange();
            List<Double> centers = new ArrayList<>();
            for (short i = 0; i < equalizer.getNumberOfBands(); i++) {
                centers.add(equalizer.getCenterFreq(i) / 1000.0);
            }
            if (centers.isEmpty()) return null;
            Map<String, Object> bands = new HashMap<>();
            bands.put("min", range[0] / 100.0);
            bands.put("max", range[1] / 100.0);
            bands.put("centers", centers);
            return bands;
        } catch (RuntimeException e) {
            Log.w(TAG, "No equalizer", e);
            return null;
        } finally {
            if (equalizer != null && known == null) equalizer.release();
        }
    }

    /**
     * Applies the same gains, one for each band, to everything that plays.
     *
     * @param sessions what plays now. The equalizers of the others are released.
     * @param gains    in dB, or null to turn it off
     * @return false if the phone refused
     */
    private boolean equalize(List<Integer> sessions, List<Double> gains) {
        Iterator<Map.Entry<Integer, Equalizer>> old = equalizers.entrySet().iterator();
        while (old.hasNext()) {
            Map.Entry<Integer, Equalizer> entry = old.next();
            if (gains != null && sessions.contains(entry.getKey())) continue;
            entry.getValue().release();
            old.remove();
        }
        if (gains == null) return true;
        boolean isDone = true;
        for (int session : sessions) {
            try {
                Equalizer equalizer = equalizers.get(session);
                if (equalizer == null) {
                    equalizer = new Equalizer(0, session);
                    equalizers.put(session, equalizer);
                }
                short[] range = equalizer.getBandLevelRange();
                int count = Math.min(gains.size(), equalizer.getNumberOfBands());
                for (int i = 0; i < count; i++) {
                    long level = Math.round(gains.get(i) * 100);
                    equalizer.setBandLevel((short) i,
                            (short) Math.max(range[0], Math.min(range[1], level)));
                }
                isDone &= equalizer.setEnabled(true) == Equalizer.SUCCESS;
            } catch (RuntimeException e) {
                Log.w(TAG, "No equalizer for session " + session, e);
                Equalizer broken = equalizers.remove(session);
                if (broken != null) broken.release();
                isDone = false;
            }
        }
        return isDone;
    }
}
