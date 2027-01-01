package io.github.petitprinc3.alchemy.surfaces;

/** Words of a song, each line with the moment when it starts, from the first to the last. */
final class LyricLines {
    /** A line lights up slightly before it is sung, like in the app. */
    private static final long AHEAD = 150;

    static final String NOBODY = "♪";

    private final String[] texts;
    private final int[] starts;

    LyricLines(String[] texts, int[] starts) {
        this.texts = texts;
        this.starts = starts;
    }

    /** @return the line of this moment, -1 before the first one */
    int at(long position) {
        int line = -1;
        while (line + 1 < starts.length && starts[line + 1] <= position + AHEAD) line++;
        return line;
    }

    /** @return how long the line of this moment stays, in the time of the song, or -1 for ever */
    long untilNext(long position) {
        int next = at(position) + 1;
        return next < starts.length ? starts[next] - AHEAD - position : -1;
    }

    /** A note where nobody sings, nothing out of the song. */
    String text(int line) {
        if (line < 0 || line >= texts.length) return "";
        String text = texts[line].trim();
        return text.isEmpty() ? NOBODY : text;
    }
}
