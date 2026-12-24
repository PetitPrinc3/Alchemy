package io.github.petitprinc3.alchemy;

import android.app.Application;

import io.github.petitprinc3.alchemy.surfaces.SurfacesHost;

import java.io.File;

/**
 * Holds what must outlive the screens: Android Auto, the widgets and the notification keep playing
 * once the activity is closed, and all read from the local server.
 */
public class AlchemyApplication extends Application implements SurfacesHost {
    private StreamServer streamServer;

    @Override
    public synchronized void startServer() {
        if (streamServer != null) return;
        File offline = getExternalFilesDir("offline");
        if (offline == null) return; // Storage not mounted yet
        streamServer = new StreamServer(offline);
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
