package definitely.not.deezer;

import android.app.Application;

import java.io.File;

import definitely.not.deezer.surfaces.SurfacesHost;

/**
 * Holds what must outlive the screens: Android Auto, the widgets and the notification keep playing
 * once the activity is closed, and all read from the local server.
 */
public class AlchemyApplication extends Application implements SurfacesHost {
    private StreamServer streamServer;

    @Override
    public synchronized void startServer(String arl) {
        if (streamServer != null) return;
        File offline = getExternalFilesDir("offline");
        if (offline == null) return; // Storage not mounted yet
        streamServer = new StreamServer(arl, offline.getAbsolutePath());
        streamServer.start();
    }

    synchronized void stopServer() {
        if (streamServer == null) return;
        streamServer.stop();
        streamServer = null;
    }

    synchronized StreamServer.StreamInfo getStreamInfo(String id) {
        return streamServer == null ? null : streamServer.streams.get(id);
    }
}
