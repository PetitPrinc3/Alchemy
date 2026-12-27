package io.github.petitprinc3.alchemy;

import android.content.Context;
import android.util.Log;

import io.github.petitprinc3.alchemy.music.AccountException;
import io.github.petitprinc3.alchemy.music.AccountProgress;
import io.github.petitprinc3.alchemy.music.AccountQuality;
import io.github.petitprinc3.alchemy.music.AccountSound;
import io.github.petitprinc3.alchemy.music.GoogleAccount;

import java.io.File;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/**
 * The tracks that YouTube only gives to adults, read with the Google account of the user, if they want
 * it. Only called once YouTube refused a track because of its age limit: nothing else goes through the
 * account.
 *
 * <p>Such a track is read as a whole before it plays: the site does not hand over a part of its choice.
 */
final class AgeLimited {
    private static final String TAG = "AgeLimited";
    /** The one that plays, the next ones, and those before */
    private static final int KEPT = 6;
    /** The player gives up after 8 seconds, then asks again: the file goes on in the meantime */
    private static final long PATIENCE = 60;

    static final class Sound {
        final File file;
        final String mimeType;
        final int kbps;

        Sound(File file, String mimeType, int kbps) {
            this.file = file;
            this.mimeType = mimeType;
            this.kbps = kbps;
        }
    }

    private final Context context;
    private final File folder;
    private final ExecutorService workers = Executors.newFixedThreadPool(2);
    /** By quality, then by video. The least used first. */
    private final Map<String, Future<Sound>> sounds = new LinkedHashMap<>(16, 0.75f, true);

    /** @param folder of its own: what it holds is erased */
    AgeLimited(Context context, File folder) {
        this.context = context;
        this.folder = folder;
        File[] former = folder.listFiles();
        if (former != null) {
            for (File file : former) file.delete();
        }
    }

    static boolean isOn(Context context) {
        return GoogleAccount.isUsed(context);
    }

    private static String key(String video, MusicSource.Quality quality) {
        return quality + "-" + video;
    }

    /** What was already read of a video, or null. Does not wait. */
    Sound ready(String video, MusicSource.Quality quality) {
        Future<Sound> known;
        synchronized (sounds) {
            known = sounds.get(key(video, quality));
        }
        if (known == null || !known.isDone() || !isOn(context)) return null;
        try {
            Sound sound = known.get();
            return sound.file.isFile() ? sound : null;
        } catch (ExecutionException | InterruptedException e) {
            return null;
        }
    }

    /** Reads a video with the account, unless it is already there, and waits for it. */
    Sound find(String video, MusicSource.Quality quality)
            throws MusicSource.Unavailable, IOException {
        Sound ready = ready(video, quality);
        if (ready != null) return ready;
        Future<Sound> sound;
        synchronized (sounds) {
            String key = key(video, quality);
            sound = sounds.get(key);
            if (sound == null || sound.isDone()) {
                sound = workers.submit(() -> read(context, video, quality, new File(folder, key),
                        (received, total) -> { }));
                sounds.put(key, sound);
                erase();
            }
            sounds.notifyAll();
        }
        return wait(sound);
    }

    /** Waits for a video that the player is asking for: for what is only known with it. */
    void await(String video, long patience) {
        long end = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(patience);
        try {
            Future<Sound> sound = null;
            synchronized (sounds) {
                while (sound == null) {
                    for (MusicSource.Quality quality : MusicSource.Quality.values()) {
                        if (sound == null) sound = sounds.get(key(video, quality));
                    }
                    long left = TimeUnit.NANOSECONDS.toMillis(end - System.nanoTime());
                    if (sound == null && left <= 0) return;
                    if (sound == null) sounds.wait(left);
                }
            }
            wait(sound);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        } catch (MusicSource.Unavailable | IOException ignored) {
            // The player says so
        }
    }

    private static Sound wait(Future<Sound> sound) throws MusicSource.Unavailable, IOException {
        try {
            return sound.get(PATIENCE, TimeUnit.SECONDS);
        } catch (ExecutionException e) {
            Throwable cause = e.getCause();
            if (cause instanceof MusicSource.Unavailable) throw (MusicSource.Unavailable) cause;
            throw cause instanceof IOException ? (IOException) cause : new IOException(cause);
        } catch (TimeoutException e) {
            throw new IOException("Still reading", e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("Asked to stop");
        }
    }

    /** A file that is being played stays there until it is closed. */
    private void erase() {
        java.util.Iterator<Map.Entry<String, Future<Sound>>> oldest = sounds.entrySet().iterator();
        for (int extra = sounds.size() - KEPT; extra > 0 && oldest.hasNext(); ) {
            Map.Entry<String, Future<Sound>> entry = oldest.next();
            if (!entry.getValue().isDone()) continue;
            oldest.remove();
            new File(folder, entry.getKey()).delete();
            extra--;
        }
    }

    /**
     * Reads a video with the account into a file that any player reads. Waits for the network.
     *
     * @throws MusicSource.Unavailable "signedOut", "unverified", "blocked", "account" or "unread"
     */
    static Sound read(Context context, String video, MusicSource.Quality quality, File to,
                      AccountProgress progress) throws MusicSource.Unavailable, IOException {
        File folder = to.getParentFile();
        if (folder != null && !folder.isDirectory() && !folder.mkdirs() && !folder.isDirectory()) {
            throw new IOException("Cannot create " + folder);
        }
        File part = new File(to.getPath() + ".account");
        try {
            AccountSound sound = GoogleAccount.read(context, video, qualityOf(quality), part,
                    progress);
            Loudness.read(Loudness.PLAYER, sound.answer);
            Log.i(TAG, video + " read with the account: " + sound.mimeType);
            if (sound.isPlain) {
                if (!part.renameTo(to)) throw new IOException("Cannot write " + to);
                return new Sound(to, sound.mimeType, sound.kbps);
            }
            AudioTags.toPlainMp4(part, to);
            return new Sound(to, AudioFiles.AAC, sound.kbps);
        } catch (AccountException e) {
            throw new MusicSource.Unavailable(reasonOf(e), e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("Asked to stop");
        } finally {
            part.delete();
        }
    }

    private static AccountQuality qualityOf(MusicSource.Quality quality) {
        switch (quality) {
            case LOW:
                return AccountQuality.LOW;
            case AAC:
                return AccountQuality.AAC;
            default:
                return AccountQuality.HIGH;
        }
    }

    private static String reasonOf(AccountException error) {
        switch (error.reason) {
            case AccountException.SIGNED_OUT:
            case AccountException.UNVERIFIED:
            case AccountException.BLOCKED:
                return error.reason;
            case AccountException.CHANGED:
                return "unread";
            default:
                return "account";
        }
    }
}
