package io.github.petitprinc3.alchemy;

import android.os.SystemClock;

import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.net.HttpURLConnection;
import java.net.URL;

/**
 * Reads a part of the audio of a track, over as many requests as it takes: the servers slow down who
 * asks for a whole file at once, and an address can stop working halfway.
 */
final class RemoteAudio extends InputStream {
    /** Asked for at once */
    static final int PART = 2 * 1024 * 1024;
    private static final int ATTEMPTS = 3;
    /**
     * YouTube can refuse an address in the first seconds of its life, the time of an advertisement on
     * its site. After that, a refusal is final. In milliseconds.
     */
    private static final long SETTLED = 10_000;

    /** How long to wait before each new attempt, in milliseconds. */
    enum Patience {
        /** The player gives up after 8 seconds, then asks again. Short at first: somebody listens */
        PLAYER(300, 700, 1_500, 3_000),
        DOWNLOAD(2_000, 4_000, 8_000, 15_000);

        private final long[] waits;

        Patience(long... waits) {
            this.waits = waits;
        }
    }

    private final String id;
    private final MusicSource.Quality quality;
    private final Patience patience;
    private MusicSource.Audio audio;
    /** 0 as long as it is unknown */
    private long total;
    private final long end;
    private long position;
    /** What it took before the first byte, for the log */
    private final String timing;
    private int refusals;

    private HttpURLConnection connection;
    private InputStream part;
    private long partEnd;

    /**
     * @param start first byte
     * @param end   last byte, or -1 for all of it
     */
    RemoteAudio(String id, MusicSource.Quality quality, long start, long end, Patience patience)
            throws IOException, MusicSource.Unavailable {
        this.id = id;
        this.quality = quality;
        this.patience = patience;
        long since = SystemClock.elapsedRealtime();
        audio = MusicSource.find(id, quality);
        long found = SystemClock.elapsedRealtime();
        position = start;
        partEnd = end < 0 ? start + PART - 1 : Math.min(end, start + PART - 1);
        open();
        timing = "address " + (found - since) + " ms, audio "
                + (SystemClock.elapsedRealtime() - found) + " ms"
                + (refusals == 0 ? "" : ", refused " + refusals + " times");
        total = audio.size > 0 ? audio.size : lengthOf(connection);
        this.end = end < 0 || end >= total ? total - 1 : end;
    }

    MusicSource.Audio audio() {
        return audio;
    }

    String timing() {
        return timing;
    }

    long total() {
        return total;
    }

    long end() {
        return end;
    }

    /** "bytes 0-1023/4061711" */
    private static long lengthOf(HttpURLConnection connection) {
        String range = connection.getHeaderField("Content-Range");
        int slash = range == null ? -1 : range.lastIndexOf('/');
        if (slash >= 0) {
            try {
                return Long.parseLong(range.substring(slash + 1).trim());
            } catch (NumberFormatException ignored) {
                // "*": unknown
            }
        }
        String length = connection.getHeaderField("Content-Length");
        return length == null ? 0 : Long.parseLong(length);
    }

    private void open() throws IOException, MusicSource.Unavailable {
        for (int attempt = 0; ; attempt++) {
            closePart();
            IOException error;
            int code = 0;
            try {
                HttpURLConnection request = (HttpURLConnection) new URL(audio.url).openConnection();
                request.setConnectTimeout(15_000);
                request.setReadTimeout(20_000);
                request.setRequestProperty("User-Agent", audio.userAgent());
                // Compressed, the positions would mean nothing
                request.setRequestProperty("Accept-Encoding", "identity");
                request.setRequestProperty("Range", "bytes=" + position + "-" + partEnd);
                code = request.getResponseCode();
                if (code == 206 || (code == 200 && position == 0)) {
                    connection = request;
                    part = request.getInputStream();
                    return;
                }
                request.disconnect();
                error = new IOException("HTTP " + code + " from an address given "
                        + audio.age() / 1000 + " s ago, attempt " + (attempt + 1));
            } catch (IOException e) {
                error = e;
            }
            // Expired, or given to another network. A more recent one only needs time, and the one
            // that would replace it would need as much
            if (code != 0) refusals++;
            boolean isDead = code != 0 && audio.age() > SETTLED;
            if (isDead) MusicSource.forget(id, audio);
            // 416: past the end
            if (code == 416 || attempt == patience.waits.length) throw error;
            if (isDead) {
                replace();
            } else if (code != 0 || patience == Patience.DOWNLOAD) {
                sleep(patience.waits[attempt]);
            }
        }
    }

    private void replace() throws IOException, MusicSource.Unavailable {
        MusicSource.Audio other = MusicSource.find(id, quality);
        if (total > 0 && other.size > 0 && other.size != total) {
            throw new IOException("The file of " + id + " changed");
        }
        audio = other;
    }

    private static void sleep(long time) throws IOException {
        try {
            Thread.sleep(time);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("Asked to stop");
        }
    }

    @Override
    public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 0xff;
    }

    @Override
    public int read(byte[] buffer, int offset, int length) throws IOException {
        if (length == 0) return 0;
        for (int attempt = 0; attempt < ATTEMPTS; attempt++) {
            if (position > end) return -1;
            if (part == null || position > partEnd) {
                partEnd = Math.min(end, position + PART - 1);
                try {
                    open(); // Has its own attempts
                } catch (MusicSource.Unavailable e) {
                    throw new IOException(e);
                }
            }
            try {
                int count = part.read(buffer, offset,
                        (int) Math.min(length, end - position + 1));
                if (count > 0) {
                    position += count;
                    return count;
                }
                // Shorter than announced: asks for the rest
                closePart();
            } catch (IOException e) {
                closePart();
                if (attempt == ATTEMPTS - 1) throw e;
            }
        }
        throw new IOException("Nothing more at " + position + " of " + total);
    }

    private void closePart() {
        if (part != null) {
            try {
                part.close();
            } catch (IOException ignored) {
                // Nothing left to do with it
            }
            part = null;
        }
        if (connection != null) {
            connection.disconnect();
            connection = null;
        }
    }

    @Override
    public void close() {
        closePart();
    }
}
