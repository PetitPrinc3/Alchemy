package io.github.petitprinc3.alchemy.surfaces;

import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Shader;

/** The liquid of the player, same waves as in the app (see liquid.dart). */
final class WaveRenderer {
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();

    private final Matrix place = new Matrix();

    private int shadedHeight;
    private int shadedColor;
    private Shader shade;

    /**
     * Draws a flask of {@code width} by {@code height} pixels, filled up to {@code level}.
     *
     * @param amplitude  height of the waves, in pixels
     * @param wavelength in pixels
     * @param phase      in radians, grows with time
     */
    void draw(Canvas canvas, float width, float height, float level, float amplitude,
            float wavelength, float phase, int glass, int liquid, boolean isShaded) {
        canvas.drawColor(glass);
        float surface = height * (1 - level);

        paint.setShader(null);
        if (isShaded) {
            paint.setColor(mix(glass, liquid, 0.22f));
            wave(width, height, surface - amplitude * 2.4f, amplitude * 1.1f, wavelength * 1.7f,
                    phase * 0.6f + 2);
            canvas.drawPath(path, paint);
        }
        paint.setColor(mix(glass, liquid, 0.5f));
        wave(width, height, surface - amplitude * 1.2f, amplitude, wavelength * 1.35f, -phase);
        canvas.drawPath(path, paint);

        if (isShaded) paint.setShader(shade((int) height, liquid, surface - amplitude));
        paint.setColor(liquid);
        wave(width, height, surface, amplitude, wavelength, phase);
        canvas.drawPath(path, paint);
    }

    /** Two waves over what is already there, still. The one behind lets it show through. */
    void pour(Canvas canvas, float width, float height, float level, float amplitude,
            float wavelength, float phase, int glass, int liquid) {
        float surface = height * (1 - level);
        paint.setShader(null);
        paint.setColor(mix(glass, liquid, 0.5f) & 0x00FFFFFF | 0x99000000);
        wave(width, height, surface - amplitude * 1.6f, amplitude, wavelength * 1.35f, -phase);
        canvas.drawPath(path, paint);
        paint.setColor(liquid & 0x00FFFFFF | 0xE6000000);
        wave(width, height, surface, amplitude, wavelength, phase);
        canvas.drawPath(path, paint);
    }

    private void wave(float width, float height, float surface, float amplitude,
            float wavelength, float swell) {
        float step = Math.max(2, width / 120);
        path.rewind();
        path.moveTo(-step, height);
        // Two sines of unrelated lengths: the pattern never visibly repeats
        for (float x = -step; x < width + step * 2; x += step) {
            double q = x / wavelength * 2 * Math.PI;
            path.lineTo(x, surface + amplitude * (float) (
                    0.72 * Math.sin(q + swell * 1.15) + 0.28 * Math.sin(q * 1.7 - swell * 0.8)));
        }
        path.lineTo(width + step * 2, height);
        path.close();
    }

    /** Deeper means darker. Only made again when the color changes, then moved with the surface. */
    private Shader shade(int height, int liquid, float top) {
        if (shade == null || shadedHeight != height || shadedColor != liquid) {
            shadedHeight = height;
            shadedColor = liquid;
            shade = new LinearGradient(0, 0, 0, height,
                    liquid, mix(liquid, Color.BLACK, 0.72f), Shader.TileMode.CLAMP);
        }
        place.setTranslate(0, top);
        shade.setLocalMatrix(place);
        return shade;
    }

    static int mix(int a, int b, float t) {
        return Color.argb(
                Math.round(Color.alpha(a) + (Color.alpha(b) - Color.alpha(a)) * t),
                Math.round(Color.red(a) + (Color.red(b) - Color.red(a)) * t),
                Math.round(Color.green(a) + (Color.green(b) - Color.green(a)) * t),
                Math.round(Color.blue(a) + (Color.blue(b) - Color.blue(a)) * t));
    }
}
