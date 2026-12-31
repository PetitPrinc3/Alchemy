package io.github.petitprinc3.alchemy.surfaces;

import android.app.ActivityManager;
import android.app.Service;
import android.content.Context;
import android.media.session.MediaController;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.util.HashMap;
import java.util.Map;

/**
 * Keeps the music alive in the background.
 *
 * <p>An app plays there as long as its service is in the foreground. Since Android 12, once it left,
 * it cannot come back without the user, and since Android 17, what it plays then is silent. The
 * player does not even know: it goes on without a sound until the app is opened.
 *
 * <p>The service used to leave at each pause: a call, a short video, or the player itself that stops
 * for an instant. It now stays while something else has the sound, and for some time after any
 * pause, as Android advises. It does not keep the phone awake meanwhile.
 */
final class PlaybackGuard {
    private static final String TAG = "PlaybackGuard";
    /** Between two queues, the next one may have to come from the network. In milliseconds. */
    static final long AWAKE = 20_000;
    /** After that, Android itself no longer counts on the music to go on. */
    static final long PATIENCE = 10 * 60_000;

    private static final Handler main = new Handler(Looper.getMainLooper());
    private static final Runnable sleep = () -> whilePaused(PlayerService::letSleep);
    private static final Runnable leave = () -> whilePaused(PlaybackGuard::leave);
    private static final MediaController.Callback callback = new MediaController.Callback() {
        @Override
        public void onPlaybackStateChanged(PlaybackState state) {
            follow();
        }
    };

    private static MediaSession watched;
    private static Context context;
    private static boolean isInterrupted;
    private static boolean isResting = true;
    /** When it was first seen playing out of the foreground, or 0 */
    private static long lostAt;
    /** What Android answered when it tried to come back */
    private static String refusal;

    private PlaybackGuard() {}

    /** To call when the player says something. Always on the main thread, like the rest. */
    static void watch(Context app) {
        context = app;
        try {
            Service service = PlayerService.get();
            MediaSession session = service == null ? null : PlayerService.sessionOf(service);
            if (session == null || session == watched) return;
            watched = session;
            session.getController().registerCallback(callback, main);
            follow();
        } catch (ReflectiveOperationException | RuntimeException e) {
            Log.w(TAG, "The player is not followed", e);
        }
    }

    /** Something else took the sound for a moment, or gave it back. */
    static void setInterrupted(boolean value) {
        isInterrupted = value;
        // Given back: the player goes on right after, there is still time to see it
        if (!value) isResting = false;
        follow();
    }

    /**
     * To call every now and then, and when the app comes on the screen: it can go back to the
     * foreground then.
     *
     * @return null if all is fine. Otherwise since when it played out of there ({@code since}, in
     * milliseconds since 1970), whether it is back ({@code isBack}), and what Android answered
     * ({@code refusal}).
     */
    static Map<String, Object> check() {
        follow();
        if (lostAt == 0) return null;
        Map<String, Object> loss = new HashMap<>();
        loss.put("since", lostAt);
        loss.put("refusal", refusal);
        boolean isBack = isInForeground();
        loss.put("isBack", isBack);
        if (isBack) {
            lostAt = 0;
            refusal = null;
        }
        return loss;
    }

    private static void follow() {
        try {
            Service service = PlayerService.get();
            if (service == null) return;
            if (!PlayerService.isPlaying(service)) {
                if (isResting) return;
                isResting = true;
                main.removeCallbacks(sleep);
                main.removeCallbacks(leave);
                main.postDelayed(sleep, AWAKE);
                main.postDelayed(leave, PATIENCE);
                return;
            }
            isResting = false;
            main.removeCallbacks(sleep);
            main.removeCallbacks(leave);
            if (isInForeground()) return;
            if (lostAt == 0) lostAt = System.currentTimeMillis();
            PlayerService.enterForeground(service);
        } catch (ReflectiveOperationException | RuntimeException e) {
            refusal = String.valueOf(e);
            Log.w(TAG, "Playing out of the foreground", e);
        }
    }

    private interface Step {
        void run(Service service) throws ReflectiveOperationException;
    }

    /** Its notification stays, and can be swiped away. */
    private static void leave(Service service) {
        if (!isInterrupted) service.stopForeground(Service.STOP_FOREGROUND_DETACH);
    }

    private static void whilePaused(Step step) {
        try {
            Service service = PlayerService.get();
            if (service != null && !PlayerService.isPlaying(service)) step.run(service);
        } catch (ReflectiveOperationException | RuntimeException e) {
            Log.w(TAG, "The player does not rest", e);
        }
    }

    /** For other apps, this list is empty. For this one, it still says the truth. */
    @SuppressWarnings("deprecation")
    private static boolean isInForeground() {
        if (context == null) return true;
        ActivityManager manager =
                (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
        for (ActivityManager.RunningServiceInfo info
                : manager.getRunningServices(Integer.MAX_VALUE)) {
            if (PlayerService.NAME.equals(info.service.getClassName())) return info.foreground;
        }
        return true; // Not known: nothing to repair
    }
}
