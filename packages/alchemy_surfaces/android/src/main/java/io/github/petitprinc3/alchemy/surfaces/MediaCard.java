package io.github.petitprinc3.alchemy.surfaces;

import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.ComposeShader;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.Shader;
import android.media.MediaMetadata;
import android.media.session.MediaController;
import android.media.session.MediaSession;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The card of the player, in the notifications and on the lock screen.
 *
 * <p>Since Android 13, the system draws it alone: an app no longer chooses its layout nor its
 * colors, both come from the artwork. So the artwork made for it is not the bare cover but a scene
 * of its size: the flask on the left, under the text, the cover on the right, and the liquid. The
 * system then takes its colors, buttons included, from the ones of the app.
 *
 * <p>Only this card reads {@code METADATA_KEY_ART} first. The cover itself stays where the car, a
 * watch or a speaker look for it.
 */
final class MediaCard {
    private static final String TAG = "MediaCard";
    private static final int WIDTH = 840;
    private static final int HEIGHT = 408;

    /** Their systems draw a card of their own, some with the artwork in a small square. */
    private static final List<String> OTHER_CARDS = Arrays.asList(
            "samsung", "xiaomi", "redmi", "poco", "oppo", "realme", "oneplus", "vivo", "iqoo",
            "huawei", "honor");

    private static final ExecutorService painter = Executors.newSingleThreadExecutor();
    private static final Handler main = new Handler(Looper.getMainLooper());

    private static String wanted = "";
    private static String painted = "";
    private static String track = "";
    private static Bitmap art;
    private static MediaSession watched;

    private MediaCard() {}

    /** Always on the main thread. */
    static void update(PlayerState state) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU
                || OTHER_CARDS.contains(Build.MANUFACTURER.toLowerCase(Locale.ROOT))) {
            return;
        }
        track = state.id;
        if (state.isEmpty()) {
            wanted = painted = "";
            art = null;
            return;
        }
        String key = state.id + state.cover + state.glass + state.liquid;
        if (!key.equals(wanted)) {
            wanted = key;
            painter.execute(() -> {
                Bitmap scene = paint(state.cover, state.glass, state.liquid);
                main.post(() -> {
                    if (!key.equals(wanted)) return; // Skipped meanwhile
                    painted = key;
                    art = scene;
                    apply();
                });
            });
        } else if (key.equals(painted)) {
            apply();
        }
    }

    /**
     * Adds the scene to what the session says of the track. The plugin of the player has no way in
     * for that: it is reached through its fields, and the card just shows the cover if they change.
     */
    private static void apply() {
        if (art == null) return;
        try {
            Class<?> type = Class.forName("com.ryanheise.audioservice.AudioService");
            Object service = read(type, "instance", null);
            if (service == null) return;
            Object compat = read(type, "mediaSession", service);
            if (compat == null) return;
            MediaSession session =
                    (MediaSession) compat.getClass().getMethod("getMediaSession").invoke(compat);
            if (session == null) return;
            MediaController controller = session.getController();
            if (session != watched) {
                watched = session;
                controller.registerCallback(new MediaController.Callback() {
                    @Override
                    public void onMetadataChanged(MediaMetadata metadata) {
                        // Said again without the scene: a length read later, for instance
                        if (session == watched) apply();
                    }
                }, main);
            }
            MediaMetadata metadata = controller.getMetadata();
            if (metadata == null
                    || !track.equals(metadata.getString(MediaMetadata.METADATA_KEY_MEDIA_ID))
                    || metadata.getBitmap(MediaMetadata.METADATA_KEY_ART) != null) {
                return;
            }
            session.setMetadata(new MediaMetadata.Builder(metadata)
                    .putBitmap(MediaMetadata.METADATA_KEY_ART, art)
                    .build());
            // The card is only drawn again with its notification
            Method notify = type.getDeclaredMethod("updateNotification");
            notify.setAccessible(true);
            notify.invoke(service);
        } catch (ReflectiveOperationException | RuntimeException e) {
            Log.w(TAG, "The card keeps the cover alone", e);
            art = null;
        }
    }

    private static Object read(Class<?> type, String name, Object from)
            throws ReflectiveOperationException {
        Field field = type.getDeclaredField(name);
        field.setAccessible(true);
        return field.get(from);
    }

    // ---- The scene ----

    private static Bitmap paint(String cover, int glass, int liquid) {
        Bitmap source = cover == null ? null : decode(cover);
        Bitmap scene = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(scene);
        // Between the two colors, for the system to find them in its buttons
        int base = WaveRenderer.mix(glass, liquid, 0.3f);
        canvas.drawColor(base);
        if (source != null) paintCover(canvas, source);
        // The liquid, over the foot of the cover. Without one, there is more of it
        new WaveRenderer().pour(canvas, WIDTH, HEIGHT, source == null ? 0.5f : 0.3f,
                source == null ? 16 : 9, 330, 1.1f, base, liquid);
        return scene;
    }

    /** As high as the card, on the right. It comes out of the flask. */
    private static void paintCover(Canvas canvas, Bitmap source) {
        BitmapShader image =
                new BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
        float scale = Math.max(
                (float) HEIGHT / source.getHeight(), (float) HEIGHT / source.getWidth());
        float left = WIDTH - HEIGHT;
        Matrix place = new Matrix();
        place.setScale(scale, scale);
        place.postTranslate(left + (HEIGHT - source.getWidth() * scale) / 2,
                (HEIGHT - source.getHeight() * scale) / 2);
        image.setLocalMatrix(place);
        LinearGradient fade = new LinearGradient(left, 0, left + HEIGHT * 0.62f, 0,
                0x00FFFFFF, 0xFFFFFFFF, Shader.TileMode.CLAMP);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        paint.setShader(new ComposeShader(fade, image, PorterDuff.Mode.SRC_IN));
        canvas.drawRect(left, 0, WIDTH, HEIGHT, paint);
    }

    private static Bitmap decode(String path) {
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, options);
        options.inJustDecodeBounds = false;
        options.inSampleSize = 1;
        while (Math.min(options.outWidth, options.outHeight) / (options.inSampleSize * 2)
                >= HEIGHT) {
            options.inSampleSize *= 2;
        }
        return BitmapFactory.decodeFile(path, options);
    }
}
