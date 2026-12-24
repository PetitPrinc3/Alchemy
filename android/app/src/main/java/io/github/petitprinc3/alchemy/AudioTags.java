package io.github.petitprinc3.alchemy;

import android.media.MediaCodec;
import android.media.MediaExtractor;
import android.media.MediaFormat;
import android.media.MediaMuxer;

import org.jaudiotagger.audio.AudioFile;
import org.jaudiotagger.audio.AudioFileIO;
import org.jaudiotagger.tag.FieldKey;
import org.jaudiotagger.tag.Tag;
import org.jaudiotagger.tag.TagOptionSingleton;
import org.jaudiotagger.tag.mp4.Mp4Tag;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.nio.ByteBuffer;

/** Makes a file that any player shows with its title and its cover. */
final class AudioTags {
    private static final int BUFFER = 512 * 1024;

    private AudioTags() {
    }

    /**
     * YouTube cuts its files in fragments, made for streaming: many players and every tag editor
     * want them whole. The sound itself is copied as it is.
     */
    static void toPlainMp4(File from, File to) throws IOException {
        MediaExtractor extractor = new MediaExtractor();
        MediaMuxer muxer = null;
        try {
            extractor.setDataSource(from.getPath());
            MediaFormat format = null;
            for (int i = 0; i < extractor.getTrackCount() && format == null; i++) {
                MediaFormat candidate = extractor.getTrackFormat(i);
                String type = candidate.getString(MediaFormat.KEY_MIME);
                if (type == null || !type.startsWith("audio/")) continue;
                extractor.selectTrack(i);
                format = candidate;
            }
            if (format == null) throw new IOException("No sound in " + from);
            muxer = new MediaMuxer(to.getPath(), MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4);
            int track = muxer.addTrack(format);
            muxer.start();
            ByteBuffer buffer = ByteBuffer.allocateDirect(BUFFER);
            MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
            int size;
            while ((size = extractor.readSampleData(buffer, 0)) >= 0) {
                info.set(0, size, Math.max(0, extractor.getSampleTime()),
                        MediaCodec.BUFFER_FLAG_KEY_FRAME);
                muxer.writeSampleData(track, buffer, info);
                extractor.advance();
            }
            muxer.stop();
        } catch (IllegalStateException | IllegalArgumentException e) {
            throw new IOException("Not converted", e);
        } finally {
            extractor.release();
            if (muxer != null) {
                try {
                    muxer.release();
                } catch (IllegalStateException ignored) {
                    // Failed before it could start
                }
            }
        }
    }

    static void write(File file, JSONObject meta, byte[] cover, JSONObject lyrics,
                      DownloadSettings settings) throws Exception {
        TagOptionSingleton.getInstance().setAndroid(true);
        AudioFile audio = AudioFileIO.read(file);
        Tag tag = audio.getTagOrCreateAndSetDefault();
        put(tag, settings, "title", FieldKey.TITLE, meta.optString("title"));
        put(tag, settings, "album", FieldKey.ALBUM, meta.optString("album"));
        put(tag, settings, "artist", FieldKey.ARTIST, meta.optString("artist"));
        put(tag, settings, "albumArtist", FieldKey.ALBUM_ARTIST, meta.optString("albumArtist"));
        put(tag, settings, "track", FieldKey.TRACK, number(meta, "track"));
        put(tag, settings, "trackTotal", FieldKey.TRACK_TOTAL, number(meta, "trackTotal"));
        put(tag, settings, "disc", FieldKey.DISC_NO, number(meta, "disc"));
        put(tag, settings, "date", FieldKey.YEAR, meta.optString("year"));
        if (lyrics != null) {
            String text = lyrics.isNull("plainLyrics") ? "" : lyrics.optString("plainLyrics");
            put(tag, settings, "lyrics", FieldKey.LYRICS, text);
        }
        if (cover != null && settings.has("art") && tag instanceof Mp4Tag) {
            tag.setField(((Mp4Tag) tag).createArtworkField(cover));
        }
        audio.commit();
    }

    private static String number(JSONObject meta, String key) {
        int value = meta.optInt(key);
        return value > 0 ? Integer.toString(value) : "";
    }

    private static void put(Tag tag, DownloadSettings settings, String name, FieldKey key,
                            String value) throws Exception {
        if (settings.has(name) && !value.isEmpty()) tag.setField(key, value);
    }
}
