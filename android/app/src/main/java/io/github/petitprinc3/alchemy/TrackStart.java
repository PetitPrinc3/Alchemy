package io.github.petitprinc3.alchemy;

import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * The beginning of a track, kept in memory. The player reads the next one ahead, then a second player
 * asks for it again to fade into it: it must not come twice from the network, nor late.
 */
final class TrackStart {
    /** More than a minute of the best quality */
    static final int LIMIT = 1536 * 1024;
    /** The one that plays, the next one, and what was just looked at */
    private static final int KEPT = 6;

    private static final Map<String, TrackStart> starts =
            new LinkedHashMap<String, TrackStart>(8, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, TrackStart> eldest) {
                    return size() > KEPT;
                }
            };

    final MusicSource.Audio audio;
    /** Size of the whole track */
    final long total;
    private byte[] data = new byte[64 * 1024];
    private int length;

    private TrackStart(MusicSource.Audio audio, long total) {
        this.audio = audio;
        this.total = total;
    }

    private static String key(String id, MusicSource.Quality quality) {
        return quality + " " + id;
    }

    /** @return null if nothing of it was read lately */
    static TrackStart of(String id, MusicSource.Quality quality) {
        synchronized (starts) {
            return starts.get(key(id, quality));
        }
    }

    static TrackStart keep(String id, MusicSource.Quality quality, MusicSource.Audio audio,
                           long total) {
        synchronized (starts) {
            TrackStart known = starts.get(key(id, quality));
            // Another file: what is known of the former one is of no use
            if (known != null && known.total == total
                    && known.audio.mimeType.equals(audio.mimeType)) return known;
            TrackStart start = new TrackStart(audio, total);
            starts.put(key(id, quality), start);
            return start;
        }
    }

    static void forget(String id, MusicSource.Quality quality) {
        synchronized (starts) {
            starts.remove(key(id, quality));
        }
    }

    synchronized boolean has(long position) {
        return position < length;
    }

    /** @return how much was copied, 0 if it does not go that far */
    synchronized int read(long position, byte[] buffer, int offset, int count) {
        if (position >= length) return 0;
        int read = (int) Math.min(count, length - position);
        System.arraycopy(data, (int) position, buffer, offset, read);
        return read;
    }

    /** Keeps what follows what it has. The rest is not for it. */
    synchronized void add(long position, byte[] buffer, int offset, int count) {
        if (position > length || position + count <= length || length >= LIMIT) return;
        int known = (int) (length - position);
        int added = Math.min(count - known, LIMIT - length);
        if (length + added > data.length) {
            data = Arrays.copyOf(data, Math.min(LIMIT, Math.max(length + added, data.length * 2)));
        }
        System.arraycopy(buffer, offset + known, data, length, added);
        length += added;
    }
}
