package io.github.petitprinc3.alchemy;

import java.io.IOException;
import java.io.InputStream;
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

    private final String id;
    private final MusicSource.Quality quality;
    private MusicSource.Audio audio;
    private final long total;
    private final long end;
    private long position;

    private HttpURLConnection connection;
    private InputStream part;
    private long partEnd;

    /**
     * @param start first byte
     * @param end   last byte, or -1 for all of it
     */
    RemoteAudio(String id, MusicSource.Quality quality, long start, long end)
            throws IOException, MusicSource.Unavailable {
        this.id = id;
        this.quality = quality;
        audio = MusicSource.find(id, quality);
        position = start;
        partEnd = end < 0 ? start + PART - 1 : Math.min(end, start + PART - 1);
        open();
        total = audio.size > 0 ? audio.size : lengthOf(connection);
        this.end = end < 0 || end >= total ? total - 1 : end;
    }

    MusicSource.Audio audio() {
        return audio;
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
        IOException error = null;
        for (int attempt = 0; attempt < ATTEMPTS; attempt++) {
            closePart();
            try {
                HttpURLConnection request = (HttpURLConnection) new URL(audio.url).openConnection();
                request.setConnectTimeout(15_000);
                request.setReadTimeout(20_000);
                request.setRequestProperty("User-Agent", audio.userAgent());
                // Compressed, the positions would mean nothing
                request.setRequestProperty("Accept-Encoding", "identity");
                request.setRequestProperty("Range", "bytes=" + position + "-" + partEnd);
                int code = request.getResponseCode();
                if (code == 206 || (code == 200 && position == 0)) {
                    connection = request;
                    part = request.getInputStream();
                    return;
                }
                request.disconnect();
                error = new IOException("HTTP " + code);
                if (code == 416) throw error; // Past the end
                // Expired, or given to another network
                MusicSource.forget(id);
                audio = MusicSource.find(id, quality);
            } catch (IOException e) {
                error = e;
            }
        }
        throw error;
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
            try {
                if (part == null || position > partEnd) {
                    partEnd = Math.min(end, position + PART - 1);
                    open();
                }
                int count = part.read(buffer, offset,
                        (int) Math.min(length, end - position + 1));
                if (count > 0) {
                    position += count;
                    return count;
                }
                // Shorter than announced: asks for the rest
                closePart();
            } catch (MusicSource.Unavailable e) {
                throw new IOException(e);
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
