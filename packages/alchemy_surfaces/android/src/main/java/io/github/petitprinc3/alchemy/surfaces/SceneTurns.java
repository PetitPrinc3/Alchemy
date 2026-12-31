package io.github.petitprinc3.alchemy.surfaces;

/**
 * Whose turn it is on the card of the player. A scene takes a moment to be painted, and the track can
 * change before, during and after: the one of a track must never end up on another.
 */
final class SceneTurns {
    private String wanted = "";
    private String painted = "";
    private String shown = "";

    void clear() {
        wanted = painted = shown = "";
    }

    /** @return whether it has to be painted */
    boolean want(String scene) {
        if (scene.equals(wanted)) return false;
        wanted = scene;
        return true;
    }

    /** @return whether it is still the one */
    boolean isPainted(String scene) {
        if (!scene.equals(wanted)) return false;
        painted = scene;
        return true;
    }

    /** @param hasScene whether there is one on the card, this one or another */
    boolean mustShow(boolean hasScene) {
        return !painted.isEmpty() && painted.equals(wanted) && !(hasScene && shown.equals(painted));
    }

    void setShown() {
        shown = painted;
    }
}
