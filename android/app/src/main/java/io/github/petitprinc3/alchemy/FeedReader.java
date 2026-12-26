package io.github.petitprinc3.alchemy;

import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.Reader;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * What is new in the feed of a podcast. Reads as {@code rss_feed.dart} does: both must give the
 * same dates and the same ids. Stops as soon as it knows, as most feeds are megabytes long and
 * begin with their last episode.
 */
final class FeedReader {
    static final class Episode {
        final String guid;
        final String title;
        /** Milliseconds since 1970 */
        final long date;
        private final boolean isVideo;

        Episode(String guid, String title, long date) {
            this(guid, title, date, false);
        }

        private Episode(String guid, String title, long date, boolean isVideo) {
            this.guid = guid;
            this.title = title;
            this.date = date;
            this.isVideo = isVideo;
        }

        static Episode ofVideo(String video, String title, long date) {
            return new Episode(video, title, date, true);
        }

        /** The one that {@code podcasts.dart} or {@code youtube_podcasts.dart} gives. */
        String id(String show) {
            if (isVideo) return "ep_yt_" + guid;
            try {
                byte[] hash = MessageDigest.getInstance("MD5")
                        .digest((show + " " + guid).getBytes(StandardCharsets.UTF_8));
                StringBuilder id = new StringBuilder("ep_");
                for (int i = 0; i < 10; i++) id.append(String.format(Locale.ROOT, "%02x", hash[i]));
                return id.toString();
            } catch (NoSuchAlgorithmException e) {
                throw new IllegalStateException(e);
            }
        }
    }

    private static final int CHUNK = 32 * 1024;
    /** In characters. Longer than any feed worth the wait. */
    private static final int MOST = 40 * 1024 * 1024;
    private static final int LONGEST_ITEM = 4 * 1024 * 1024;
    /** In the right order this many times: the rest is older. */
    private static final int ENOUGH = 3;

    private FeedReader() {
    }

    /**
     * @param since date of the last one known, or 0 to get the last ones whatever their date
     * @return latest first
     */
    static List<Episode> readSince(InputStream feed, long since) throws IOException {
        List<Episode> found = new ArrayList<>();
        Reader reader = new InputStreamReader(feed, StandardCharsets.UTF_8);
        StringBuilder text = new StringBuilder();
        char[] chunk = new char[CHUNK];
        int total = 0;
        int seen = 0;
        long previous = Long.MAX_VALUE;
        boolean isSorted = true;
        int count;
        reading:
        while ((count = reader.read(chunk)) != -1) {
            total += count;
            // The end of an item may be cut in two
            int from = Math.max(0, text.length() - 8);
            text.append(chunk, 0, count);
            int end;
            while ((end = text.indexOf("</item>", from)) != -1) {
                int start = startOfItem(text, end);
                Episode episode = start == -1 ? null : read(text.substring(start, end));
                text.delete(0, end + 7);
                from = 0;
                if (episode == null) continue;
                seen++;
                if (episode.date > previous) isSorted = false;
                previous = episode.date;
                if (episode.date > since) found.add(episode);
                if (isSorted && seen >= ENOUGH && (since == 0 || episode.date <= since)) {
                    break reading;
                }
            }
            if (total > MOST) break;
            if (text.length() > LONGEST_ITEM) text.setLength(0);
        }
        Collections.sort(found, (a, b) -> Long.compare(b.date, a.date));
        return found;
    }

    private static int startOfItem(StringBuilder text, int end) {
        int start = text.lastIndexOf("<item", end);
        // Not <itemized>, nor <itunes:...>
        while (start != -1 && ">\t\r\n ".indexOf(text.charAt(start + 5)) == -1) {
            start = start == 0 ? -1 : text.lastIndexOf("<item", start - 1);
        }
        return start;
    }

    private static final Pattern URL = attribute("url");
    private static final Pattern TYPE = attribute("type");
    private static final Pattern ENCLOSURE =
            Pattern.compile("<enclosure\\s[^>]*>", Pattern.CASE_INSENSITIVE);
    private static final Pattern GUID = tag("guid");
    private static final Pattern TITLE = tag("title");
    private static final Pattern OTHER_TITLE = tag("itunes:title");
    private static final Pattern DATE = tag("pubDate");

    private static Pattern tag(String name) {
        return Pattern.compile("<" + name + "(?:\\s[^>]*)?>([\\s\\S]*?)</" + name + ">",
                Pattern.CASE_INSENSITIVE);
    }

    private static Pattern attribute(String name) {
        return Pattern.compile("\\s" + name + "\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')");
    }

    /** Null if there is nothing to listen to, or no date to compare. */
    private static Episode read(String item) {
        Matcher enclosure = ENCLOSURE.matcher(item);
        if (!enclosure.find()) return null;
        String url = value(URL, enclosure.group());
        String type = value(TYPE, enclosure.group());
        if (url == null || (type != null && !type.startsWith("audio"))) return null;
        Long date = parseDate(text(DATE, item));
        if (date == null) return null;
        String guid = text(GUID, item);
        String title = text(TITLE, item);
        if (title == null) title = text(OTHER_TITLE, item);
        return new Episode(guid == null ? url : guid, title == null ? "" : title, date);
    }

    private static String value(Pattern attribute, String tag) {
        Matcher match = attribute.matcher(tag);
        if (!match.find()) return null;
        String value = match.group(1) != null ? match.group(1) : match.group(2);
        value = unescape(value).trim();
        return value.isEmpty() ? null : value;
    }

    private static final Pattern CDATA = Pattern.compile("<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>");

    private static String text(Pattern tag, String item) {
        Matcher match = tag.matcher(item);
        if (!match.find()) return null;
        String block = match.group(1);
        Matcher data = CDATA.matcher(block);
        StringBuilder text = new StringBuilder();
        boolean isData = false;
        while (data.find()) {
            isData = true;
            text.append(data.group(1));
        }
        String result = (isData ? text.toString() : unescape(block)).trim();
        return result.isEmpty() ? null : result;
    }

    private static final Pattern ENTITY =
            Pattern.compile("&(?:#(x?)([0-9a-fA-F]+)|(\\w+));");

    private static String unescape(String text) {
        if (text.indexOf('&') == -1) return text;
        Matcher match = ENTITY.matcher(text);
        StringBuilder result = new StringBuilder();
        int last = 0;
        while (match.find()) {
            result.append(text, last, match.start()).append(character(match));
            last = match.end();
        }
        return result.append(text, last, text.length()).toString();
    }

    private static String character(Matcher entity) {
        String name = entity.group(3);
        if (name != null) {
            switch (name) {
                case "amp": return "&";
                case "lt": return "<";
                case "gt": return ">";
                case "quot": return "\"";
                case "apos": return "'";
                case "nbsp": return " ";
                default: return entity.group();
            }
        }
        try {
            int code = Integer.parseInt(entity.group(2), entity.group(1).isEmpty() ? 10 : 16);
            return new String(Character.toChars(code));
        } catch (IllegalArgumentException e) {
            return entity.group();
        }
    }

    private static final Pattern RFC_822 = Pattern.compile("(\\d{1,2})\\s+([A-Za-z]{3})[a-z]*\\s+"
            + "(\\d{4})\\s+(\\d{1,2}):(\\d{2})(?::(\\d{2}))?\\s*([+-]\\d{4})?");
    private static final String MONTHS = "janfebmaraprmayjunjulaugsepoctnovdec";

    /** "Wed, 18 Dec 2026 05:00:00 +0100". Null if it is not a date. */
    static Long parseDate(String text) {
        if (text == null) return null;
        Matcher m = RFC_822.matcher(text);
        try {
            if (!m.find()) return OffsetDateTime.parse(text).toInstant().toEpochMilli();
            int month = MONTHS.indexOf(m.group(2).toLowerCase(Locale.ROOT));
            if (month == -1 || month % 3 != 0) return null;
            long date = OffsetDateTime.of(Integer.parseInt(m.group(3)), month / 3 + 1,
                    Integer.parseInt(m.group(1)), Integer.parseInt(m.group(4)),
                    Integer.parseInt(m.group(5)),
                    m.group(6) == null ? 0 : Integer.parseInt(m.group(6)), 0,
                    ZoneOffset.UTC).toInstant().toEpochMilli();
            String zone = m.group(7);
            if (zone == null) return date;
            long offset = (Integer.parseInt(zone.substring(1, 3)) * 60L
                    + Integer.parseInt(zone.substring(3))) * 60_000;
            return zone.startsWith("-") ? date + offset : date - offset;
        } catch (java.time.DateTimeException e) {
            return null;
        }
    }
}
