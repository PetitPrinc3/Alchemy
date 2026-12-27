package io.github.petitprinc3.alchemy;

import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * How loud the tracks are, as YouTube measured them. It says so along with the addresses of their
 * audio: nothing more is asked for it.
 */
final class Loudness {
    /** Where YouTube says it */
    static final String PLAYER = "/youtubei/v1/player";
    private static final int REMEMBERED = 1000;
    private static final Pattern VIDEO =
            Pattern.compile("\"videoDetails\":\\s*\\{\\s*\"videoId\":\\s*\"([\\w-]{11})\"");
    /**
     * In LUFS, under its present name or the one before. The one of the video as a whole: each of its
     * dubbed versions has its own.
     */
    private static final Pattern LEVEL = Pattern.compile("\"audioConfig\":\\s*\\{[^{}]*?"
            + "\"(?:trackAbsoluteLoudnessLkfs|perceptualLoudnessDb)\":\\s*(-?\\d+(?:\\.\\d+)?)");

    private static final Map<String, Double> known =
            Collections.synchronizedMap(new LinkedHashMap<String, Double>() {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, Double> eldest) {
                    return size() > REMEMBERED;
                }
            });

    private Loudness() {
    }

    /** Reads an answer of YouTube, on its way to the extractor. */
    static void read(String url, String answer) {
        if (!url.contains(PLAYER)) return;
        Matcher level = LEVEL.matcher(answer);
        Matcher video = VIDEO.matcher(answer);
        if (level.find() && video.find()) {
            known.put(video.group(1), Double.parseDouble(level.group(1)));
        }
    }

    /** @return in LUFS, or null: only known once the audio was looked for */
    static Double of(String video) {
        return known.get(video);
    }
}
