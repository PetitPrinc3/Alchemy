package io.github.petitprinc3.alchemy;

import android.app.Application;
import android.database.SQLException;
import android.database.sqlite.SQLiteDatabase;

import io.github.petitprinc3.alchemy.surfaces.SurfacesHost;

import java.io.File;
import java.io.IOException;

/**
 * Holds what must outlive the screens: Android Auto, the widgets and the notification keep playing
 * once the activity is closed, and all read from the local server.
 */
public class AlchemyApplication extends Application implements SurfacesHost {
    /** For the player to ask for a track with an age limit, in milliseconds. */
    private static final long AGE_LIMITED = 5_000;

    private StreamServer streamServer;
    private String address;

    @Override
    public synchronized String startServer() throws IOException {
        if (streamServer != null) return address;
        File offline = getExternalFilesDir("offline");
        if (offline == null) throw new IOException("The storage is not there yet");
        StreamServer server = new StreamServer(this, offline);
        address = server.start();
        streamServer = server;
        return address;
    }

    private final Object downloadsLock = new Object();
    private SQLiteDatabase downloads;

    /** Called from the background only. */
    private SQLiteDatabase downloads(File folder) {
        synchronized (downloadsLock) {
            if (downloads == null) {
                SQLiteDatabase opened = new DownloadsDatabase(this).getWritableDatabase();
                DownloadsDatabase.forgetMissing(opened, folder);
                downloads = opened;
            }
            return downloads;
        }
    }

    @Override
    public Double loudness(String id, String video) {
        Double known = Loudness.of(video);
        if (known != null) return known;
        File folder = getExternalFilesDir("offline");
        if (folder != null && new File(folder, id).isFile()) {
            // Nobody has to know that a downloaded track is played
            try {
                return DownloadsDatabase.loudness(downloads(folder), id);
            } catch (SQLException e) {
                return null; // Busy: the service is writing there
            }
        }
        try {
            // The player is looking for it too: whoever comes second only waits
            MusicSource.find(video, MusicSource.Quality.HIGH);
        } catch (MusicSource.Unavailable e) {
            StreamServer server;
            synchronized (this) {
                server = streamServer;
            }
            if (!e.isAboutAge() || server == null || !AgeLimited.isOn(this)) return null;
            server.awaitAgeLimited(video, AGE_LIMITED);
        }
        return Loudness.of(video);
    }

    @Override
    public String refusal(String video) {
        try {
            MusicSource.find(video, MusicSource.Quality.HIGH);
            return null;
        } catch (MusicSource.Unavailable e) {
            return e.reason;
        }
    }

    @Override
    public synchronized void prepare(String id, boolean isAddressOnly) {
        if (streamServer != null) streamServer.prepare(id, isAddressOnly);
    }

    @Override
    public synchronized void setQualities(boolean isLowOnWifi, boolean isLowOnMobile) {
        if (streamServer != null) streamServer.setQualities(isLowOnWifi, isLowOnMobile);
    }

    @Override
    public synchronized void forgetOther(String id) {
        if (streamServer != null) streamServer.forgetOther(id);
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
