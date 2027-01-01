package io.github.petitprinc3.alchemy;

import android.content.ContentValues;
import android.database.Cursor;

import java.util.HashMap;
import java.util.Map;

/** One file to download, as the app asks for it and as the database keeps it. */
final class Download {
    static final String TABLE = "Downloads";
    /** In the order of {@link #fromCursor}. */
    static final String[] COLUMNS =
            {"id", "path", "private", "state", "trackId", "title", "image", "url", "meta",
                    "reason"};

    enum State {
        NONE, DOWNLOADING, POST, DONE,
        /** There is no audio to download: another try will not help */
        UNAVAILABLE,
        ERROR;

        boolean isActive() {
            return this == DOWNLOADING || this == POST;
        }

        boolean isFailed() {
            return this == UNAVAILABLE || this == ERROR;
        }

        static State of(int value) {
            return value >= 0 && value < values().length ? values()[value] : ERROR;
        }
    }

    final int id;
    /** Without its extension, except for a podcast */
    final String path;
    /** For the offline mode, as opposed to a file for the user */
    final boolean isPrivate;
    final String trackId;
    final String title;
    final String image;
    /**
     * Address of the episode of a podcast. Of the video to read instead, for a track that YouTube
     * refuses under its own address. Null otherwise.
     */
    final String url;
    /** What to write in the tags, as JSON */
    final String meta;

    volatile State state;
    /** Why there is no audio, see {@link MusicSource.Unavailable}, or null */
    volatile String reason;
    volatile long received;
    volatile long size;

    // Only for the service. After a failure that may not last
    int retries;
    /** Not to be tried before that, on the clock of the service */
    long notBefore;
    /** The user changed their mind while it was read: nothing of it must stay */
    boolean isCancelled;

    private Download(int id, String path, boolean isPrivate, State state, String trackId,
                     String title, String image, String url, String meta, String reason) {
        this.id = id;
        this.path = path;
        this.isPrivate = isPrivate;
        this.state = state;
        this.trackId = trackId;
        this.title = title;
        this.image = image;
        this.url = url;
        this.meta = meta;
        this.reason = reason;
    }

    boolean isEpisode() {
        return trackId != null && trackId.startsWith("ep_");
    }

    static final String VIDEO = "https://music.youtube.com/watch?v=";

    /** What to ask YouTube for, or null for a file that a podcast gives as it is. */
    String video() {
        if (url == null) return trackId;
        return url.startsWith(VIDEO) ? url.substring(VIDEO.length()) : null;
    }

    static Download fromCursor(Cursor cursor) {
        return new Download(cursor.getInt(0), cursor.getString(1), cursor.getInt(2) == 1,
                State.of(cursor.getInt(3)), cursor.getString(4), cursor.getString(5),
                cursor.getString(6), cursor.getString(7), cursor.getString(8),
                cursor.getString(9));
    }

    /** What the app sends becomes a row of the table. */
    static ContentValues toRow(Map<String, Object> data) {
        ContentValues row = new ContentValues();
        row.put("path", (String) data.get("path"));
        row.put("private", Boolean.TRUE.equals(data.get("private")) ? 1 : 0);
        row.put("state", State.NONE.ordinal());
        for (String key : new String[]{"trackId", "title", "image", "url", "meta"}) {
            row.put(key, (String) data.get(key));
        }
        return row;
    }

    HashMap<String, Object> toMap() {
        HashMap<String, Object> map = new HashMap<>();
        map.put("id", id);
        map.put("path", path);
        map.put("private", isPrivate);
        map.put("state", state.ordinal());
        map.put("trackId", trackId);
        map.put("title", title);
        map.put("image", image);
        map.put("isEpisode", isEpisode());
        map.put("reason", reason);
        map.put("video", video());
        return map;
    }
}
