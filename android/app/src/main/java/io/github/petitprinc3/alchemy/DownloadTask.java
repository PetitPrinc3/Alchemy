package io.github.petitprinc3.alchemy;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/**
 * Downloads one file. For the offline mode, the audio is kept as it comes: the player reads it. For
 * the user, it becomes a plain M4A file, with its tags, its cover and its lyrics.
 */
final class DownloadTask extends Thread {
    private static final int REDIRECTS = 8;

    /** Asked to stop, not a failure. */
    private static final class Stopped extends Exception {
    }

    final Download download;
    /** Where the file ends up. Null until it is known. */
    volatile File result;

    private final DownloadService service;
    private final DownloadSettings settings;
    private volatile boolean isStopped;

    DownloadTask(DownloadService service, Download download, DownloadSettings settings) {
        super("download " + download.id);
        this.service = service;
        this.download = download;
        this.settings = settings;
    }

    void cancel() {
        isStopped = true;
    }

    @Override
    public void run() {
        try {
            download();
            download.state = Download.State.DONE;
        } catch (Stopped e) {
            download.state = Download.State.NONE;
        } catch (MusicSource.Unavailable e) {
            service.logger.error("No audio: " + e.getMessage(), download);
            boolean canWork = "network".equals(e.reason) || "blocked".equals(e.reason);
            download.state = canWork ? Download.State.ERROR : Download.State.UNAVAILABLE;
        } catch (Exception e) {
            service.logger.error("Download failed: " + e, download);
            download.state = Download.State.ERROR;
        }
        service.onTaskEnd();
    }

    private void download() throws Exception {
        String video = download.video();
        boolean isForUser = !download.isPrivate && video != null;
        File target = new File(isForUser ? download.path + ".m4a" : download.path);
        result = target;
        if (target.exists()) {
            if (!settings.overwrite) return;
            if (!target.delete()) throw new IOException("Cannot replace " + target);
        }
        File folder = target.getParentFile();
        if (folder == null || !folder.isDirectory() && !folder.mkdirs() && !folder.isDirectory()) {
            throw new IOException("Cannot create the folder of " + target);
        }
        File raw = new File(service.getCacheDir(), download.id + ".part");
        if (video == null) {
            readEpisode(raw);
        } else {
            readTrack(video, raw, !isForUser ? settings.offlineQuality : MusicSource.Quality.AAC);
        }
        download.state = Download.State.POST;
        service.onProgress();
        if (!isForUser) {
            move(raw, target);
            Double loudness = video == null ? null : Loudness.of(video);
            if (loudness != null) service.keepLoudness(target.getName(), loudness);
            return;
        }

        // Next to the final one, so that it only has to be renamed
        File plain = new File(folder, "." + download.id + ".m4a");
        try {
            AudioTags.toPlainMp4(raw, plain);
            JSONObject meta = new JSONObject(download.meta == null ? "{}" : download.meta);
            byte[] cover = readCover(meta);
            boolean hasLyrics = !download.isEpisode()
                    && (settings.lyrics || settings.has("lyrics"));
            JSONObject lyrics = hasLyrics ? readLyrics(meta) : null;
            try {
                AudioTags.write(plain, meta, cover, lyrics, settings);
            } catch (Exception | LinkageError e) {
                service.logger.warn("Tags not written: " + e, download);
            }
            move(plain, target);
            writeExtras(target, meta, cover, lyrics);
        } finally {
            plain.delete();
            raw.delete();
        }
    }

    // ---- Audio ----

    private void readTrack(String id, File to, MusicSource.Quality quality) throws Exception {
        long start = to.length();
        if (start > 0) {
            download.received = start;
            MusicSource.Audio audio = MusicSource.find(id, quality);
            if (audio.size > 0 && start == audio.size) return;
            // Another file than the one it began with
            if (audio.size == 0 || start > audio.size) {
                to.delete();
                start = 0;
            }
        }
        try (RemoteAudio audio = new RemoteAudio(id, quality, start, -1)) {
            download.size = audio.total();
            copy(audio, to, start);
        }
    }

    private void readEpisode(File to) throws Exception {
        long start = to.length();
        HttpURLConnection connection = open(download.url, start);
        try {
            boolean isContinued = connection.getResponseCode() == 206;
            if (!isContinued) start = 0;
            download.size = start + Math.max(0, connection.getContentLength());
            try (InputStream input = connection.getInputStream()) {
                copy(input, to, start);
            }
        } finally {
            connection.disconnect();
        }
    }

    /** Podcasts go through several addresses, from http to https and back: Android stops there. */
    private static HttpURLConnection open(String address, long start) throws IOException {
        URL url = new URL(address);
        for (int i = 0; i < REDIRECTS; i++) {
            HttpURLConnection connection = (HttpURLConnection) url.openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(15_000);
            connection.setReadTimeout(30_000);
            connection.setRequestProperty("User-Agent", "Alchemy");
            connection.setRequestProperty("Accept-Encoding", "identity");
            if (start > 0) connection.setRequestProperty("Range", "bytes=" + start + "-");
            int code = connection.getResponseCode();
            if (code >= 300 && code < 400 && connection.getHeaderField("Location") != null) {
                url = new URL(url, connection.getHeaderField("Location"));
                connection.disconnect();
                continue;
            }
            if (code == 416 && start > 0) {
                connection.disconnect();
                return open(address, 0);
            }
            if (code >= 400) {
                connection.disconnect();
                throw new IOException("HTTP " + code + " for " + url.getHost());
            }
            return connection;
        }
        throw new IOException("Too many redirections");
    }

    private void copy(InputStream input, File to, long start) throws IOException, Stopped {
        try (OutputStream output = new FileOutputStream(to, start > 0)) {
            byte[] buffer = new byte[32768];
            long received = start;
            int count;
            while ((count = input.read(buffer)) != -1) {
                output.write(buffer, 0, count);
                received += count;
                download.received = received;
                if (isStopped) throw new Stopped();
            }
        }
        if (download.size > 0 && to.length() < download.size) {
            throw new IOException("Only " + to.length() + " of " + download.size);
        }
    }

    private static void move(File from, File to) throws IOException {
        if (from.renameTo(to)) return;
        // From one storage to another
        File partial = new File(to.getPath() + ".part");
        try (InputStream input = new FileInputStream(from);
             OutputStream output = new FileOutputStream(partial)) {
            byte[] buffer = new byte[65536];
            int count;
            while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
        }
        if (!partial.renameTo(to)) {
            partial.delete();
            throw new IOException("Cannot write " + to);
        }
        from.delete();
    }

    // ---- What goes with it ----

    private byte[] readCover(JSONObject meta) {
        String address = meta.optString("cover");
        if (address.isEmpty() || !settings.has("art") && !settings.trackCover
                && !settings.albumCover) return null;
        try {
            return read(address);
        } catch (IOException e) {
            service.logger.warn("No cover: " + e, download);
            return null;
        }
    }

    /** The answer of LRCLIB, a free library of lyrics, or null. */
    private JSONObject readLyrics(JSONObject meta) {
        try {
            String address = "https://lrclib.net/api/get?artist_name="
                    + encode(meta.optString("mainArtist")) + "&track_name="
                    + encode(meta.optString("title"));
            int seconds = meta.optInt("duration");
            try {
                if (seconds > 0) return parse(read(address + "&duration=" + seconds));
            } catch (IOException e) {
                // Nothing with this length: any version then
            }
            return parse(read(address));
        } catch (IOException | JSONException e) {
            return null;
        }
    }

    private static JSONObject parse(byte[] data) throws JSONException {
        return new JSONObject(new String(data, StandardCharsets.UTF_8));
    }

    private static String encode(String text) throws IOException {
        return URLEncoder.encode(text, "UTF-8");
    }

    private static byte[] read(String address) throws IOException {
        HttpURLConnection connection = open(address, 0);
        try (InputStream input = connection.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[16384];
            int count;
            while ((count = input.read(buffer)) != -1) out.write(buffer, 0, count);
            return out.toByteArray();
        } finally {
            connection.disconnect();
        }
    }

    private void writeExtras(File target, JSONObject meta, byte[] cover, JSONObject lyrics) {
        String base = download.path;
        File folder = target.getParentFile();
        try {
            if (cover != null && settings.trackCover) write(new File(base + ".jpg"), cover);
            File albumCover = new File(folder, "cover.jpg");
            if (cover != null && settings.albumCover && meta.optBoolean("isInAlbumFolder")
                    && !albumCover.exists()) {
                write(albumCover, cover);
                if (settings.noMedia) new File(folder, ".nomedia").createNewFile();
            }
            String synced = lyrics == null || lyrics.isNull("syncedLyrics")
                    ? "" : lyrics.optString("syncedLyrics");
            if (settings.lyrics && !synced.isEmpty()) {
                write(new File(base + ".lrc"), synced.getBytes(StandardCharsets.UTF_8));
            }
        } catch (IOException e) {
            service.logger.warn("Cover or lyrics not written: " + e, download);
        }
    }

    private static void write(File file, byte[] data) throws IOException {
        try (OutputStream output = new FileOutputStream(file)) {
            output.write(data);
        }
    }
}
