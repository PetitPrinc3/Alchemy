package io.github.petitprinc3.alchemy.surfaces;

import android.app.Activity;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.SearchManager;
import android.app.WallpaperManager;
import android.appwidget.AppWidgetManager;
import android.content.ActivityNotFoundException;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.net.ConnectivityManager;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;

import java.io.IOException;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/** What the app shows outside of its screens. Works without any screen open. */
public final class SurfacesPlugin implements FlutterPlugin, MethodChannel.MethodCallHandler,
        ActivityAware, PluginRegistry.NewIntentListener {
    private static final String SCREEN = "alchemy.screen";

    private Context context;
    private MethodChannel channel;
    private ActivityPluginBinding activity;
    /** Screen asked for by the shortcut that opened the app. */
    private String screen;
    private boolean isReady;
    private PhoneMusic phoneMusic;
    private Sound sound;
    private CopyFolder copyFolder;
    /** The one of the app that runs, or null. */
    private static volatile SurfacesPlugin running;

    // ---- Tracks of other services ----

    /** The player gives up after 8 seconds, then tries again: the answer is ready by then. */
    private static final long PATIENCE = 15;

    /**
     * Asks the app where a track of another service is on YouTube Music. Waits for the answer: not
     * for the main thread.
     *
     * @return its id there, or null if it is not there
     * @throws IOException if nobody can tell now
     */
    public static String findTrack(String id) throws IOException {
        return ask("find", id);
    }

    /**
     * Asks the app for another video of a track that YouTube refuses. Waits for the answer, like
     * {@link #findTrack}.
     *
     * @param reason  why, see {@link SurfacesHost#refusal}
     * @param refused the last one it gave, if it is refused as well, or null
     * @return null if there is none
     */
    public static String findOther(String id, String reason, String refused) throws IOException {
        Map<String, Object> about = new HashMap<>();
        about.put("id", id);
        about.put("reason", reason);
        about.put("refused", refused);
        return ask("findOther", about);
    }

    private static String ask(String method, Object about) throws IOException {
        SurfacesPlugin plugin = running;
        if (plugin == null) throw new IOException("The app is not ready");
        CompletableFuture<String> answer = new CompletableFuture<>();
        new Handler(Looper.getMainLooper()).post(() ->
                plugin.channel.invokeMethod(method, about, new MethodChannel.Result() {
                    @Override
                    public void success(Object found) {
                        answer.complete((String) found);
                    }

                    @Override
                    public void error(String code, String message, Object details) {
                        answer.completeExceptionally(new IOException(message));
                    }

                    @Override
                    public void notImplemented() {
                        answer.completeExceptionally(new IOException("Nobody to ask"));
                    }
                }));
        try {
            return answer.get(PATIENCE, TimeUnit.SECONDS);
        } catch (ExecutionException | TimeoutException e) {
            throw new IOException(e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException(e);
        }
    }

    // ---- Opening the app on a screen ----

    /** Opens the app on {@code downloads}, {@code search}, {@code player}... */
    public static PendingIntent open(Context context, String screen) {
        return PendingIntent.getActivity(context, 0, intent(context, screen),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    /** The same, to start now. */
    public static Intent intent(Context context, String screen) {
        Intent intent = context.getPackageManager()
                .getLaunchIntentForPackage(context.getPackageName());
        if (intent == null) intent = new Intent();
        return intent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra(SCREEN, screen)
                .setData(Uri.fromParts("alchemy", screen, null));
    }

    /**
     * Button of a notification, which closes it. The player starts if it has to, not the screens.
     */
    public static PendingIntent command(Context context, String command, String tag, int id) {
        return CommandReceiver.intent(context, command, tag, id);
    }

    private boolean read(Intent intent) {
        if (intent == null) return false;
        if (MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH.equals(intent.getAction())) {
            String query = intent.getStringExtra(SearchManager.QUERY);
            // Handled: it must not play again when the activity is created again
            intent.setAction(Intent.ACTION_MAIN);
            PlayerCommands.send(context, "search:" + (query == null ? "" : query), () -> { });
            return true;
        }
        String asked = intent.getStringExtra(SCREEN);
        if (asked == null) return false;
        // The same intent comes back when the screen is rotated
        intent.removeExtra(SCREEN);
        if (isReady) channel.invokeMethod("open", asked);
        else screen = asked;
        return true;
    }

    @Override
    public boolean onNewIntent(Intent intent) {
        return read(intent);
    }

    // ---- Life of the plugin ----

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        channel = new MethodChannel(binding.getBinaryMessenger(), "alchemy/surfaces");
        channel.setMethodCallHandler(this);
        phoneMusic = new PhoneMusic(context, binding.getBinaryMessenger());
        sound = new Sound(context, binding.getBinaryMessenger());
        copyFolder = new CopyFolder(context, binding.getBinaryMessenger());
        // Replaced by "alchemy.playback": a channel cannot be renamed
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.getSystemService(NotificationManager.class)
                    .deleteNotificationChannel("io.github.petitprinc3.alchemy.audio");
        }
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        phoneMusic.dispose();
        sound.dispose();
        copyFolder.dispose();
        if (running == this) running = null;
        if (!isReady) return;
        isReady = false;
        LyricsNotice.close();
        PlayerCommands.setPlayer(null);
        PlayerState.freeze(context);
        PlayerWidget.updateAll(context);
    }

    @Override
    public void onAttachedToActivity(ActivityPluginBinding binding) {
        activity = binding;
        binding.addOnNewIntentListener(this);
        binding.addActivityResultListener(copyFolder);
        copyFolder.setActivity(binding.getActivity());
        read(binding.getActivity().getIntent());
    }

    @Override
    public void onDetachedFromActivity() {
        if (activity != null) {
            activity.removeOnNewIntentListener(this);
            activity.removeActivityResultListener(copyFolder);
        }
        copyFolder.setActivity(null);
        activity = null;
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity();
    }

    // ---- Calls ----

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "ready":
                isReady = true;
                running = this;
                PlayerCommands.setPlayer(channel);
                PlaybackGuard.watch(context);
                result.success(screen);
                screen = null;
                break;
            case "update":
                Map<String, Object> data = call.arguments();
                PlayerState.set(context, data);
                PlayerWidget.updateAll(context);
                MediaCard.update(PlayerState.get(context));
                PlaybackGuard.watch(context);
                result.success(null);
                break;
            case "setLyrics":
                LyricsNotice.setSong(context, call.arguments());
                result.success(null);
                break;
            case "setLyricsPlace":
                LyricsNotice.setPlace(call.arguments());
                result.success(null);
                break;
            case "interrupted":
                PlaybackGuard.setInterrupted(Boolean.TRUE.equals(call.arguments));
                result.success(null);
                break;
            case "checkPlayback":
                result.success(PlaybackGuard.check());
                break;
            case "batteryRules":
                result.success(BatteryRules.describe(context));
                break;
            case "startServer":
                try {
                    result.success(((SurfacesHost) context).startServer());
                } catch (IOException | ClassCastException e) {
                    result.error("SERVER", String.valueOf(e), null);
                }
                break;
            case "refusal":
                refusal((String) call.arguments, result);
                break;
            case "prepare":
                ((SurfacesHost) context).prepare(call.argument("id"),
                        Boolean.TRUE.equals(call.argument("isAddressOnly")));
                result.success(null);
                break;
            case "setQualities":
                ((SurfacesHost) context).setQualities(
                        Boolean.TRUE.equals(call.argument("isLowOnWifi")),
                        Boolean.TRUE.equals(call.argument("isLowOnMobile")));
                result.success(null);
                break;
            case "isMetered":
                result.success(context.getSystemService(ConnectivityManager.class)
                        .isActiveNetworkMetered());
                break;
            case "forgetOther":
                ((SurfacesHost) context).forgetOther((String) call.arguments);
                result.success(null);
                break;
            case "addWidget":
                result.success(addWidget("shortcuts".equals(call.arguments)
                        ? ShortcutsWidget.class : PlayerWidget.class));
                break;
            case "openWallpaper":
                result.success(openWallpaper());
                break;
            case "isWallpaperSet":
                result.success(WaveWallpaper.isSet(context));
                break;
            case "setReactive":
                WaveWallpaper.setReactive(context, Boolean.TRUE.equals(call.arguments));
                result.success(null);
                break;
            default:
                result.notImplemented();
        }
    }

    private void refusal(String video, MethodChannel.Result result) {
        Handler main = new Handler(Looper.getMainLooper());
        new Thread(() -> {
            String reason = ((SurfacesHost) context).refusal(video);
            main.post(() -> result.success(reason));
        }, "refusal").start();
    }

    private boolean addWidget(Class<?> widget) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false;
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        return manager.isRequestPinAppWidgetSupported()
                && manager.requestPinAppWidget(new ComponentName(context, widget), null, null);
    }

    private boolean openWallpaper() {
        return start(new Intent(WallpaperManager.ACTION_CHANGE_LIVE_WALLPAPER)
                .putExtra(WallpaperManager.EXTRA_LIVE_WALLPAPER_COMPONENT,
                        WaveWallpaper.component(context)))
                // Some manufacturers only offer the list
                || start(new Intent(WallpaperManager.ACTION_LIVE_WALLPAPER_CHOOSER));
    }

    private boolean start(Intent intent) {
        Activity from = activity == null ? null : activity.getActivity();
        try {
            if (from != null) from.startActivity(intent);
            else context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
            return true;
        } catch (ActivityNotFoundException | SecurityException e) {
            return false;
        }
    }
}
