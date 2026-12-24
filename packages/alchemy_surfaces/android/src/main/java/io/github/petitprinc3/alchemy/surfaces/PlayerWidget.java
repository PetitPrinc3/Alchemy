package io.github.petitprinc3.alchemy.surfaces;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Shader;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.util.SizeF;
import android.view.View;
import android.widget.RemoteViews;

/** The mini player, on the home screen: the liquid shows how far the song is. */
public final class PlayerWidget extends AppWidgetProvider {
    private static final SizeF USUAL = new SizeF(300, 80);
    /** The surface moves by about one pixel in this time. */
    private static final long REFRESH = 10_000;

    private static final Handler handler = new Handler(Looper.getMainLooper());
    private static Runnable refresh;

    // Read again only when the song changes
    private static String coverPath;
    private static Bitmap cover;

    static void updateAll(Context context) {
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        if (manager == null) return;
        int[] ids = manager.getAppWidgetIds(new ComponentName(context, PlayerWidget.class));
        if (refresh != null) handler.removeCallbacks(refresh);
        refresh = null;
        if (ids.length == 0) return;

        PowerManager power = context.getSystemService(PowerManager.class);
        PlayerState state = PlayerState.get(context);
        for (int id : ids) manager.updateAppWidget(id, build(context, manager, id, state));

        if (!state.isPlaying) return;
        Context app = context.getApplicationContext();
        refresh = () -> updateWhenSeen(app, power);
        handler.postDelayed(refresh, REFRESH);
    }

    private static void updateWhenSeen(Context context, PowerManager power) {
        if (power.isInteractive()) {
            updateAll(context);
        } else {
            handler.postDelayed(refresh, REFRESH);
        }
    }

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        updateAll(context);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id,
            Bundle options) {
        manager.updateAppWidget(id, build(context, manager, id, PlayerState.get(context)));
    }

    private static RemoteViews build(Context context, AppWidgetManager manager, int id,
            PlayerState state) {
        return WidgetSizes.build(manager, id, USUAL,
                (width, height) -> build(context, state, width, height));
    }

    private static RemoteViews build(Context context, PlayerState state, float width,
            float height) {
        boolean isWide = width >= 220;
        boolean isTall = height >= 112;
        RemoteViews views = new RemoteViews(context.getPackageName(),
                !isWide ? R.layout.widget_player_small
                        : isTall ? R.layout.widget_player_large : R.layout.widget_player_wide);

        views.setImageViewBitmap(R.id.liquid, background(context, state, width, height));
        Bitmap image = cover(context, state);
        if (image == null) {
            views.setImageViewResource(R.id.cover, R.drawable.widget_no_cover);
        } else {
            views.setImageViewBitmap(R.id.cover, image);
        }

        boolean isEmpty = state.isEmpty();
        views.setTextViewText(R.id.title, isEmpty ? "Alchemy" : state.title);
        views.setTextViewText(R.id.artist,
                isEmpty ? context.getString(R.string.widget_nothing) : state.artist);
        views.setImageViewResource(R.id.toggle,
                state.isPlaying ? R.drawable.ic_pause : R.drawable.ic_play);
        views.setContentDescription(R.id.toggle, context.getString(
                state.isPlaying ? R.string.widget_pause : R.string.widget_play));

        views.setOnClickPendingIntent(android.R.id.background,
                SurfacesPlugin.open(context, isEmpty ? "home" : "player"));
        views.setOnClickPendingIntent(R.id.toggle, CommandReceiver.intent(context, "toggle"));
        if (isWide) {
            // The title needs the room more than this button does
            views.setViewVisibility(R.id.previous,
                    isTall || width >= 330 ? View.VISIBLE : View.GONE);
            views.setOnClickPendingIntent(R.id.previous,
                    CommandReceiver.intent(context, "previous"));
            views.setOnClickPendingIntent(R.id.next, CommandReceiver.intent(context, "next"));
            boolean isLoved = state.loved == 1;
            views.setViewVisibility(R.id.love, state.loved < 0 ? View.GONE : View.VISIBLE);
            views.setImageViewResource(R.id.love,
                    isLoved ? R.drawable.ic_heart_gold : R.drawable.ic_heart);
            views.setContentDescription(R.id.love, context.getString(
                    isLoved ? R.string.widget_unlove : R.string.widget_love));
            views.setOnClickPendingIntent(R.id.love, CommandReceiver.intent(context, "love"));
        }
        return views;
    }

    // ---- Drawings ----

    private static float cornerRadius(Context context, float density) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            try {
                return context.getResources().getDimension(
                        android.R.dimen.system_app_widget_background_radius)
                        / context.getResources().getDisplayMetrics().density * density;
            } catch (Resources.NotFoundException ignored) {
                // Older launchers
            }
        }
        return 24 * density;
    }

    /** Lying on its side, like the mini player of the app: fills from the left. */
    private static Bitmap background(Context context, PlayerState state, float width,
            float height) {
        // Sent to another process at each update: no larger than needed
        float density = Math.min(2, context.getResources().getDisplayMetrics().density);
        int w = Math.max(1, Math.round(width * density));
        int h = Math.max(1, Math.round(height * density));
        Bitmap bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        Path outline = new Path();
        float radius = cornerRadius(context, density);
        outline.addRoundRect(0, 0, w, h, radius, radius, Path.Direction.CW);

        Bitmap liquid = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas inside = new Canvas(liquid);
        // A quarter turn puts the bottom of the flask on the left
        inside.translate(w, 0);
        inside.rotate(90);
        float level = state.isEmpty() ? 0.12f : 0.03f + 0.94f * state.progress();
        new WaveRenderer().draw(inside, h, w, level, 4 * density, 74 * density,
                state.progress() * 40, state.glass, state.liquid, false);

        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setShader(new BitmapShader(liquid, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP));
        canvas.drawPath(outline, paint);
        liquid.recycle();
        return bitmap;
    }

    private static Bitmap cover(Context context, PlayerState state) {
        if (state.cover == null) return null;
        if (state.cover.equals(coverPath)) return cover;
        int size = Math.round(96 * Math.min(2.5f,
                context.getResources().getDisplayMetrics().density));
        coverPath = state.cover;
        cover = rounded(state.cover, size);
        return cover;
    }

    private static Bitmap rounded(String path, int size) {
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(path, options);
        if (options.outWidth <= 0) return null;
        options.inSampleSize = Math.max(1,
                Integer.highestOneBit(Math.min(options.outWidth, options.outHeight) / size));
        options.inJustDecodeBounds = false;
        Bitmap source = BitmapFactory.decodeFile(path, options);
        if (source == null) return null;

        float scale = (float) size / Math.min(source.getWidth(), source.getHeight());
        Matrix matrix = new Matrix();
        matrix.setScale(scale, scale);
        matrix.postTranslate((size - source.getWidth() * scale) / 2,
                (size - source.getHeight() * scale) / 2);
        BitmapShader shader =
                new BitmapShader(source, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
        shader.setLocalMatrix(matrix);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
        paint.setShader(shader);
        Bitmap result = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        new Canvas(result).drawRoundRect(0, 0, size, size, size * 0.2f, size * 0.2f, paint);
        source.recycle();
        return result;
    }
}
