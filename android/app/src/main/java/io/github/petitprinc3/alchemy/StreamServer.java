package io.github.petitprinc3.alchemy;

import android.content.Context;
import android.net.ConnectivityManager;
import android.util.Log;

import io.github.petitprinc3.alchemy.surfaces.SurfacesPlugin;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.RandomAccessFile;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

import fi.iki.elonen.NanoHTTPD;

/**
 * The address that the player reads from: {@code http://127.0.0.1:.../?id=...}. It gives the
 * downloaded file if there is one, the audio from the network otherwise. The player does not have to
 * know: a download works at once, and an expired address is replaced without it noticing.
 *
 * <p>Every app of the phone shares the same ports. Android picks a free one, as another version of
 * Alchemy may already hold the one we would like, and answer in our place. The address also has a
 * part that only this app knows, so that no other can read from here.
 */
public class StreamServer {
    private static final String TAG = "StreamServer";
    private static final String HOST = "127.0.0.1";
    private static final String TEXT = "text/plain";
    /** Of a track that comes from another service, and still has to be found. */
    private static final String WAITING = "find_";

    /** What is being played, to show it. */
    static final class StreamInfo {
        final String format;
        final int kbps;
        final long size;
        final boolean isOffline;
        /** Why it cannot be played, or null. See {@link MusicSource.Unavailable} */
        final String error;
        /** The same with everything that is known, for the log. Without an error, what it took */
        final String details;

        StreamInfo(String format, int kbps, long size, boolean isOffline) {
            this(format, kbps, size, isOffline, null);
        }

        StreamInfo(String format, int kbps, long size, boolean isOffline, String details) {
            this.format = format;
            this.kbps = kbps;
            this.size = size;
            this.isOffline = isOffline;
            this.details = details;
            error = null;
        }

        StreamInfo(String error, String details) {
            format = null;
            kbps = 0;
            size = 0;
            isOffline = false;
            this.error = error;
            this.details = details;
        }

        HashMap<String, Object> toMap() {
            HashMap<String, Object> map = new HashMap<>();
            map.put("format", format);
            map.put("kbps", kbps);
            map.put("size", size);
            map.put("isOffline", isOffline);
            map.put("error", error);
            map.put("details", details);
            return map;
        }
    }

    final Map<String, StreamInfo> streams = new ConcurrentHashMap<>();
    /** Where to read the tracks that YouTube refuses under their own address. */
    private final Map<String, String> others = new ConcurrentHashMap<>();
    private final File offline;
    private final AgeLimited ageLimited;
    private final Context context;
    private final String secret = UUID.randomUUID().toString();
    private final AheadReader ahead = new AheadReader(new AheadReader.Source() {
        @Override
        public void find(String id, MusicSource.Quality quality) throws MusicSource.Unavailable {
            MusicSource.find(id, quality);
        }

        @Override
        public InputStream open(String id, MusicSource.Quality quality, long last)
                throws IOException, MusicSource.Unavailable {
            return new TrackAudio(id, quality, 0, last);
        }
    });
    private final TrackQualities qualities;
    private WebServer server;

    StreamServer(Context context, File offline) {
        this.context = context;
        this.offline = offline;
        ageLimited = new AgeLimited(context, new File(context.getCacheDir(), "account"));
        ConnectivityManager networks = context.getSystemService(ConnectivityManager.class);
        qualities = new TrackQualities(networks::isActiveNetworkMetered);
    }

    /** @return where it answers, to be followed by {@code ?id=...} */
    String start() throws IOException {
        server = new WebServer();
        server.start();
        Thread first = new Thread(MusicSource::warmUp, "First track");
        first.setPriority(Thread.MIN_PRIORITY);
        first.start();
        return "http://" + HOST + ":" + server.getListeningPort() + "/" + secret + "/";
    }

    void stop() {
        if (server != null) server.stop();
    }

    /** See {@link AheadReader}. Not what is on the phone, nor what YouTube refuses under this name. */
    void prepare(String id, boolean isAddressOnly) {
        if (new File(offline, id).isFile() || others.containsKey(id)) return;
        ahead.add(id, qualities.of(id), isAddressOnly);
    }

    /** What the user chose for each kind of network. The queue has to be read again after that. */
    void setQualities(boolean isLowOnWifi, boolean isLowOnMobile) {
        qualities.set(isLowOnWifi, isLowOnMobile);
    }

    void forgetOther(String id) {
        others.remove(id);
    }

    /** What only its audio tells about a track with an age limit, once the player has it. */
    void awaitAgeLimited(String video, long patience) {
        ageLimited.await(video, patience);
    }

    private class WebServer extends NanoHTTPD {
        WebServer() {
            super(HOST, 0);
        }

        @Override
        public Response serve(IHTTPSession session) {
            if (session.getMethod() != Method.GET && session.getMethod() != Method.HEAD) {
                return newFixedLengthResponse(Response.Status.METHOD_NOT_ALLOWED, TEXT, "GET only");
            }
            if (!session.getUri().startsWith("/" + secret)) {
                return newFixedLengthResponse(Response.Status.FORBIDDEN, TEXT, "Not for you");
            }
            String id = parameter(session, "id");
            // Also the name of a file: nothing that could lead out of its folder
            if (id == null || !id.matches("[\\w.=-]+") || id.contains("..")) {
                return newFixedLengthResponse(Response.Status.BAD_REQUEST, TEXT, "Which track?");
            }
            // The player goes on with the first name of a track, even once it is found
            String waiting = id;
            if (id.startsWith(WAITING)) {
                try {
                    id = SurfacesPlugin.findTrack(waiting);
                } catch (IOException e) {
                    Log.w(TAG, "Not looked for: " + waiting, e);
                    streams.put(waiting, new StreamInfo("network", "Not looked for: " + e));
                    return newFixedLengthResponse(Response.Status.INTERNAL_ERROR, TEXT, "network");
                }
                if (id == null) {
                    streams.put(waiting, new StreamInfo("gone", "Not found on YouTube Music"));
                    return newFixedLengthResponse(Response.Status.NOT_FOUND, TEXT, "missing");
                }
            }
            long start = 0;
            long end = -1;
            String range = session.getHeaders().get("range");
            boolean isPartial = range != null && range.startsWith("bytes=");
            if (isPartial) {
                String[] ends = range.substring(6).split(",")[0].trim().split("-", 2);
                try {
                    start = ends[0].isEmpty() ? 0 : Long.parseLong(ends[0].trim());
                    if (ends.length > 1 && !ends[1].trim().isEmpty()) {
                        end = Long.parseLong(ends[1].trim());
                    }
                } catch (NumberFormatException e) {
                    isPartial = false;
                }
            }
            File file = new File(offline, id);
            try {
                return file.isFile()
                        ? fromDevice(id, file, start, end, isPartial)
                        : fromNetwork(id, start, end, isPartial);
            } catch (MusicSource.Unavailable e) {
                Log.w(TAG, "No audio for " + id + ": " + e.getMessage());
                fail(waiting, id, e.reason, e.getMessage());
                return newFixedLengthResponse(Response.Status.NOT_FOUND, TEXT, e.reason);
            } catch (IOException e) {
                Log.w(TAG, "Could not read " + id, e);
                fail(waiting, id, "network", "Not read: " + e);
                return newFixedLengthResponse(Response.Status.INTERNAL_ERROR, TEXT, "network");
            }
        }

        private void fail(String asked, String id, String reason, String details) {
            StreamInfo info = new StreamInfo(reason, details);
            streams.put(asked, info);
            streams.put(id, info);
        }

        private String parameter(IHTTPSession session, String name) {
            List<String> values = session.getParameters().get(name);
            return values == null || values.isEmpty() ? null : values.get(0);
        }

        private Response fromDevice(String id, File file, long start, long end, boolean isPartial)
                throws IOException {
            long size = file.length();
            if (start >= size) return outOfRange(size);
            String mimeType = AudioFiles.mimeTypeOf(file);
            long last = end < 0 || end >= size ? size - 1 : end;
            streams.put(id, new StreamInfo(AudioFiles.nameOf(mimeType), 0, size, true));
            return answer(new FilePart(file, start), mimeType, start, last, size, isPartial);
        }

        private Response fromNetwork(String id, long start, long end, boolean isPartial)
                throws IOException, MusicSource.Unavailable {
            MusicSource.Quality quality = qualities.of(id);
            String other = others.get(id);
            String video = other == null ? id : other;
            // The player comes back for each part: YouTube already refused it to nobody in particular
            AgeLimited.Sound known = ageLimited.ready(video, quality);
            if (known != null) return fromAccount(id, known, start, end, isPartial);
            try {
                return fromVideo(id, video, quality, start, end, isPartial);
            } catch (MusicSource.Unavailable e) {
                if (!e.isRefusal()) throw e;
                String found = findOther(id, e.reason, other);
                if (found == null) {
                    if (!e.isAboutAge() || !AgeLimited.isOn(context)) throw e;
                    video = id;
                } else {
                    Log.i(TAG, "No audio for " + id + ", " + e.reason + ": read from " + found);
                    others.put(id, found);
                    try {
                        return fromVideo(id, found, quality, start, end, isPartial);
                    } catch (MusicSource.Unavailable again) {
                        // Chosen by the user, with an age limit of its own
                        if (!again.isAboutAge() || !AgeLimited.isOn(context)) throw again;
                        video = found;
                    }
                }
            }
            return fromAccount(id, ageLimited.find(video, quality), start, end, isPartial);
        }

        private Response fromAccount(String id, AgeLimited.Sound sound, long start, long end,
                                     boolean isPartial) throws IOException {
            long size = sound.file.length();
            if (start >= size) return outOfRange(size);
            long last = end < 0 || end >= size ? size - 1 : end;
            streams.put(id, new StreamInfo(AudioFiles.nameOf(sound.mimeType), sound.kbps, size,
                    false));
            return answer(new FilePart(sound.file, start), sound.mimeType, start, last, size,
                    isPartial);
        }

        /** Another video of the same track, or null. */
        private String findOther(String id, String reason, String refused) {
            try {
                return SurfacesPlugin.findOther(id, reason, refused);
            } catch (IOException e) {
                Log.w(TAG, "No other version looked for: " + id, e);
                return null;
            }
        }

        private Response fromVideo(String id, String video, MusicSource.Quality quality, long start,
                                   long end, boolean isPartial)
                throws IOException, MusicSource.Unavailable {
            TrackAudio audio = new TrackAudio(video, quality, start, end);
            // The player comes back for the rest: only its first request was waited for
            StreamInfo known = streams.get(id);
            String timing = start > 0 && known != null ? known.details : audio.timing();
            streams.put(id, new StreamInfo(audio.audio().format, audio.audio().kbps, audio.total(),
                    false, timing));
            return answer(audio, audio.audio().mimeType, start, audio.end(), audio.total(),
                    isPartial);
        }

        private Response answer(InputStream data, String mimeType, long start, long last,
                                long total, boolean isPartial) {
            Response response = newFixedLengthResponse(
                    isPartial ? Response.Status.PARTIAL_CONTENT : Response.Status.OK,
                    mimeType, data, last - start + 1);
            if (isPartial) {
                response.addHeader("Content-Range", "bytes " + start + "-" + last + "/" + total);
            }
            response.addHeader("Accept-Ranges", "bytes");
            return response;
        }

        private Response outOfRange(long size) {
            Response response = newFixedLengthResponse(
                    Response.Status.RANGE_NOT_SATISFIABLE, TEXT, "");
            response.addHeader("Content-Range", "bytes */" + size);
            return response;
        }
    }

    private static final class FilePart extends InputStream {
        private final RandomAccessFile file;

        FilePart(File source, long start) throws IOException {
            file = new RandomAccessFile(source, "r");
            file.seek(start);
        }

        @Override
        public int read() throws IOException {
            return file.read();
        }

        @Override
        public int read(byte[] buffer, int offset, int length) throws IOException {
            return file.read(buffer, offset, length);
        }

        @Override
        public void close() throws IOException {
            file.close();
        }
    }
}
