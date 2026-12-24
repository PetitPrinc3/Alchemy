package io.github.petitprinc3.alchemy.surfaces;

/**
 * Moves the liquid, one frame at a time. Knows nothing of Android: only of time, so that it is the
 * same motion at 60, 90 or 120 Hz.
 */
final class WaveMotion {
    /** Height of the liquid when nothing plays. */
    static final float REST_LEVEL = 0.12f;

    float level = REST_LEVEL;
    float phase;
    /** 0 still, 1 flowing. */
    float flow;
    /** Loudness of the beat, 0 to 1. */
    float energy;
    private float energySpeed;
    /** What is left of a tap. */
    float splash;
    private float splashGoal;

    /** A tap, or the screen that turns on. */
    void stir(float strength) {
        splashGoal = Math.min(1.2f, splashGoal + strength);
    }

    /** Already moving at the first frame. */
    void wakeUp(float newLevel, float strength) {
        level = newLevel;
        splash = splashGoal = Math.max(splash, strength);
    }

    /** Never empty nor full: the surface must stay visible. */
    static float levelFor(float progress) {
        return 0.08f + progress * 0.80f;
    }

    /**
     * @param seconds since the previous frame
     * @param goal    level to reach
     * @param beat    loudness heard, 0 to 1
     */
    void advance(float seconds, float goal, boolean isPlaying, float beat) {
        // A late frame must not make it jump
        float dt = Math.min(seconds, 0.05f);
        level += (goal - level) * ease(dt, 3);
        flow += ((isPlaying ? 1 : 0) - flow) * ease(dt, isPlaying ? 4 : 1.2f);
        follow(beat, dt);
        splashGoal *= (float) Math.exp(-dt * 1.6);
        splash += (splashGoal - splash) * ease(dt, 9);
        phase += dt * (flow * (1 + energy * 1.4f) + splash * 2.2f);
    }

    /**
     * A spring, without bounce: quick to rise, slow to fall, and never a sudden start. Following
     * the beat directly made the surface jump.
     */
    private void follow(float beat, float dt) {
        float stiffness = beat > energy ? 17 : 7.5f;
        // Two half steps: stays stable when a frame is late
        for (int i = 0; i < 2; i++) {
            float h = dt / 2;
            energySpeed += h * stiffness * (stiffness * (beat - energy) - 2 * energySpeed);
            energy += h * energySpeed;
        }
        if (energy < 0) energy = energySpeed = 0;
    }

    private static float ease(float dt, float speed) {
        return 1 - (float) Math.exp(-dt * speed);
    }

    /** Height of the waves, relative to the calm ones. */
    float swell() {
        return 0.5f + 0.5f * flow + energy * 1.5f + splash * 1.2f;
    }

    /** The surface rises a little with the beat. */
    float shownLevel() {
        return Math.min(0.97f, level + energy * 0.018f);
    }

    boolean isSettled(float goal, boolean isPlaying) {
        return !isPlaying && Math.abs(goal - level) < 0.0008f && flow < 0.01f
                && energy < 0.01f && splash < 0.01f && splashGoal < 0.01f;
    }
}
