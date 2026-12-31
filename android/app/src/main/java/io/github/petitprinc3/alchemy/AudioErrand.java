package io.github.petitprinc3.alchemy;

import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;

import java.io.IOException;
import java.util.Arrays;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * What the extractor of NewPipe asks for when only the audio of a video is wanted. It also wants what
 * its app shows around a video: pictures, comments, what to watch next. That is three requests out of
 * five, one after the other, that a track would wait for.
 *
 * <p>Once the addresses of the audio are there, they are answered at once with nothing in them. And
 * since YouTube wants each request to come from a visitor that it knows, the next visitor is asked for
 * ahead: each track still has its own.
 */
final class AudioErrand {
    /** Reaches the network. */
    interface Web {
        Response ask(Request request) throws IOException;
    }

    private static final String VISITOR = "/youtubei/v1/visitor_id";
    private static final String NEXT = "/youtubei/v1/next";
    /** Nothing, in a way that is not taken for a failure */
    private static final String NOTHING =
            "{\"contents\":{},\"about\":\"nothing else than the audio is wanted here\"}";
    /** In milliseconds. They last much longer */
    private static final long LASTS = 60 * 60_000;

    private static final class Visitor {
        final Response answer;
        final long since = System.currentTimeMillis();

        Visitor(Response answer) {
            this.answer = answer;
        }
    }

    /** By what was asked, which holds the name of the app and the language */
    private static final Map<String, Visitor> spare = new HashMap<>();
    private static final ExecutorService ahead = Executors.newSingleThreadExecutor(task -> {
        Thread thread = new Thread(task, "Next visitor");
        thread.setDaemon(true);
        return thread;
    });
    /** Of the thread that looks for the audio of a video */
    private static final ThreadLocal<AudioErrand> current = new ThreadLocal<>();

    private boolean hasAudio;

    private AudioErrand() {
    }

    /** From here on, and until {@link #end}, this thread only wants the audio of one video. */
    static void begin() {
        current.set(new AudioErrand());
    }

    static void end() {
        current.remove();
    }

    /** YouTube refuses this network: whoever comes next should not look like the one before. */
    static void forgetVisitors() {
        synchronized (spare) {
            spare.clear();
        }
    }

    static Response ask(Request request, Web web) throws IOException {
        AudioErrand errand = current.get();
        return errand == null ? web.ask(request) : errand.answer(request, web);
    }

    private Response answer(Request request, Web web) throws IOException {
        String url = request.url();
        if (url.contains(VISITOR)) {
            // Of the page that shows the video
            if (hasAudio) throw new IOException("Only the audio is wanted");
            return visitor(request, web);
        }
        if (hasAudio && url.contains(NEXT)) {
            return new Response(200, "OK", Collections.emptyMap(), NOTHING, url);
        }
        Response answer = web.ask(request);
        if (url.contains(Loudness.PLAYER) && answer.responseCode() == 200) hasAudio = true;
        return answer;
    }

    private static Response visitor(Request request, Web web) throws IOException {
        String key = request.url() + Arrays.hashCode(request.dataToSend());
        Visitor known;
        synchronized (spare) {
            known = spare.remove(key);
        }
        boolean isGood = known != null
                && System.currentTimeMillis() - known.since < LASTS;
        Response answer = isGood ? known.answer : web.ask(request);
        if (answer.responseCode() == 200) ahead.execute(() -> keepOne(key, request, web));
        return answer;
    }

    private static void keepOne(String key, Request request, Web web) {
        try {
            Response answer = web.ask(request);
            if (answer.responseCode() != 200) return;
            synchronized (spare) {
                spare.put(key, new Visitor(answer));
            }
        } catch (Exception e) {
            // Asked for when it is needed, then
        }
    }
}
