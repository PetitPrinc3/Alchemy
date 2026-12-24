package io.github.petitprinc3.alchemy.surfaces;

import android.animation.ValueAnimator;
import android.app.WallpaperColors;
import android.app.WallpaperManager;
import android.content.ComponentName;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.service.wallpaper.WallpaperService;
import android.util.Log;
import android.view.Choreographer;
import android.view.SurfaceHolder;

/**
 * The liquid of the player, behind the lock screen and the home screen. It rises with the song and
 * takes the color of its cover.
 *
 * Drawn again at each frame of the display while something moves, and not at all otherwise: a
 * paused song costs nothing.
 */
public final class WaveWallpaper extends WallpaperService {
    private static final String TAG = "WaveWallpaper";
    private static final String FILE = "alchemy_wave";

    private static volatile Boolean isReactive;

    static void setReactive(Context context, boolean value) {
        isReactive = value;
        context.getSharedPreferences(FILE, MODE_PRIVATE).edit()
                .putBoolean("reactive", value).apply();
    }

    private static boolean isReactive(Context context) {
        Boolean known = isReactive;
        if (known == null) {
            isReactive = known = context.getSharedPreferences(FILE, MODE_PRIVATE)
                    .getBoolean("reactive", false);
        }
        return known;
    }

    static ComponentName component(Context context) {
        return new ComponentName(context, WaveWallpaper.class);
    }

    static boolean isSet(Context context) {
        WallpaperManager manager = WallpaperManager.getInstance(context);
        android.app.WallpaperInfo info = manager.getWallpaperInfo();
        if (is(info, context)) return true;
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE
                && is(manager.getWallpaperInfo(WallpaperManager.FLAG_LOCK), context);
    }

    private static boolean is(android.app.WallpaperInfo info, Context context) {
        return info != null && component(context).equals(info.getComponent());
    }

    @Override
    public Engine onCreateEngine() {
        return new WaveEngine();
    }

    private final class WaveEngine extends Engine implements Choreographer.FrameCallback {
        private final Handler handler = new Handler(Looper.getMainLooper());
        private final WaveRenderer renderer = new WaveRenderer();
        private final WaveMotion motion = new WaveMotion();
        private final BeatListener beat = new BeatListener();
        private final Runnable onChange = () -> handler.post(this::onPlayerChanged);
        private final Runnable slowly = this::wake;

        private PlayerState player;
        private boolean isVisible;
        private boolean isRunning;
        private long lastFrame;

        private int glassFrom;
        private int glassTo;
        private int liquidFrom;
        private int liquidTo;
        /** From 0 to 1 while the colors change. */
        private float tint = 1;

        private float density;
        private boolean isCalm;

        @Override
        public void onCreate(SurfaceHolder holder) {
            super.onCreate(holder);
            density = getResources().getDisplayMetrics().density;
            player = PlayerState.get(WaveWallpaper.this);
            glassFrom = glassTo = glassOf(player);
            liquidFrom = liquidTo = liquidOf(player);
            motion.level = goal();
            setTouchEventsEnabled(false);
            PlayerState.listen(onChange);
        }

        @Override
        public void onDestroy() {
            PlayerState.forget(onChange);
            stop();
            beat.release();
            super.onDestroy();
        }

        // Darker than in the app: the clock, the icons and their names are above
        private int glassOf(PlayerState state) {
            return WaveRenderer.mix(state.glass, Color.BLACK, 0.42f);
        }

        private int liquidOf(PlayerState state) {
            return WaveRenderer.mix(state.liquid, Color.BLACK, 0.08f);
        }

        private float goal() {
            // Something to see while choosing the wallpaper
            if (player.isEmpty()) return isPreview() ? 0.45f : WaveMotion.REST_LEVEL;
            return WaveMotion.levelFor(player.progress());
        }

        private boolean isFlowing() {
            return player.isPlaying || (isPreview() && player.isEmpty());
        }

        private void onPlayerChanged() {
            PlayerState next = PlayerState.get(WaveWallpaper.this);
            int glass = glassOf(next);
            int liquid = liquidOf(next);
            if (glass != glassTo || liquid != liquidTo) {
                glassFrom = WaveRenderer.mix(glassFrom, glassTo, tint);
                liquidFrom = WaveRenderer.mix(liquidFrom, liquidTo, tint);
                glassTo = glass;
                liquidTo = liquid;
                tint = 0;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) notifyColorsChanged();
            }
            player = next;
            wake();
        }

        @Override
        public WallpaperColors onComputeColors() {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O_MR1) return null;
            return new WallpaperColors(
                    Color.valueOf(liquidTo), Color.valueOf(glassTo), null);
        }

        @Override
        public void onVisibilityChanged(boolean visible) {
            isVisible = visible;
            if (visible) {
                PowerManager power = (PowerManager) getSystemService(POWER_SERVICE);
                // Animations turned off by the user, or battery saver
                isCalm = power.isPowerSaveMode()
                        || (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                                && !ValueAnimator.areAnimatorsEnabled());
                // The level goes on while the screen is off: start from the right one
                motion.wakeUp(goal(), isCalm ? 0 : 0.5f);
                wake();
            } else {
                stop();
                beat.follow(WaveWallpaper.this, 0);
            }
        }

        @Override
        public void onSurfaceChanged(SurfaceHolder holder, int format, int width, int height) {
            super.onSurfaceChanged(holder, format, width, height);
            draw(holder);
            wake();
        }

        @Override
        public void onSurfaceRedrawNeeded(SurfaceHolder holder) {
            draw(holder);
        }

        @Override
        public void onSurfaceDestroyed(SurfaceHolder holder) {
            isVisible = false;
            stop();
            super.onSurfaceDestroyed(holder);
        }

        @Override
        public Bundle onCommand(String action, int x, int y, int z, Bundle extras,
                boolean isResultRequested) {
            if (WallpaperManager.COMMAND_TAP.equals(action) && !isCalm) {
                motion.stir(0.6f);
                wake();
            }
            return super.onCommand(action, x, y, z, extras, isResultRequested);
        }

        private void wake() {
            handler.removeCallbacks(slowly);
            if (!isVisible || isRunning) return;
            isRunning = true;
            lastFrame = 0;
            Choreographer.getInstance().postFrameCallback(this);
        }

        private void stop() {
            handler.removeCallbacks(slowly);
            isRunning = false;
            Choreographer.getInstance().removeFrameCallback(this);
        }

        @Override
        public void doFrame(long now) {
            if (!isRunning) return;
            float dt = lastFrame == 0 ? 0 : (now - lastFrame) / 1e9f;
            lastFrame = now;

            boolean isFlowing = isFlowing() && !isCalm;
            boolean isListening = isFlowing && player.isPlaying
                    && isReactive(WaveWallpaper.this);
            beat.follow(WaveWallpaper.this, isListening ? player.session : 0);

            float goal = goal();
            motion.advance(dt, goal, isFlowing, isListening ? beat.read(dt) : 0);
            tint = Math.min(1, tint + dt / 0.9f);
            draw(getSurfaceHolder());

            if (motion.isSettled(goal, isFlowing) && tint == 1) {
                isRunning = false;
                // Without animations, the level still follows the song
                if (player.isPlaying) handler.postDelayed(slowly, 2000);
                return;
            }
            Choreographer.getInstance().postFrameCallback(this);
        }

        private void draw(SurfaceHolder holder) {
            if (!holder.getSurface().isValid()) return;
            Canvas canvas = null;
            try {
                canvas = holder.getSurface().lockHardwareCanvas();
                float smooth = tint * tint * (3 - 2 * tint);
                renderer.draw(canvas, canvas.getWidth(), canvas.getHeight(),
                        motion.shownLevel(),
                        11 * density * motion.swell(),
                        250 * density,
                        motion.phase,
                        WaveRenderer.mix(glassFrom, glassTo, smooth),
                        WaveRenderer.mix(liquidFrom, liquidTo, smooth),
                        true);
            } catch (IllegalStateException | IllegalArgumentException e) {
                // The surface went away in between
                Log.w(TAG, "Frame skipped", e);
            } finally {
                if (canvas != null) holder.getSurface().unlockCanvasAndPost(canvas);
            }
        }
    }
}
