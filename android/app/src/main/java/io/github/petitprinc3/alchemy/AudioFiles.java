package io.github.petitprinc3.alchemy;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;

/** Recognizes an audio file by what it starts with: downloads have no extension. */
final class AudioFiles {
    static final String AAC = "audio/mp4";
    static final String WEBM = "audio/webm";
    static final String OGG = "audio/ogg";
    static final String FLAC = "audio/flac";
    static final String MP3 = "audio/mpeg";

    private AudioFiles() {
    }

    static String mimeTypeOf(File file) throws IOException {
        byte[] head = new byte[12];
        try (InputStream input = new FileInputStream(file)) {
            int read = 0;
            int count;
            while (read < head.length && (count = input.read(head, read, head.length - read)) > 0) {
                read += count;
            }
        }
        return mimeTypeOf(head);
    }

    static String mimeTypeOf(byte[] head) {
        if (startsWith(head, 4, "ftyp")) return AAC;
        if (startsWith(head, 0, "\032E\337\243")) return WEBM;
        if (startsWith(head, 0, "OggS")) return OGG;
        if (startsWith(head, 0, "fLaC")) return FLAC;
        return MP3;
    }

    private static boolean startsWith(byte[] data, int offset, String text) {
        if (data.length < offset + text.length()) return false;
        for (int i = 0; i < text.length(); i++) {
            if ((data[offset + i] & 0xff) != text.charAt(i)) return false;
        }
        return true;
    }

    static String nameOf(String mimeType) {
        switch (mimeType) {
            case AAC:
                return "AAC";
            case WEBM:
            case OGG:
                return "Opus";
            case FLAC:
                return "FLAC";
            default:
                return "MP3";
        }
    }
}
