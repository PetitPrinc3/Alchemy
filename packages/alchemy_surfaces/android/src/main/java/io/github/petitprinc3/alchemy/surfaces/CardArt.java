package io.github.petitprinc3.alchemy.surfaces;

/**
 * The cover, laid out over the whole card of the player: large on the right, and going on to the
 * left, under the text, with the colors of its own edge.
 *
 * <p>The system covers the picture of every app with a dark veil, that only lets about a third of it
 * through. The cover is made brighter beforehand, as much as its lightest parts allow.
 *
 * <p>Only plain colors in and out: nothing here needs a phone to be checked.
 */
final class CardArt {
    /** How much of the cover is lost above, out of what does not fit: faces and titles are high. */
    private static final float ABOVE = 0.3f;
    private static final float EDGE = 0.05f;
    private static final float FADE = 0.22f;
    private static final float MOST_LIGHT = 1.7f;
    private static final float VIVID = 1.35f;

    private CardArt() {}

    /** Side of the cover, for a card of this height. */
    static int sideFor(int height) {
        return height * 3 / 2;
    }

    /** From a square cover, at the size given by {@link #sideFor}. */
    static int[] compose(int[] cover, int side, int width, int height) {
        int[] image = brighten(cover);
        float[][] edge = edgeOf(image, side);
        int[] near = soften(edge, side / 40);
        int[] far = soften(edge, side / 7);
        int left = width - side;
        int top = Math.round((side - height) * ABOVE);
        float fade = side * FADE;
        int[] card = new int[width * height];
        for (int y = 0; y < height; y++) {
            int row = (y + top) * side;
            for (int x = 0; x < width; x++) {
                float inside = (x - left) / fade;
                if (inside >= 1) {
                    card[y * width + x] = image[row + x - left];
                    continue;
                }
                // Less and less of the drawing, away from it
                int beyond = mix(far[y + top], near[y + top], x / (left + fade));
                card[y * width + x] = inside <= 0 ? beyond
                        : mix(beyond, image[row + x - left],
                                (float) (0.5 - 0.5 * Math.cos(Math.PI * inside)));
            }
        }
        return card;
    }

    private static int[] brighten(int[] cover) {
        int[] howMany = new int[256];
        for (int color : cover) howMany[Math.min(255, Math.round(lightOf(color)))]++;
        // The very lightest points do not count: often only a line of text
        int lightest = 255;
        for (int seen = 0; lightest > 1; lightest--) {
            seen += howMany[lightest];
            if (seen > cover.length * 0.03f) break;
        }
        float gain = Math.min(MOST_LIGHT, 255f / lightest);
        int[] image = new int[cover.length];
        for (int i = 0; i < cover.length; i++) {
            float light = lightOf(cover[i]);
            image[i] = 0xFF000000
                    | level(cover[i] >> 16 & 0xFF, light, gain) << 16
                    | level(cover[i] >> 8 & 0xFF, light, gain) << 8
                    | level(cover[i] & 0xFF, light, gain);
        }
        return image;
    }

    private static int level(int channel, float light, float gain) {
        float value = (light + (channel - light) * VIVID) * gain;
        return value <= 0 ? 0 : value >= 255 ? 255 : Math.round(value);
    }

    private static float lightOf(int color) {
        return 0.299f * (color >> 16 & 0xFF) + 0.587f * (color >> 8 & 0xFF)
                + 0.114f * (color & 0xFF);
    }

    /** The colors of each line, on the left of the cover: red, green, then blue. */
    private static float[][] edgeOf(int[] image, int side) {
        int band = Math.max(1, Math.round(side * EDGE));
        float[][] edge = new float[3][side];
        for (int y = 0; y < side; y++) {
            for (int x = 0; x < band; x++) {
                int color = image[y * side + x];
                for (int c = 0; c < 3; c++) {
                    edge[c][y] += (color >> 16 - 8 * c & 0xFF) / (float) band;
                }
            }
        }
        return edge;
    }

    private static int[] soften(float[][] edge, int reach) {
        int[] soft = new int[edge[0].length];
        for (int c = 0; c < 3; c++) {
            // Twice: once would leave corners in the shades
            float[] line = average(average(edge[c], reach), reach);
            for (int y = 0; y < soft.length; y++) {
                soft[y] |= 0xFF000000 | Math.round(line[y]) << 16 - 8 * c;
            }
        }
        return soft;
    }

    private static float[] average(float[] line, int reach) {
        float[] soft = new float[line.length];
        for (int i = 0; i < line.length; i++) {
            float sum = 0;
            for (int j = -reach; j <= reach; j++) {
                sum += line[Math.max(0, Math.min(line.length - 1, i + j))];
            }
            soft[i] = sum / (2 * reach + 1);
        }
        return soft;
    }

    private static int mix(int a, int b, float t) {
        int color = 0xFF000000;
        for (int shift = 0; shift <= 16; shift += 8) {
            int from = a >> shift & 0xFF;
            color |= Math.round(from + ((b >> shift & 0xFF) - from) * t) << shift;
        }
        return color;
    }
}
