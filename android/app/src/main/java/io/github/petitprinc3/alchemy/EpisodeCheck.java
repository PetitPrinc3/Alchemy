package io.github.petitprinc3.alchemy;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.job.JobInfo;
import android.app.job.JobParameters;
import android.app.job.JobScheduler;
import android.app.job.JobService;
import android.content.ComponentName;
import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Build;
import android.util.Log;

import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.HashSet;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;

import io.github.petitprinc3.alchemy.surfaces.SurfacesPlugin;

/**
 * Looks for new episodes from time to time, without the app being open, and tells about them. Only
 * reads the feeds of the podcasts that the user chose.
 *
 * <p>Android decides when it runs, to spare the battery: what is asked for is only a minimum.
 */
public final class EpisodeCheck extends JobService {
    private static final String TAG = "EpisodeCheck";
    private static final String CHANNEL = "alchemy.episodes";
    private static final int JOB = 7001;
    private static final int NOTIFICATION = 7001;
    private static final int COLOR = 0xFF3BB2F6;
    private static final int TIMEOUT = 20_000;
    private static final long HOUR = 60 * 60 * 1000;
    /** A podcast that puts its archives online would fill the screen. */
    private static final int MOST_OF_A_SHOW = 3;
    private static final int MOST = 10;

    // ---- What to look for ----

    private static SharedPreferences memory(Context context) {
        return context.getSharedPreferences("episodes", Context.MODE_PRIVATE);
    }

    /**
     * @param json {@code {hours, wifi, agent, shows: [{id, name, feed, image, last, seen}]}}, where
     *             {@code last} is the date of the last episode that the user could see in the app,
     *             and {@code seen} the last ones of a podcast of YouTube, which has no exact dates
     */
    static void configure(Context context, String json) throws JSONException {
        JSONObject wanted = new JSONObject(json);
        JSONArray shows = wanted.getJSONArray("shows");
        synchronized (EpisodeCheck.class) {
            JSONObject known = known(context);
            JSONObject kept = new JSONObject();
            for (int i = 0; i < shows.length(); i++) {
                JSONObject show = shows.getJSONObject(i);
                String id = show.getString("id");
                JSONObject state = known.optJSONObject(id);
                if (state == null) state = new JSONObject();
                long last = Math.max(state.optLong("last"), show.optLong("last"));
                kept.put(id, state.put("last", last).put("seen", show.optJSONArray("seen")));
            }
            memory(context).edit()
                    .putString("wanted", json)
                    .putString("known", kept.toString())
                    .apply();
        }
        schedule(context, shows.length() > 0, wanted.optInt("hours", 3),
                wanted.optBoolean("wifi"));
    }

    private static JSONObject known(Context context) {
        try {
            return new JSONObject(memory(context).getString("known", "{}"));
        } catch (JSONException e) {
            return new JSONObject();
        }
    }

    private static void schedule(Context context, boolean isWanted, int hours, boolean onWifi) {
        JobScheduler scheduler = context.getSystemService(JobScheduler.class);
        if (!isWanted) {
            scheduler.cancel(JOB);
            return;
        }
        long period = Math.max(1, hours) * HOUR;
        int network = onWifi ? JobInfo.NETWORK_TYPE_UNMETERED : JobInfo.NETWORK_TYPE_ANY;
        JobInfo pending = scheduler.getPendingJob(JOB);
        // Scheduling it again would put off the next check each time the app opens
        if (pending != null && pending.getIntervalMillis() == period
                && pending.getNetworkType() == network) {
            return;
        }
        int result = scheduler.schedule(
                new JobInfo.Builder(JOB, new ComponentName(context, EpisodeCheck.class))
                        .setPeriodic(period)
                        .setRequiredNetworkType(network)
                        // After the phone starts again, too
                        .setPersisted(true)
                        .build());
        if (result != JobScheduler.RESULT_SUCCESS) Log.w(TAG, "Not scheduled");
    }

    // ---- The check ----

    private volatile Thread thread;

    @Override
    public boolean onStartJob(JobParameters parameters) {
        Thread started = new Thread(() -> {
            try {
                check(getApplicationContext());
            } catch (JSONException | RuntimeException e) {
                Log.e(TAG, "Not checked", e);
            }
            jobFinished(parameters, false);
        }, "episodes");
        thread = started;
        started.start();
        return true;
    }

    @Override
    public boolean onStopJob(JobParameters parameters) {
        // The network is gone, or it took too long
        Thread running = thread;
        if (running != null) running.interrupt();
        return true;
    }

    private static void check(Context context) throws JSONException {
        String json = memory(context).getString("wanted", null);
        if (json == null) return;
        JSONObject wanted = new JSONObject(json);
        JSONArray shows = wanted.getJSONArray("shows");
        int told = 0;
        for (int i = 0; i < shows.length() && !Thread.currentThread().isInterrupted(); i++) {
            JSONObject show = shows.getJSONObject(i);
            try {
                told += check(context, show, wanted.optString("agent"), MOST - told);
            } catch (IOException e) {
                // The others may answer. This one waits for the next time
                Log.i(TAG, "No news of " + show.optString("name") + ": " + e);
            }
        }
    }

    private static int check(Context context, JSONObject show, String agent, int most)
            throws IOException, JSONException {
        if (isPlaylist(show)) return checkPlaylist(context, show, agent, most);
        String id = show.getString("id");
        JSONObject state = known(context).optJSONObject(id);
        if (state == null) state = new JSONObject();
        HttpURLConnection connection = open(show.getString("feed"), agent,
                state.optString("etag"), state.optString("modified"));
        List<FeedReader.Episode> episodes;
        try {
            if (connection.getResponseCode() == HttpURLConnection.HTTP_NOT_MODIFIED) return 0;
            if (connection.getResponseCode() != HttpURLConnection.HTTP_OK) {
                throw new IOException("HTTP " + connection.getResponseCode());
            }
            try (InputStream feed = connection.getInputStream()) {
                episodes = FeedReader.readSince(feed, state.optLong("last"));
            }
            state = remember(context, id, connection.getHeaderField("ETag"),
                    connection.getHeaderField("Last-Modified"),
                    episodes.isEmpty() ? 0 : episodes.get(0).date);
        } finally {
            connection.disconnect();
        }
        // Not known before: these are not new, they were there already. Removed meanwhile: silence
        if (state == null || state.optLong("before") == 0) return 0;
        int told = 0;
        Bitmap cover = null;
        for (FeedReader.Episode episode : episodes) {
            if (told == Math.min(MOST_OF_A_SHOW, most)) break;
            // Seen in the app while the feed was read
            if (episode.date <= state.optLong("before")) continue;
            if (told == 0) cover = cover(show.optString("image"), agent);
            tell(context, show, episode, cover);
            told++;
        }
        return told;
    }

    /** Gives the state of a podcast with its date {@code before}, or null if nobody wants it. */
    private static JSONObject remember(Context context, String id, String etag, String modified,
            long last) throws JSONException {
        synchronized (EpisodeCheck.class) {
            JSONObject known = known(context);
            JSONObject state = known.optJSONObject(id);
            if (state == null) return null;
            long before = state.optLong("last");
            state.put("etag", etag).put("modified", modified).put("last", Math.max(before, last));
            memory(context).edit().putString("known", known.toString()).apply();
            return new JSONObject(state.toString()).put("before", before);
        }
    }

    // ---- Podcasts of YouTube ----

    /** More would be a waste: only the last ones can be new. */
    private static final int MOST_KNOWN = 1000;

    private static boolean isPlaylist(JSONObject show) {
        return show.optString("feed").startsWith("https://www.youtube.com/playlist?");
    }

    /** New is what was not on the list the last time: dates are only "3 days ago" there. */
    private static int checkPlaylist(Context context, JSONObject show, String agent, int most)
            throws IOException, JSONException {
        String id = show.getString("id");
        List<FeedReader.Episode> episodes = MusicSource.episodes(show.getString("feed"));
        Set<String> known = rememberList(context, id, episodes);
        // The first time, or removed meanwhile
        if (known == null) return 0;
        int told = 0;
        Bitmap cover = null;
        for (FeedReader.Episode episode : episodes) {
            if (told == Math.min(MOST_OF_A_SHOW, most)) break;
            if (known.contains(episode.id(id))) continue;
            if (told == 0) cover = cover(show.optString("image"), agent);
            tell(context, show, episode, cover);
            told++;
        }
        return told;
    }

    /** Gives the episodes known until now, or null if these are the first ones. */
    private static Set<String> rememberList(Context context, String id,
            List<FeedReader.Episode> episodes) throws JSONException {
        synchronized (EpisodeCheck.class) {
            JSONObject known = known(context);
            JSONObject state = known.optJSONObject(id);
            if (state == null || episodes.isEmpty()) return null;
            JSONArray before = state.optJSONArray("listed");
            // An answer can be cut short: what is not in it is not forgotten
            Set<String> listed = new LinkedHashSet<>();
            for (FeedReader.Episode episode : episodes) listed.add(episode.id(id));
            addAll(listed, before);
            JSONArray kept = new JSONArray();
            for (String episode : listed) {
                if (kept.length() < MOST_KNOWN) kept.put(episode);
            }
            state.put("listed", kept);
            memory(context).edit().putString("known", known.toString()).apply();
            if (before == null) return null;
            Set<String> seen = new HashSet<>();
            addAll(seen, before);
            addAll(seen, state.optJSONArray("seen"));
            return seen;
        }
    }

    private static void addAll(Set<String> to, JSONArray from) {
        for (int i = 0; from != null && i < from.length(); i++) to.add(from.optString(i));
    }

    /** Follows the redirections from http to https, which Android does not. */
    private static HttpURLConnection open(String address, String agent, String etag,
            String modified) throws IOException {
        URL url = new URL(address);
        for (int i = 0; i < 6; i++) {
            HttpURLConnection connection = (HttpURLConnection) url.openConnection();
            connection.setConnectTimeout(TIMEOUT);
            connection.setReadTimeout(TIMEOUT);
            connection.setInstanceFollowRedirects(false);
            connection.setRequestProperty("User-Agent", agent);
            // They only answer if something changed
            if (!etag.isEmpty()) connection.setRequestProperty("If-None-Match", etag);
            if (!modified.isEmpty()) {
                connection.setRequestProperty("If-Modified-Since", modified);
            }
            String next = connection.getHeaderField("Location");
            int code = connection.getResponseCode();
            if (code < 300 || code == 304 || code > 399 || next == null) return connection;
            connection.disconnect();
            url = new URL(url, next);
            if (!url.getProtocol().startsWith("http")) break;
        }
        throw new IOException("Too many redirections");
    }

    // ---- The notifications ----

    /** The last episode of the first podcast, new or not: to see what it looks like. */
    static boolean showExample(Context context) throws IOException, JSONException {
        JSONObject wanted = new JSONObject(memory(context).getString("wanted", "{}"));
        JSONArray shows = wanted.optJSONArray("shows");
        if (shows == null) return false;
        String agent = wanted.optString("agent");
        IOException failure = null;
        for (int i = 0; i < Math.min(3, shows.length()); i++) {
            JSONObject show = shows.getJSONObject(i);
            HttpURLConnection connection = null;
            try {
                List<FeedReader.Episode> episodes;
                if (isPlaylist(show)) {
                    episodes = MusicSource.episodes(show.getString("feed"));
                } else {
                    connection = open(show.getString("feed"), agent, "", "");
                    try (InputStream feed = connection.getInputStream()) {
                        episodes = FeedReader.readSince(feed, 0);
                    }
                }
                if (episodes.isEmpty()) continue;
                tell(context, show, episodes.get(0), cover(show.optString("image"), agent));
                return true;
            } catch (IOException e) {
                failure = e;
            } finally {
                if (connection != null) connection.disconnect();
            }
        }
        if (failure != null) throw failure;
        return false;
    }

    private static Bitmap cover(String address, String agent) {
        if (address.isEmpty()) return null;
        HttpURLConnection connection = null;
        try {
            connection = open(address, agent, "", "");
            // Some podcasts give images of several thousand pixels
            BitmapFactory.Options options = new BitmapFactory.Options();
            int size = connection.getContentLength();
            options.inSampleSize = size > 1_000_000 ? 8 : size > 250_000 ? 4 : 1;
            try (InputStream image = connection.getInputStream()) {
                return BitmapFactory.decodeStream(image, null, options);
            }
        } catch (IOException | OutOfMemoryError e) {
            return null;
        } finally {
            if (connection != null) connection.disconnect();
        }
    }

    private static void tell(Context context, JSONObject show, FeedReader.Episode episode,
            Bitmap cover) throws JSONException {
        String showId = show.getString("id");
        String id = episode.id(showId);
        Notification notification = new NotificationCompat.Builder(context, channel(context))
                .setSmallIcon(R.drawable.ic_logo)
                .setColor(COLOR)
                .setLargeIcon(cover)
                .setContentTitle(show.optString("name"))
                .setContentText(episode.title)
                .setStyle(new NotificationCompat.BigTextStyle().bigText(episode.title))
                .setWhen(episode.date)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
                .setContentIntent(SurfacesPlugin.open(context, "podcast:" + showId))
                .addAction(new NotificationCompat.Action.Builder(0,
                        context.getString(R.string.episodes_play),
                        SurfacesPlugin.command(context, "episode:" + showId + ":" + id,
                                id, NOTIFICATION)).build())
                .build();
        try {
            // Android puts them together by itself once there are several
            NotificationManagerCompat.from(context).notify(id, NOTIFICATION, notification);
        } catch (SecurityException e) {
            Log.w(TAG, "Notifications are not allowed");
        }
    }

    private static String channel(Context context) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = new NotificationChannel(CHANNEL,
                    context.getString(R.string.episodes_channel),
                    NotificationManager.IMPORTANCE_DEFAULT);
            channel.setDescription(context.getString(R.string.episodes_channel_description));
            context.getSystemService(NotificationManager.class).createNotificationChannel(channel);
        }
        return CHANNEL;
    }
}
