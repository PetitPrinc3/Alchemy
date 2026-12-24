package io.github.petitprinc3.alchemy.surfaces;

import android.content.ComponentName;
import android.content.Context;
import android.media.browse.MediaBrowser;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.util.ArrayList;
import java.util.List;

import io.flutter.plugin.common.MethodChannel;

/**
 * Sends the taps of the widgets to the player, starting it if needed: no screen has to be open.
 * Main thread only.
 */
final class PlayerCommands {
    private static final String TAG = "PlayerCommands";
    private static final String SERVICE = "com.ryanheise.audioservice.AudioService";
    /** A receiver has 10 seconds: enough for a cold start. */
    private static final long PATIENCE = 9000;

    private static final class Command {
        final String name;
        final Runnable onDone;

        Command(String name, Runnable onDone) {
            this.name = name;
            this.onDone = onDone;
        }
    }

    private static final Handler handler = new Handler(Looper.getMainLooper());
    private static final List<Command> waiting = new ArrayList<>();
    /** Set while the player listens. */
    private static MethodChannel player;
    private static MediaBrowser browser;

    static void setPlayer(MethodChannel channel) {
        player = channel;
        if (channel == null) return;
        List<Command> commands = new ArrayList<>(waiting);
        waiting.clear();
        for (Command command : commands) deliver(command);
    }

    static void send(Context context, String name, Runnable onDone) {
        Command command = new Command(name, onDone);
        if (player != null) {
            deliver(command);
            return;
        }
        waiting.add(command);
        connect(context.getApplicationContext());
        handler.postDelayed(() -> {
            if (waiting.remove(command)) {
                Log.w(TAG, "The player did not start: " + name);
                onDone.run();
            }
        }, PATIENCE);
    }

    private static void deliver(Command command) {
        player.invokeMethod("command", command.name, new MethodChannel.Result() {
            @Override
            public void success(Object result) {
                command.onDone.run();
            }

            @Override
            public void error(String code, String message, Object details) {
                Log.w(TAG, command.name + ": " + message);
                command.onDone.run();
            }

            @Override
            public void notImplemented() {
                command.onDone.run();
            }
        });
    }

    /** Binding to the playback service starts the engine, and with it the player. */
    private static void connect(Context context) {
        if (browser != null) return;
        browser = new MediaBrowser(context, new ComponentName(context, SERVICE),
                new MediaBrowser.ConnectionCallback() {
                    @Override
                    public void onConnectionFailed() {
                        Log.w(TAG, "Playback service unreachable");
                        disconnect();
                    }
                }, null);
        try {
            browser.connect();
        } catch (IllegalStateException e) {
            Log.w(TAG, "Playback service not started", e);
            browser = null;
            return;
        }
        // Once it plays, the service holds on its own
        handler.postDelayed(PlayerCommands::disconnect, PATIENCE * 2);
    }

    private static void disconnect() {
        if (browser == null) return;
        browser.disconnect();
        browser = null;
    }
}
