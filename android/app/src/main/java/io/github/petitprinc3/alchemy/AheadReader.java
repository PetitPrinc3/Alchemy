package io.github.petitprinc3.alchemy;

import android.os.Process;
import android.util.Log;

import java.io.IOException;
import java.io.InputStream;
import java.util.ArrayDeque;
import java.util.Deque;

/**
 * Reads the first seconds of what is likely to be played next, one after the other and in the
 * background: finding a track takes a moment, that nobody has to wait for if it is over before they
 * ask. The latest one asked for goes first, as the others are often no longer of any use.
 */
final class AheadReader {
    interface Source {
        /** Finds where the audio is, for whoever asks later. */
        void find(String id, MusicSource.Quality quality)
                throws IOException, MusicSource.Unavailable;

        /** Opens the audio of a track, from its first byte to the last one wanted. */
        InputStream open(String id, MusicSource.Quality quality, long last)
                throws IOException, MusicSource.Unavailable;
    }

    private static final String TAG = "AheadReader";
    private static final int WAITING = 3;

    private static final class Track {
        final String id;
        final MusicSource.Quality quality;
        final boolean isAddressOnly;

        Track(String id, MusicSource.Quality quality, boolean isAddressOnly) {
            this.id = id;
            this.quality = quality;
            this.isAddressOnly = isAddressOnly;
        }
    }

    private final Source source;
    private final Deque<Track> tracks = new ArrayDeque<>();
    private boolean isRunning;

    AheadReader(Source source) {
        this.source = source;
    }

    /** In bytes, more than ten seconds: the time to get the rest. */
    static int enough(MusicSource.Quality quality) {
        return (quality == MusicSource.Quality.LOW ? 112 : 256) * 1024;
    }

    /** @param isAddressOnly not to read anything of it: it costs ten times less */
    synchronized void add(String id, MusicSource.Quality quality, boolean isAddressOnly) {
        tracks.removeIf(track -> track.id.equals(id));
        tracks.addFirst(new Track(id, quality, isAddressOnly));
        if (tracks.size() > WAITING) tracks.removeLast();
        if (isRunning) return;
        isRunning = true;
        new Thread(this::run, "Ahead").start();
    }

    private synchronized Track next() {
        Track track = tracks.pollFirst();
        if (track == null) isRunning = false;
        return track;
    }

    private void run() {
        // Not slower than that: the user may be asking for this very track by now
        Process.setThreadPriority(Process.THREAD_PRIORITY_LESS_FAVORABLE);
        for (Track track = next(); track != null; track = next()) {
            try {
                read(track);
            } catch (MusicSource.Unavailable | IOException | RuntimeException e) {
                // The player will ask again, and say why
                Log.i(TAG, track.id + " is not ready: " + e.getMessage());
            }
        }
    }

    private void read(Track track) throws IOException, MusicSource.Unavailable {
        int enough = enough(track.quality);
        TrackStart known = TrackStart.of(track.id, track.quality);
        if (known != null && known.has(enough - 1)) return;
        if (track.isAddressOnly) {
            source.find(track.id, track.quality);
            return;
        }
        // What is read stays in memory, see TrackStart
        try (InputStream audio = source.open(track.id, track.quality, enough - 1)) {
            byte[] buffer = new byte[16 * 1024];
            while (audio.read(buffer) >= 0) {
                // On its own
            }
        }
    }
}
