package io.github.petitprinc3.alchemy.surfaces;

import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;

/** Buttons of the widgets and of the notifications. */
public final class CommandReceiver extends BroadcastReceiver {
    private static final String ACTION = "io.github.petitprinc3.alchemy.surfaces.COMMAND";

    /** Of the notification that the button is on: it goes away once used. */
    private static final String TAG = "tag";
    private static final String ID = "id";

    static PendingIntent intent(Context context, String command) {
        return intent(context, command, null, 0);
    }

    static PendingIntent intent(Context context, String command, String tag, int id) {
        Intent intent = new Intent(context, CommandReceiver.class)
                .setAction(ACTION)
                // Two intents are the same unless their address differs
                .setData(Uri.fromParts("alchemy", command, null));
        if (tag != null) intent.putExtra(TAG, tag).putExtra(ID, id);
        return PendingIntent.getBroadcast(context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        Uri data = intent.getData();
        if (data == null) return;
        String tag = intent.getStringExtra(TAG);
        if (tag != null) {
            context.getSystemService(NotificationManager.class)
                    .cancel(tag, intent.getIntExtra(ID, 0));
        }
        PendingResult result = goAsync();
        PlayerCommands.send(context, data.getSchemeSpecificPart(), result::finish);
    }
}
