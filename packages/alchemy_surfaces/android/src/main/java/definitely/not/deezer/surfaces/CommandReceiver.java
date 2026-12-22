package definitely.not.deezer.surfaces;

import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.net.Uri;

/** Buttons of the widgets. */
public final class CommandReceiver extends BroadcastReceiver {
    private static final String ACTION = "definitely.not.deezer.surfaces.COMMAND";

    static PendingIntent intent(Context context, String command) {
        Intent intent = new Intent(context, CommandReceiver.class)
                .setAction(ACTION)
                // Two intents are the same unless their address differs
                .setData(Uri.fromParts("alchemy", command, null));
        return PendingIntent.getBroadcast(context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        Uri data = intent.getData();
        if (data == null) return;
        PendingResult result = goAsync();
        PlayerCommands.send(context, data.getSchemeSpecificPart(), result::finish);
    }
}
