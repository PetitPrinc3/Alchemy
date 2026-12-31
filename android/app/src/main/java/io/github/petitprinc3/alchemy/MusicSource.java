package io.github.petitprinc3.alchemy;

import org.schabi.newpipe.extractor.ListExtractor;
import org.schabi.newpipe.extractor.MediaFormat;
import org.schabi.newpipe.extractor.NewPipe;
import org.schabi.newpipe.extractor.Page;
import org.schabi.newpipe.extractor.ServiceList;
import org.schabi.newpipe.extractor.exceptions.AgeRestrictedContentException;
import org.schabi.newpipe.extractor.exceptions.ContentNotAvailableException;
import org.schabi.newpipe.extractor.exceptions.ExtractionException;
import org.schabi.newpipe.extractor.exceptions.GeographicRestrictionException;
import org.schabi.newpipe.extractor.exceptions.PaidContentException;
import org.schabi.newpipe.extractor.exceptions.PrivateContentException;
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException;
import org.schabi.newpipe.extractor.exceptions.SignInConfirmNotBotException;
import org.schabi.newpipe.extractor.localization.ContentCountry;
import org.schabi.newpipe.extractor.localization.DateWrapper;
import org.schabi.newpipe.extractor.localization.Localization;
import org.schabi.newpipe.extractor.playlist.PlaylistInfo;
import org.schabi.newpipe.extractor.services.youtube.ItagItem;
import org.schabi.newpipe.extractor.services.youtube.YoutubeParsingHelper;
import org.schabi.newpipe.extractor.services.youtube.linkHandler.YoutubeStreamLinkHandlerFactory;
import org.schabi.newpipe.extractor.stream.AudioStream;
import org.schabi.newpipe.extractor.stream.AudioTrackType;
import org.schabi.newpipe.extractor.stream.DeliveryMethod;
import org.schabi.newpipe.extractor.stream.StreamExtractor;
import org.schabi.newpipe.extractor.stream.StreamInfoItem;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Finds the audio of a track on YouTube, with the extractor of NewPipe: the same public addresses as
 * the site, without an account or a key. Nothing here is encrypted, and nothing is decrypted.
 */
final class MusicSource {
    enum Quality {
        /** The best there is */
        HIGH,
        /** About a third of the data */
        LOW,
        /** AAC, the only one that every player and every tag editor knows */
        AAC
    }

    /** One of the audio files of a track. */
    static final class Audio {
        final String url;
        final String mimeType;
        /** "Opus" or "AAC" */
        final String format;
        final int kbps;
        /** 0 when unknown */
        final long size;
        private final long found = System.nanoTime();

        Audio(String url, String mimeType, String format, int kbps, long size) {
            this.url = url;
            this.mimeType = mimeType;
            this.format = format;
            this.kbps = kbps;
            this.size = size;
        }

        /** For how long its address has been known, in milliseconds. */
        long age() {
            return (System.nanoTime() - found) / 1_000_000;
        }

        /** The servers expect the application that asked for the address. */
        String userAgent() {
            return YoutubeParsingHelper.isVisionOsStreamingUrl(url)
                    ? YoutubeParsingHelper.getVisionOsUserAgent(NewPipe.getPreferredLocalization())
                    : WebDownloader.USER_AGENT;
        }
    }

    /** Why there is no audio, as the app understands it. */
    static final class Unavailable extends Exception {
        /**
         * "gone", "country", "age", "paid", "blocked", "network" or "changed". With the account of the
         * user, see {@link AgeLimited}: "signedOut", "unverified", "account" or "unread"
         */
        final String reason;

        Unavailable(String reason, Throwable cause) {
            super(reason + ": " + cause, cause);
            this.reason = reason;
        }

        /** Whether an account is all that is missing. */
        boolean isAboutAge() {
            return "age".equals(reason);
        }

        /** Whether it is about this video: another one of the same track can be there. */
        boolean isRefusal() {
            return "gone".equals(reason) || "country".equals(reason) || "age".equals(reason)
                    || "paid".equals(reason);
        }
    }

    private static final class Known {
        final List<Audio> files;
        final long expires;

        Known(List<Audio> files, long expires) {
            this.files = files;
            this.expires = expires;
        }
    }

    private static final Pattern EXPIRES = Pattern.compile("[?&/]expire[=/](\\d+)");
    /** Seconds kept in reserve before an address expires: a long track is read slowly. */
    private static final long MARGIN = 30 * 60;
    private static final Localization ENGLISH = new Localization("en", "US");

    private static final Map<String, Known> known = new ConcurrentHashMap<>();
    private static final Map<String, Object> locks = new ConcurrentHashMap<>();
    private static boolean isReady;

    private MusicSource() {
    }

    private static synchronized void prepare() {
        if (isReady) return;
        Locale locale = Locale.getDefault();
        String country = locale.getCountry();
        NewPipe.init(new WebDownloader(), Localization.fromLocale(locale),
                country.length() == 2 ? new ContentCountry(country) : ContentCountry.DEFAULT);
        isReady = true;
    }

    /**
     * Does what only the first track needs, before there is one: what the extractor keeps for the
     * others. To call when the app starts, away from the main thread.
     */
    static void warmUp() {
        prepare();
        try {
            YoutubeParsingHelper.getClientVersion();
        } catch (IOException | ExtractionException | RuntimeException e) {
            // Without a network. The first track will do it
        }
    }

    /** Finds the audio of a track. Known for a few hours: only the first time takes a moment. */
    static Audio find(String id, Quality quality) throws Unavailable {
        Object lock = locks.computeIfAbsent(id, key -> new Object());
        // The player and the preloading of the next track often ask at the same time
        synchronized (lock) {
            Known found = known.get(id);
            if (found == null || found.expires < System.currentTimeMillis() / 1000) {
                found = extract(id);
                known.put(id, found);
            }
            return choose(found.files, quality);
        }
    }

    /**
     * To call when the address of a file no longer works: another network makes them all useless. Does
     * nothing if somebody else already has new ones.
     */
    static void forget(String id, Audio refused) {
        known.computeIfPresent(id, (key, found) -> found.files.contains(refused) ? null : found);
    }

    /**
     * Asks for the audio only. If YouTube, or the extractor, changed enough for this not to work, asks
     * for everything as the extractor wants to.
     */
    private static Known extract(String id) throws Unavailable {
        AudioErrand.begin();
        try {
            return read(id);
        } catch (Unavailable e) {
            if ("blocked".equals(e.reason)) AudioErrand.forgetVisitors();
            if (!"changed".equals(e.reason)) throw e;
        } finally {
            AudioErrand.end();
        }
        return read(id);
    }

    private static Known read(String id) throws Unavailable {
        prepare();
        try {
            StreamExtractor extractor = ServiceList.YouTube
                    .getStreamExtractor("https://www.youtube.com/watch?v=" + id);
            // The reasons of a refusal are read from its words
            extractor.forceLocalization(ENGLISH);
            extractor.fetchPage();
            List<Audio> files = new ArrayList<>();
            long expires = Long.MAX_VALUE;
            for (AudioStream stream : originals(extractor.getAudioStreams())) {
                MediaFormat format = stream.getFormat();
                if (!stream.isUrl() || format == null
                        || stream.getDeliveryMethod() != DeliveryMethod.PROGRESSIVE_HTTP) continue;
                ItagItem details = stream.getItagItem();
                files.add(new Audio(stream.getContent(), format.getMimeType(),
                        format == MediaFormat.M4A ? "AAC" : "Opus",
                        Math.max(0, stream.getAverageBitrate()),
                        details == null ? 0 : Math.max(0, details.getContentLength())));
                Matcher matcher = EXPIRES.matcher(stream.getContent());
                if (matcher.find()) {
                    expires = Math.min(expires, Long.parseLong(matcher.group(1)));
                }
            }
            if (files.isEmpty()) throw new Unavailable("changed", null);
            return new Known(files, expires == Long.MAX_VALUE
                    ? System.currentTimeMillis() / 1000 + 3600 : expires - MARGIN);
        } catch (Unavailable e) {
            throw e;
        } catch (GeographicRestrictionException e) {
            throw new Unavailable("country", e);
        } catch (AgeRestrictedContentException e) {
            throw new Unavailable("age", e);
        } catch (PaidContentException | PrivateContentException e) {
            throw new Unavailable("paid", e);
        } catch (ReCaptchaException | SignInConfirmNotBotException e) {
            throw new Unavailable("blocked", e);
        } catch (ContentNotAvailableException e) {
            throw new Unavailable(isAboutAge(e) ? "age" : "gone", e);
        } catch (IOException e) {
            throw new Unavailable("network", e);
        } catch (Exception | LinkageError | StackOverflowError e) {
            // The last two would close the app: they come from the code of the players of YouTube,
            // or from two libraries that do not go together
            throw new Unavailable("changed", e);
        }
    }

    /** "Sign in to confirm your age": the extractor only knows how it was said before. */
    private static boolean isAboutAge(ContentNotAvailableException error) {
        String message = String.valueOf(error.getMessage()).toLowerCase(Locale.ROOT);
        return message.contains("your age") || message.contains("age-restricted");
    }

    // ---- Podcasts ----

    /** Of a hundred videos each. The new ones come first, unless their author chose otherwise. */
    private static final int PAGES = 3;

    /** The episodes of a podcast: on YouTube, it is a playlist. */
    static List<FeedReader.Episode> episodes(String playlist) throws IOException {
        prepare();
        try {
            PlaylistInfo first = PlaylistInfo.getInfo(ServiceList.YouTube, playlist);
            List<StreamInfoItem> items = new ArrayList<>(first.getRelatedItems());
            Page next = first.getNextPage();
            for (int i = 1; i < PAGES && Page.isValid(next); i++) {
                ListExtractor.InfoItemsPage<StreamInfoItem> page =
                        PlaylistInfo.getMoreItems(ServiceList.YouTube, playlist, next);
                items.addAll(page.getItems());
                next = page.getNextPage();
            }
            List<FeedReader.Episode> episodes = new ArrayList<>();
            for (StreamInfoItem item : items) {
                DateWrapper date = item.getUploadDate();
                episodes.add(FeedReader.Episode.ofVideo(
                        YoutubeStreamLinkHandlerFactory.getInstance().getId(item.getUrl()),
                        item.getName(), date == null
                                ? System.currentTimeMillis() : date.getInstant().toEpochMilli()));
            }
            return episodes;
        } catch (IOException e) {
            throw e;
        } catch (Exception | LinkageError | StackOverflowError e) {
            throw new IOException("Playlist not read: " + e, e);
        }
    }

    /** Some videos also come dubbed, or described: not what is on the record. */
    private static List<AudioStream> originals(List<AudioStream> streams) {
        List<AudioStream> kept = new ArrayList<>();
        for (AudioStream stream : streams) {
            if (stream.getAudioTrackType() == AudioTrackType.ORIGINAL) kept.add(stream);
        }
        if (!kept.isEmpty()) return kept;
        for (AudioStream stream : streams) {
            if (stream.getAudioTrackType() == null) kept.add(stream);
        }
        return kept.isEmpty() ? streams : kept;
    }

    static Audio choose(List<Audio> files, Quality quality) {
        Audio best = null;
        for (Audio file : files) {
            if (quality == Quality.AAC && !"AAC".equals(file.format)) continue;
            if (best == null || isBetter(file, best, quality)) best = file;
        }
        return best != null ? best : files.get(0);
    }

    private static boolean isBetter(Audio file, Audio than, Quality quality) {
        if (quality != Quality.LOW) return file.kbps > than.kbps;
        // Under 60 kbps, music suffers too much: only when there is nothing else
        boolean isFine = file.kbps >= 60;
        boolean wasFine = than.kbps >= 60;
        if (isFine != wasFine) return isFine;
        return isFine ? file.kbps < than.kbps : file.kbps > than.kbps;
    }
}
