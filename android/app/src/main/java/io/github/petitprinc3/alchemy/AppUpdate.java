package io.github.petitprinc3.alchemy;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.net.Uri;
import android.os.Build;
import android.util.Log;

import androidx.core.app.NotificationCompat;
import androidx.core.app.NotificationManagerCompat;
import androidx.core.content.FileProvider;

import java.io.File;

import io.github.petitprinc3.alchemy.surfaces.SurfacesPlugin;

/** New versions of the app: tells about them, and hands them to the installer of Android. */
final class AppUpdate {
    private static final String TAG = "AppUpdate";
    private static final String CHANNEL = "alchemy.updates";
    private static final int NOTIFICATION = 7002;
    private static final int COLOR = 0xFF3BB2F6;

    private AppUpdate() {
    }

    /**
     * Android checks the signature by itself, and asks the user.
     *
     * @return null once the installer is open, or "broken" or "other" when it is not this app
     */
    static String install(Context context, String path) {
        File file = new File(path);
        PackageInfo info = context.getPackageManager().getPackageArchiveInfo(path, 0);
        if (info == null) return "broken";
        // Another application would be installed next to this one
        if (!context.getPackageName().equals(info.packageName)) return "other";
        Uri address = FileProvider.getUriForFile(context,
                context.getPackageName() + ".updates", file);
        context.startActivity(new Intent(Intent.ACTION_VIEW)
                .setDataAndType(address, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_GRANT_READ_URI_PERMISSION));
        return null;
    }

    static void tell(Context context, String version) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = new NotificationChannel(CHANNEL,
                    context.getString(R.string.updates_channel),
                    NotificationManager.IMPORTANCE_LOW);
            context.getSystemService(NotificationManager.class).createNotificationChannel(channel);
        }
        try {
            NotificationManagerCompat.from(context).notify(NOTIFICATION,
                    new NotificationCompat.Builder(context, CHANNEL)
                            .setSmallIcon(R.drawable.ic_logo)
                            .setColor(COLOR)
                            .setContentTitle(context.getString(R.string.updates_title, version))
                            .setContentText(context.getString(R.string.updates_text))
                            .setPriority(NotificationCompat.PRIORITY_LOW)
                            .setAutoCancel(true)
                            .setContentIntent(SurfacesPlugin.open(context, "updates"))
                            .build());
        } catch (SecurityException e) {
            Log.w(TAG, "Notifications are not allowed");
        }
    }
}
