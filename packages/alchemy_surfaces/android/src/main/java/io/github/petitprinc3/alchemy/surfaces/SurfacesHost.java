package io.github.petitprinc3.alchemy.surfaces;

import java.io.IOException;

/** Implemented by the application: what the player needs from it. */
public interface SurfacesHost {
    /**
     * Starts the local server that the player reads from.
     *
     * @return its address. The same one until the app is closed.
     */
    String startServer() throws IOException;

    /**
     * How loud a track is, in LUFS, or null if nobody knows. Can wait for the network: not for the
     * main thread.
     *
     * @param id    name of its download, if there is one
     * @param video where its audio comes from
     */
    Double loudness(String id, String video);
}
