package io.github.petitprinc3.alchemy.surfaces;

import android.content.ContentUris;
import android.content.Context;
import android.os.ParcelFileDescriptor;
import android.provider.MediaStore;

import java.io.FileInputStream;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.channels.FileChannel;
import java.nio.charset.StandardCharsets;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * How loud a music file is, when the program that made it wrote it there. The tag has the same name
 * in every format, so the ends of the file are searched for it rather than read format by format.
 */
final class ReplayGain {
    private static final int HEAD = 1 << 20;
    /** Some formats write their tags at the end. */
    private static final int TAIL = 1 << 19;

    /** Levels that a gain of 0 stands for, in LUFS */
    private static final double REPLAY_GAIN = -18;
    private static final double R128 = -23;

    private static final Pattern GAIN = Pattern.compile(
            "replaygain_track_gain[^-+\\d]{0,40}([-+]?\\d{1,2}(?:[.,]\\d+)?) ?dB",
            Pattern.CASE_INSENSITIVE);
    /** Of Opus files, in 256ths of a decibel */
    private static final Pattern OPUS = Pattern.compile("R128_TRACK_GAIN=(-?\\d{1,5})");

    private ReplayGain() {
    }

    /** @return the loudness of a file of the phone, in LUFS, or null if it does not say */
    static Double loudness(Context context, long id) {
        try (ParcelFileDescriptor file = context.getContentResolver().openFileDescriptor(
                ContentUris.withAppendedId(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id), "r")) {
            if (file == null) return null;
            try (FileInputStream input = new FileInputStream(file.getFileDescriptor())) {
                FileChannel channel = input.getChannel();
                long size = channel.size();
                Double found = parse(read(channel, 0, (int) Math.min(size, HEAD)));
                if (found != null || size <= HEAD) return found;
                long start = Math.max(HEAD, size - TAIL);
                return parse(read(channel, start, (int) (size - start)));
            }
        } catch (IOException | RuntimeException e) {
            return null; // Removed meanwhile, or not ours to read
        }
    }

    private static byte[] read(FileChannel channel, long start, int length) throws IOException {
        ByteBuffer buffer = ByteBuffer.allocate(length);
        while (buffer.hasRemaining() && channel.read(buffer, start + buffer.position()) > 0) {
            // Until it is full
        }
        return buffer.array();
    }

    static Double parse(byte[] data) {
        // Without its zeros, a text in UTF-16 reads like the others
        byte[] text = new byte[data.length];
        int length = 0;
        for (byte b : data) {
            if (b != 0) text[length++] = b;
        }
        String all = new String(text, 0, length, StandardCharsets.ISO_8859_1);
        Matcher gain = GAIN.matcher(all);
        if (gain.find()) {
            return REPLAY_GAIN - Double.parseDouble(gain.group(1).replace(',', '.'));
        }
        Matcher opus = OPUS.matcher(all);
        return opus.find() ? R128 - Integer.parseInt(opus.group(1)) / 256.0 : null;
    }
}
