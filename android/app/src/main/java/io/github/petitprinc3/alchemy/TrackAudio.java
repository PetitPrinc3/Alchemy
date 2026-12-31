package io.github.petitprinc3.alchemy;

import java.io.IOException;
import java.io.InputStream;

/** Reads a part of the audio of a track: what is in memory first, then the network. */
final class TrackAudio extends InputStream {
    private final String id;
    private final MusicSource.Quality quality;
    private final TrackStart start;
    private final long end;
    private long position;
    /** Null as long as the beginning is enough */
    private RemoteAudio remote;

    /**
     * @param first first byte
     * @param last  last byte, or -1 for all of it
     */
    TrackAudio(String id, MusicSource.Quality quality, long first, long last)
            throws IOException, MusicSource.Unavailable {
        this.id = id;
        this.quality = quality;
        TrackStart known = TrackStart.of(id, quality);
        if (known == null || !known.has(first)) {
            remote = new RemoteAudio(id, quality, first, last,
                    RemoteAudio.Patience.PLAYER);
            known = TrackStart.keep(id, quality, remote.audio(), remote.total());
        }
        start = known;
        position = first;
        end = last < 0 || last >= start.total ? start.total - 1 : last;
    }

    MusicSource.Audio audio() {
        return start.audio;
    }

    /** What it took to have its first byte, for the log. */
    String timing() {
        return remote == null ? "ready" : remote.timing();
    }

    long total() {
        return start.total;
    }

    long end() {
        return end;
    }

    @Override
    public int read() throws IOException {
        byte[] one = new byte[1];
        return read(one, 0, 1) < 0 ? -1 : one[0] & 0xff;
    }

    @Override
    public int read(byte[] buffer, int offset, int length) throws IOException {
        if (length == 0) return 0;
        if (position > end) return -1;
        int count = remote != null ? 0
                : start.read(position, buffer, offset, (int) Math.min(length, end - position + 1));
        if (count == 0) {
            if (remote == null) open();
            count = remote.read(buffer, offset, length);
            if (count <= 0) return count;
            start.add(position, buffer, offset, count);
        }
        position += count;
        return count;
    }

    private void open() throws IOException {
        try {
            remote = new RemoteAudio(id, quality, position, end,
                    RemoteAudio.Patience.PLAYER);
        } catch (MusicSource.Unavailable e) {
            throw new IOException(e);
        }
        if (remote.total() == start.total) return;
        // Not the file that it began with: the player asks again, and gets it from its beginning
        TrackStart.forget(id, quality);
        throw new IOException("The file of " + id + " changed");
    }

    @Override
    public void close() {
        if (remote != null) remote.close();
    }
}
