package io.github.petitprinc3.alchemy.surfaces;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;
import android.widget.RemoteViews;

import java.util.List;
import java.util.Map;

/**
 * The words of the song in the notifications and on the lock screen, line by line.
 *
 * <p>The card of the player belongs to Android, which leaves no room there: this is a notification of
 * its own, without any sound, that only exists while a song plays and has timed words.
 *
 * <p>The app gives all the lines at once, then where the song is each time it jumps. The turns are
 * taken here, and only while the screen is on. Main thread only.
 */
final class LyricsNotice {
    private static final String CHANNEL = "alchemy.lyrics";
    private static final String TAG = "lyrics";
    private static final String DISMISSED = "io.github.petitprinc3.alchemy.surfaces.LYRICS_DISMISSED";

    /** Android drops the notifications of an app that sends more than five per second. */
    private static final long SHORTEST = 300;
    /** A pause between two tracks, or a call, does not make it blink. */
    private static final long PATIENCE = 1000;
    /** Removed by Android past the end of the song, if the app is no longer there to do it. */
    private static final long MARGIN = 120_000;
    /** Of a song whose length is not known. */
    private static final long LONGEST = 900_000;

    private static final Handler handler = new Handler(Looper.getMainLooper());
    private static final Runnable turn = LyricsNotice::show;
    private static final Runnable end = LyricsNotice::remove;

    private static Context context;
    private static String title;
    private static long duration;
    /** Null while they are looked for. */
    private static LyricLines lines;

    private static long position;
    private static long readAt;
    private static float speed = 1;
    private static boolean isMoving;
    private static boolean isPlaying;

    private static boolean isShown;
    /** By the user: not shown again before the music starts again. */
    private static boolean isDismissed;
    private static String shown = "";
    private static BroadcastReceiver receiver;

    private LyricsNotice() {}

    /**
     * The song, shown once its place is known. Without lines, they are looked for: the notification
     * of the last song waits for them, there is no new one.
     *
     * @param data null if there are none, or if they are not wanted
     */
    static void setSong(Context appContext, Map<String, Object> data) {
        context = appContext;
        if (data == null) {
            title = null;
            lines = null;
            remove();
            return;
        }
        title = (String) data.get("title");
        duration = ((Number) data.get("duration")).longValue();
        List<?> texts = (List<?>) data.get("texts");
        lines = texts == null ? null
                : new LyricLines(texts.toArray(new String[0]), (int[]) data.get("starts"));
    }

    static void setPlace(Map<String, Object> data) {
        position = ((Number) data.get("position")).longValue();
        readAt = SystemClock.elapsedRealtime();
        speed = ((Number) data.get("speed")).floatValue();
        isMoving = Boolean.TRUE.equals(data.get("isMoving"));
        isPlaying = Boolean.TRUE.equals(data.get("isPlaying"));
        handler.removeCallbacks(end);
        if (isPlaying) {
            show();
        } else {
            handler.removeCallbacks(turn);
            isDismissed = false;
            handler.postDelayed(end, PATIENCE);
        }
    }

    // ---- Turns ----

    private static void show() {
        handler.removeCallbacks(turn);
        if (title == null || !isPlaying || isDismissed || (lines == null && !isShown)) return;
        watch();
        long now = position;
        if (isMoving) now += (long) ((SystemClock.elapsedRealtime() - readAt) * speed);
        int line = lines == null ? -1 : lines.at(now);
        String key = title + '\n' + (lines == null) + line;
        if (!isShown || !key.equals(shown)) {
            shown = key;
            isShown = true;
            manager().notify(TAG, 0,
                    build(line, duration > 0 ? Math.max(0, duration - now) : LONGEST));
        }
        if (lines == null || !isMoving || !isScreenOn()) return;
        long left = lines.untilNext(now);
        if (left >= 0) handler.postDelayed(turn, Math.max(SHORTEST, (long) (left / speed) + 1));
    }

    private static void remove() {
        handler.removeCallbacks(turn);
        handler.removeCallbacks(end);
        if (receiver != null) {
            context.unregisterReceiver(receiver);
            receiver = null;
        }
        if (!isShown) return;
        isShown = false;
        manager().cancel(TAG, 0);
    }

    /** The app closes. */
    static void close() {
        title = null;
        lines = null;
        isPlaying = false;
        if (context != null) remove();
    }

    private static boolean isScreenOn() {
        return context.getSystemService(PowerManager.class).isInteractive();
    }

    private static NotificationManager manager() {
        return context.getSystemService(NotificationManager.class);
    }

    /** Nobody reads a screen that is off, and the right line must be there when it lights up. */
    private static void watch() {
        if (receiver != null) return;
        receiver = new BroadcastReceiver() {
            @Override
            public void onReceive(Context from, Intent intent) {
                if (receiver != this) return;
                if (DISMISSED.equals(intent.getAction())) {
                    isDismissed = true;
                    remove();
                } else {
                    show();
                }
            }
        };
        IntentFilter filter = new IntentFilter(DISMISSED);
        filter.addAction(Intent.ACTION_SCREEN_ON);
        filter.addAction(Intent.ACTION_SCREEN_OFF);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED);
        } else {
            context.registerReceiver(receiver, filter);
        }
    }

    // ---- What it looks like ----

    private static Notification build(int line, long left) {
        String now = line < 0 ? LyricLines.NOBODY : lines.text(line);

        RemoteViews small = new RemoteViews(context.getPackageName(), R.layout.notice_lyrics_small);
        small.setTextViewText(R.id.lyrics_now, now);
        RemoteViews large = new RemoteViews(context.getPackageName(), R.layout.notice_lyrics_large);
        large.setTextViewText(R.id.lyrics_before, lines == null ? "" : lines.text(line - 1));
        large.setTextViewText(R.id.lyrics_now, now);
        large.setTextViewText(R.id.lyrics_after, lines == null ? "" : lines.text(line + 1));

        Notification.Builder builder;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            builder = new Notification.Builder(context, channel())
                    .setTimeoutAfter((long) (left / speed) + MARGIN);
        } else {
            builder = new Notification.Builder(context);
        }
        return builder
                .setSmallIcon(R.drawable.ic_lyrics)
                .setColor(PlayerState.get(context).liquid)
                .setSubText(title)
                // Where the layout below is not used
                .setContentTitle(title)
                .setContentText(now)
                .setStyle(new Notification.DecoratedCustomViewStyle())
                .setCustomContentView(small)
                .setCustomBigContentView(large)
                .setContentIntent(SurfacesPlugin.open(context, "lyrics"))
                .setDeleteIntent(PendingIntent.getBroadcast(context, 0,
                        new Intent(DISMISSED).setPackage(context.getPackageName()),
                        PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE))
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setCategory(Notification.CATEGORY_STATUS)
                // On its own, not in a pile with the downloads
                .setGroup(TAG)
                .setShowWhen(false)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                // A watch would vibrate at each line
                .setLocalOnly(true)
                .build();
    }

    /**
     * Without any sound, but not among the silent notifications: they can be hidden from the lock
     * screen.
     */
    private static String channel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = new NotificationChannel(CHANNEL,
                    context.getString(R.string.lyrics_channel),
                    NotificationManager.IMPORTANCE_DEFAULT);
            channel.setDescription(context.getString(R.string.lyrics_channel_description));
            channel.setSound(null, null);
            channel.enableVibration(false);
            channel.setShowBadge(false);
            channel.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            manager().createNotificationChannel(channel);
        }
        return CHANNEL;
    }
}
