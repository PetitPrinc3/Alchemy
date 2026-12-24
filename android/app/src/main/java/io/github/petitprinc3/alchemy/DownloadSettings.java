package io.github.petitprinc3.alchemy;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.HashSet;
import java.util.Set;

/** The settings of the app that matter to downloads. */
final class DownloadSettings {
    final int threads;
    final boolean overwrite;
    /** An .lrc file next to each track */
    final boolean lyrics;
    final boolean trackCover;
    final boolean albumCover;
    final boolean noMedia;
    final MusicSource.Quality offlineQuality;
    private final Set<String> tags = new HashSet<>();

    DownloadSettings(JSONObject json) throws JSONException {
        threads = Math.max(1, json.optInt("downloadThreads", 2));
        overwrite = json.optBoolean("overwriteDownload");
        lyrics = json.optBoolean("downloadLyrics", true);
        trackCover = json.optBoolean("trackCover");
        albumCover = json.optBoolean("albumCover", true);
        noMedia = json.optBoolean("nomediaFiles");
        offlineQuality = "LOW".equals(json.optString("offlineQuality"))
                ? MusicSource.Quality.LOW : MusicSource.Quality.HIGH;
        JSONArray wanted = json.optJSONArray("tags");
        for (int i = 0; wanted != null && i < wanted.length(); i++) tags.add(wanted.getString(i));
    }

    /** Whether to write a tag: "title", "album", "art"... */
    boolean has(String tag) {
        return tags.contains(tag);
    }
}
