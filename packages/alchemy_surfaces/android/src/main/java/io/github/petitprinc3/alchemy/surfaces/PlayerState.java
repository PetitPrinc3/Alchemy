package io.github.petitprinc3.alchemy.surfaces;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.SystemClock;

import java.util.List;
import java.util.Map;
import java.util.concurrent.CopyOnWriteArrayList;

/** What plays, as last told by the player. Immutable. */
final class PlayerState {
    static final int NOTHING_LOVED = -1;

    final String id;
    final String title;
    final String artist;
    final String cover;
    final boolean isPlaying;
    final long duration;
    /** 1 loved, 0 not loved, -1 cannot be loved. */
    final int loved;
    /** Color of the flask, dark, and of what it holds. */
    final int glass;
    final int liquid;
    final int session;

    private final long position;
    private final long readAt;

    private PlayerState(String id, String title, String artist, String cover, boolean isPlaying,
            long position, long duration, int loved, int glass, int liquid, int session) {
        this.id = id;
        this.title = title;
        this.artist = artist;
        this.cover = cover;
        this.isPlaying = isPlaying;
        this.position = position;
        this.duration = duration;
        this.loved = loved;
        this.glass = glass;
        this.liquid = liquid;
        this.session = session;
        this.readAt = SystemClock.elapsedRealtime();
    }

    /** Colors of the app, while nothing plays. */
    private static final PlayerState EMPTY = new PlayerState(
            "", "", "", null, false, 0, 0, NOTHING_LOVED, 0xFF182D55, 0xFF349DD9, 0);

    boolean isEmpty() {
        return id.isEmpty();
    }

    /** Between 0 and 1. Moves on its own between two updates. */
    float progress() {
        if (duration <= 0) return 0;
        long now = position;
        if (isPlaying) now += SystemClock.elapsedRealtime() - readAt;
        return Math.max(0, Math.min(1, (float) now / duration));
    }

    // ---- Shared by the widgets and the wallpaper ----

    private static final String FILE = "alchemy_player";
    private static volatile PlayerState current;
    private static final List<Runnable> listeners = new CopyOnWriteArrayList<>();

    static void listen(Runnable listener) {
        listeners.add(listener);
    }

    static void forget(Runnable listener) {
        listeners.remove(listener);
    }

    static PlayerState get(Context context) {
        PlayerState known = current;
        if (known == null) current = known = read(context);
        return known;
    }

    /** The player is gone: keeps showing its last song, paused, ready to go on. */
    static void freeze(Context context) {
        PlayerState last = get(context);
        if (!last.isPlaying) return;
        publish(context, new PlayerState(last.id, last.title, last.artist, last.cover, false,
                (long) (last.progress() * last.duration), last.duration, last.loved, last.glass,
                last.liquid, 0));
    }

    /** Null to forget everything. */
    static void set(Context context, Map<String, Object> data) {
        publish(context, data == null ? EMPTY : new PlayerState(
                text(data, "id"),
                text(data, "title"),
                text(data, "artist"),
                (String) data.get("cover"),
                Boolean.TRUE.equals(data.get("playing")),
                number(data, "position", 0),
                number(data, "duration", 0),
                data.get("loved") == null ? NOTHING_LOVED
                        : Boolean.TRUE.equals(data.get("loved")) ? 1 : 0,
                (int) number(data, "glass", EMPTY.glass),
                (int) number(data, "liquid", EMPTY.liquid),
                (int) number(data, "session", 0)));
    }

    private static void publish(Context context, PlayerState state) {
        current = state;
        state.save(context);
        for (Runnable listener : listeners) listener.run();
    }

    private static String text(Map<String, Object> data, String key) {
        Object value = data.get(key);
        return value == null ? "" : value.toString();
    }

    private static long number(Map<String, Object> data, String key, long otherwise) {
        Object value = data.get(key);
        // Colors come as unsigned, too large for an int: keep the lower bits
        return value instanceof Number ? ((Number) value).longValue() : otherwise;
    }

    /** The widgets must have something to show after a restart of the phone. */
    private void save(Context context) {
        context.getSharedPreferences(FILE, Context.MODE_PRIVATE).edit()
                .putString("id", id)
                .putString("title", title)
                .putString("artist", artist)
                .putString("cover", cover)
                .putLong("position", position)
                .putLong("duration", duration)
                .putInt("loved", loved)
                .putInt("glass", glass)
                .putInt("liquid", liquid)
                .apply();
    }

    private static PlayerState read(Context context) {
        SharedPreferences saved = context.getSharedPreferences(FILE, Context.MODE_PRIVATE);
        String id = saved.getString("id", "");
        if (id.isEmpty()) return EMPTY;
        return new PlayerState(id,
                saved.getString("title", ""),
                saved.getString("artist", ""),
                saved.getString("cover", null),
                // This process has just started: whatever played has stopped
                false,
                saved.getLong("position", 0),
                saved.getLong("duration", 0),
                saved.getInt("loved", NOTHING_LOVED),
                saved.getInt("glass", EMPTY.glass),
                saved.getInt("liquid", EMPTY.liquid),
                0);
    }
}
