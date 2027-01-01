package io.github.petitprinc3.alchemy;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.util.Log;

import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.app.ServiceCompat;
import androidx.core.content.ContextCompat;

import java.util.List;

import io.github.petitprinc3.alchemy.surfaces.SurfacesPlugin;

/**
 * The only notification of the downloads, however many there are: how far, what is being fetched,
 * a button to pause, then what is ready.
 */
class DownloadNotification {
    static final String ACTION_PAUSE = "io.github.petitprinc3.alchemy.PAUSE_DOWNLOADS";
    static final String ACTION_RESUME = "io.github.petitprinc3.alchemy.RESUME_DOWNLOADS";

    private static final String TAG = "DownloadNotification";
    private static final String CHANNEL = "alchemy.downloads";
    private static final String OLD_CHANNEL = "alchemydownloads";
    private static final int ID = 6969;
    private static final int COLOR = 0xFF3BB2F6;

    private final DownloadService service;
    private final NotificationManagerCompat manager;
    /** What is shown: only sent again when it changes. */
    private String shown = "";
    /** The summary stays, even without the service. */
    private boolean isFinished;

    DownloadNotification(DownloadService service) {
        this.service = service;
        manager = NotificationManagerCompat.from(service);
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationChannel channel = new NotificationChannel(CHANNEL,
                service.getString(R.string.downloads_channel), NotificationManager.IMPORTANCE_LOW);
        channel.setDescription(service.getString(R.string.downloads_channel_description));
        channel.setShowBadge(false);
        NotificationManager system = service.getSystemService(NotificationManager.class);
        system.createNotificationChannel(channel);
        system.deleteNotificationChannel(OLD_CHANNEL);
    }

    /** Must come within seconds of the start of the service. False if the system refuses. */
    boolean startForeground() {
        shown = "";
        isFinished = false;
        try {
            ServiceCompat.startForeground(service, ID,
                    base(service.getString(R.string.downloads_running))
                            .setOngoing(true)
                            .setProgress(0, 0, true)
                            .addAction(action(ACTION_PAUSE, R.string.downloads_pause))
                            .build(),
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
                            ? ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC : 0);
            return true;
        } catch (Exception e) {
            Log.e(TAG, "Foreground service refused", e);
            return false;
        }
    }

    /**
     * @param finished done or failed since the start
     * @param queued   not started yet
     */
    void showProgress(List<Download> active, int finished, int queued) {
        int total = finished + active.size() + queued;
        if (total == 0) return;
        float done = finished;
        String title = "";
        for (Download download : active) {
            if (title.isEmpty()) title = download.title;
            if (download.state == Download.State.POST) {
                done += 1;
            } else if (download.size > 0) {
                done += Math.min(1, download.received / (float) download.size);
            }
        }
        int permille = Math.round(done / total * 1000);
        String count = service.getString(R.string.downloads_count,
                Math.min(total, finished + 1), total);
        String now = count + title + permille / 5;
        if (now.equals(shown)) return;
        shown = now;
        show(base(service.getString(R.string.downloads_running))
                .setContentText(title)
                .setSubText(count)
                .setProgress(1000, permille, false)
                .setOngoing(true)
                .addAction(action(ACTION_PAUSE, R.string.downloads_pause))
                .build());
    }

    void showPaused(int left) {
        stopForeground();
        if (left == 0) {
            // It may say that some are left
            if (!isFinished) manager.cancel(ID);
            return;
        }
        show(base(service.getString(R.string.downloads_paused))
                .setContentText(service.getResources()
                        .getQuantityString(R.plurals.downloads_left, left, left))
                .setAutoCancel(true)
                .addAction(action(ACTION_RESUME, R.string.downloads_resume))
                .build());
    }

    void showFinished(int done, int failed) {
        stopForeground();
        if (done + failed == 0) return;
        isFinished = true;
        String ready = service.getResources()
                .getQuantityString(R.plurals.downloads_done, done, done);
        String problems = service.getResources()
                .getQuantityString(R.plurals.downloads_failed, failed, failed);
        show(base(service.getString(R.string.downloads_done_title))
                .setContentText(failed == 0 ? ready : done == 0 ? problems
                        : ready + ". " + problems)
                .setStyle(new NotificationCompat.BigTextStyle())
                .setAutoCancel(true)
                .build());
    }

    void stopForeground() {
        shown = "";
        ServiceCompat.stopForeground(service, ServiceCompat.STOP_FOREGROUND_REMOVE);
    }

    /** The service ends. */
    void close() {
        if (!isFinished) manager.cancel(ID);
    }

    private NotificationCompat.Builder base(String title) {
        return new NotificationCompat.Builder(service, CHANNEL)
                .setSmallIcon(R.drawable.ic_logo)
                .setColor(COLOR)
                .setContentTitle(title)
                .setContentIntent(SurfacesPlugin.open(service, "downloads"))
                .setCategory(NotificationCompat.CATEGORY_PROGRESS)
                .setPriority(NotificationCompat.PRIORITY_LOW)
                .setOnlyAlertOnce(true)
                .setShowWhen(false);
    }

    private NotificationCompat.Action action(String name, int label) {
        Intent intent = new Intent(service, DownloadService.class).setAction(name);
        int flags = PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE;
        PendingIntent tap = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                && ACTION_RESUME.equals(name)
                ? PendingIntent.getForegroundService(service, 0, intent, flags)
                : PendingIntent.getService(service, 0, intent, flags);
        return new NotificationCompat.Action.Builder(0, service.getString(label), tap).build();
    }

    private void show(Notification notification) {
        if (ContextCompat.checkSelfPermission(service,
                android.Manifest.permission.POST_NOTIFICATIONS)
                != PackageManager.PERMISSION_GRANTED) return;
        manager.notify(ID, notification);
    }
}
