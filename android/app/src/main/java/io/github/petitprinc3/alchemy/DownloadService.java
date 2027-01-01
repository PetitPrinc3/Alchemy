package io.github.petitprinc3.alchemy;

import android.app.Service;
import android.content.ContentValues;
import android.content.Intent;
import android.database.Cursor;
import android.database.SQLException;
import android.database.sqlite.SQLiteDatabase;
import android.media.MediaScannerConnection;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.os.Message;
import android.os.Messenger;
import android.os.RemoteException;
import android.os.SystemClock;
import android.util.Log;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * Empties the queue of downloads, in its own process: it goes on when the app is closed.
 *
 * <p>Everything here runs on the main thread, except the inside of {@link DownloadTask}.
 */
public class DownloadService extends Service {
    // From the app
    static final int LOAD = 1;
    static final int START = 2;
    static final int STOP = 3;
    static final int REMOVE = 4;
    static final int RETRY = 5;
    static final int REMOVE_ALL = 6;
    static final int SETTINGS = 7;
    static final int REGISTER = 8;
    static final int UNREGISTER = 9;
    static final int CANCEL = 10;
    // To the app
    static final int ON_PROGRESS = 200;
    static final int ON_STATE = 201;

    private static final String TAG = "DownloadService";
    private static final long REFRESH = 500;
    /** Before trying again what failed, in milliseconds. The rest of the queue goes on. */
    private static final long[] RETRIES = {10_000, 30_000, 120_000};

    final DownloadLog logger = new DownloadLog();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final List<Download> queue = new ArrayList<>();
    private final List<DownloadTask> tasks = new ArrayList<>();

    private SQLiteDatabase db;
    private DownloadNotification notification;
    private DownloadSettings settings;
    private Messenger app;
    private boolean isListenedTo;
    private boolean isRunning;
    // Since the last start
    private int done;
    private int failed;

    @Override
    public void onCreate() {
        super.onCreate();
        notification = new DownloadNotification(this);
        logger.open(this);
        db = new DownloadsDatabase(getApplicationContext()).getWritableDatabase();
    }

    @Override
    public void onDestroy() {
        for (DownloadTask task : tasks) task.cancel();
        main.removeCallbacksAndMessages(null);
        notification.close();
        logger.close();
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        if (intent != null) app = intent.getParcelableExtra("activityMessenger");
        return new Messenger(new Handler(Looper.getMainLooper(), this::onMessage)).getBinder();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? null : intent.getAction();
        if (DownloadNotification.ACTION_PAUSE.equals(action)) {
            pause();
        } else if (DownloadNotification.ACTION_RESUME.equals(action)) {
            start();
        } else if (intent != null) {
            app = intent.getParcelableExtra("activityMessenger");
        }
        return START_STICKY;
    }

    /** Android 15 gives six hours a day to such a service, then kills it if it does not stop. */
    @Override
    public void onTimeout(int startId, int type) {
        Log.w(TAG, "Out of time for today");
        pause();
    }

    private boolean onMessage(Message message) {
        Bundle data = message.getData();
        switch (message.what) {
            case LOAD:
                load();
                break;
            case START:
                start();
                break;
            case STOP:
                pause();
                break;
            case SETTINGS:
                readSettings(data.getString("json"));
                break;
            case REMOVE:
                remove(data.getInt("id"));
                break;
            case REMOVE_ALL:
                removeAll(Download.State.of(data.getInt("state")));
                break;
            case RETRY:
                retry(data.getBoolean("onlyPrivate"));
                break;
            case CANCEL:
                cancel(data.getIntArray("ids"));
                break;
            case REGISTER:
                isListenedTo = true;
                sendState();
                sendProgress();
                break;
            case UNREGISTER:
                isListenedTo = false;
                break;
            default:
                return false;
        }
        return true;
    }

    private void readSettings(String json) {
        try {
            settings = new DownloadSettings(new JSONObject(json == null ? "{}" : json));
        } catch (JSONException e) {
            logger.error("Unreadable settings: " + e);
        }
    }

    // ---- Queue ----

    private void load() {
        try (Cursor cursor = db.query(Download.TABLE, Download.COLUMNS, null, null, null, null,
                "id")) {
            while (cursor.moveToNext()) {
                Download saved = Download.fromCursor(cursor);
                int known = indexOf(saved.id);
                if (known < 0) {
                    // Interrupted with the service: starts again
                    if (saved.state.isActive()) saved.state = Download.State.NONE;
                    queue.add(saved);
                } else if (queue.get(known).state.ordinal() >= Download.State.DONE.ordinal()
                        && saved.state == Download.State.NONE) {
                    queue.set(known, saved); // Asked for again
                }
            }
        }
        sendState();
        if (isRunning) next();
    }

    private int indexOf(int id) {
        for (int i = 0; i < queue.size(); i++) {
            if (queue.get(i).id == id) return i;
        }
        return -1;
    }

    private int waiting() {
        int count = 0;
        for (Download download : queue) {
            if (download.state == Download.State.NONE) count++;
        }
        return count;
    }

    private void start() {
        // Even without anything to do: the system expects it
        if (!notification.startForeground()) {
            sendState();
            return;
        }
        if (settings == null) {
            // Started again by the system: only the app knows the settings
            notification.stopForeground();
            return;
        }
        if (!isRunning) {
            done = failed = 0;
            isRunning = true;
            for (Download download : queue) {
                download.retries = 0;
                download.notBefore = 0;
            }
            main.postDelayed(refresh, REFRESH);
        }
        load();
    }

    private void pause() {
        isRunning = false;
        for (DownloadTask task : tasks) task.cancel();
        notification.showPaused(waiting() + tasks.size());
        sendState();
    }

    private final Runnable next = () -> {
        if (isRunning) next();
    };

    /** Starts what there is room for. */
    private void next() {
        main.removeCallbacks(next);
        long now = SystemClock.elapsedRealtime();
        long soonest = Long.MAX_VALUE;
        for (Download download : queue) {
            if (tasks.size() >= settings.threads) break;
            if (download.state != Download.State.NONE) continue;
            if (download.notBefore > now) {
                soonest = Math.min(soonest, download.notBefore);
                continue;
            }
            download.state = Download.State.DOWNLOADING;
            DownloadTask task = new DownloadTask(this, download, settings);
            tasks.add(task);
            task.start();
        }
        if (soonest != Long.MAX_VALUE) {
            main.postDelayed(next, soonest - now);
        } else if (tasks.isEmpty()) {
            isRunning = false;
            notification.showFinished(done, failed);
        }
        sendProgress();
        sendState();
    }

    /** Called by a task, from its own thread. */
    void onTaskEnd() {
        main.post(this::collect);
    }

    /** Called by a task, from its own thread. */
    void onProgress() {
        main.post(this::sendProgress);
    }

    /** Called by a task, from its own thread. Read by the app, to play it at the level of the rest. */
    void keepLoudness(String id, double lufs) {
        try {
            DownloadsDatabase.keepLoudness(db, id, lufs);
        } catch (SQLException e) {
            logger.warn("Level of " + id + " not kept: " + e);
        }
    }

    private void collect() {
        List<Download> ended = new ArrayList<>();
        for (int i = tasks.size() - 1; i >= 0; i--) {
            DownloadTask task = tasks.get(i);
            Download download = task.download;
            if (download.state.isActive()) continue;
            tasks.remove(i);
            ended.add(download);
            if (download.isCancelled) {
                forget(download, task.result);
                continue;
            }
            if (download.state.isFailed()) onFailure(task);
            if (download.state == Download.State.DONE) done++;
            else if (download.state.isFailed()) failed++;
            saveState(download);
            if (download.state == Download.State.DONE && !download.isPrivate
                    && task.result != null) {
                // Shows up at once in the other music apps
                MediaScannerConnection.scanFile(this,
                        new String[]{task.result.getPath()}, null, null);
            }
        }
        if (ended.isEmpty()) return;
        sendProgress(ended);
        if (isRunning) next();
        else sendState();
    }

    /** Some failures only last a moment: a refusal of the servers, a network that changes. */
    private void onFailure(DownloadTask task) {
        Download download = task.download;
        if (!task.canRetry || !isRunning || download.retries >= RETRIES.length) {
            logger.error(String.valueOf(task.failure), download);
            return;
        }
        long wait = RETRIES[download.retries++];
        logger.warn(task.failure + ". Again in " + wait / 1000 + " s", download);
        download.notBefore = SystemClock.elapsedRealtime() + wait;
        download.state = Download.State.NONE;
    }

    private void saveState(Download download) {
        ContentValues row = new ContentValues();
        row.put("state", download.state.ordinal());
        row.put("reason", download.state.isFailed() ? download.reason : null);
        db.update(Download.TABLE, row, "id = ?", new String[]{Integer.toString(download.id)});
    }

    private void remove(int id) {
        int index = indexOf(id);
        if (index >= 0) {
            if (queue.get(index).state.isActive()) return;
            queue.remove(index);
        }
        db.delete(Download.TABLE, "id = ?", new String[]{Integer.toString(id)});
        sendState();
    }

    private void removeAll(Download.State state) {
        if (state.isActive()) return;
        for (int i = queue.size() - 1; i >= 0; i--) {
            if (queue.get(i).state == state) queue.remove(i);
        }
        db.delete(Download.TABLE, "state = ?", new String[]{Integer.toString(state.ordinal())});
        sendState();
    }

    /** The app took them out of the database: they are no longer wanted. */
    private void cancel(int[] ids) {
        if (ids == null) return;
        for (int id : ids) {
            int index = indexOf(id);
            if (index < 0) continue;
            Download download = queue.remove(index);
            for (DownloadTask task : tasks) {
                if (task.download != download) continue;
                download.isCancelled = true;
                task.cancel();
            }
            if (!download.isCancelled) forget(download, null);
        }
        // Tells that it is over if nothing is left
        if (isRunning) next();
        else pause();
    }

    /** @param result the file it had the time to write, if any */
    private void forget(Download download, File result) {
        DownloadTask.deleteParts(getCacheDir(), download.id, null);
        if (download.state == Download.State.DONE && result != null) {
            boolean isWantedAgain = false;
            for (Download other : queue) isWantedAgain |= other.path.equals(download.path);
            if (!isWantedAgain) result.delete();
        }
        // For the app, it is not there
        download.state = Download.State.NONE;
    }

    /** @param onlyPrivate leaves the files for the user, which cannot be written */
    private void retry(boolean onlyPrivate) {
        for (Download download : queue) {
            if (!download.state.isFailed() || onlyPrivate && !download.isPrivate) continue;
            download.state = Download.State.NONE;
            saveState(download);
        }
        sendState();
    }

    // ---- What the app and the notification show ----

    private final Runnable refresh = new Runnable() {
        @Override
        public void run() {
            if (!isRunning) return;
            sendProgress();
            main.postDelayed(this, REFRESH);
        }
    };

    private void sendState() {
        Bundle data = new Bundle();
        data.putBoolean("running", isRunning);
        data.putInt("queueSize", waiting());
        send(ON_STATE, data);
    }

    private void sendProgress() {
        List<Download> active = new ArrayList<>();
        for (DownloadTask task : tasks) active.add(task.download);
        if (active.isEmpty()) return;
        if (isRunning) notification.showProgress(active, done + failed, waiting());
        sendProgress(active);
    }

    private void sendProgress(List<Download> downloads) {
        ArrayList<Bundle> bundles = new ArrayList<>();
        for (Download download : downloads) {
            Bundle bundle = new Bundle();
            bundle.putInt("id", download.id);
            bundle.putString("trackId", download.trackId);
            bundle.putLong("received", download.received);
            bundle.putLong("size", download.size);
            bundle.putInt("state", download.state.ordinal());
            bundle.putBoolean("private", download.isPrivate);
            bundle.putBoolean("isEpisode", download.isEpisode());
            bundle.putString("reason", download.reason);
            bundle.putString("video", download.video());
            bundles.add(bundle);
        }
        Bundle data = new Bundle();
        data.putParcelableArrayList("downloads", bundles);
        send(ON_PROGRESS, data);
    }

    private void send(int type, Bundle data) {
        if (app == null || !isListenedTo) return;
        Message message = Message.obtain(null, type);
        message.setData(data);
        try {
            app.send(message);
        } catch (RemoteException e) {
            isListenedTo = false; // The app is gone
        }
    }
}
