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

    /**
     * Why YouTube does not give the audio of a video, in a word, or null if it does. Waits for the
     * network: not for the main thread.
     */
    String refusal(String video);

    /**
     * Finds the audio of a track, and reads its beginning: it is likely to be played soon.
     *
     * @param isAddressOnly not to read it, which takes ten times less data
     */
    void prepare(String id, boolean isAddressOnly);

    /** Which quality the server reads tracks in, once it is started. */
    void setQualities(boolean isLowOnWifi, boolean isLowOnMobile);

    /** Asks again where to read a track that is refused, the next time it is played. */
    void forgetOther(String id);
}
