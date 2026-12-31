package io.github.petitprinc3.alchemy.surfaces;

import android.app.Service;
import android.media.session.MediaSession;
import android.os.PowerManager;

import java.lang.reflect.Field;
import java.lang.reflect.InvocationTargetException;
import java.lang.reflect.Method;

/**
 * The service of the plugin that plays the music. It has no way in for what this package needs: it
 * is reached through its fields, that {@code consumer-rules.pro} keeps under their names.
 */
final class PlayerService {
    static final String NAME = "com.ryanheise.audioservice.AudioService";

    private PlayerService() {}

    /** @return null while there is none */
    static Service get() throws ReflectiveOperationException {
        return (Service) read("instance", null);
    }

    /** @return null while there is none */
    static MediaSession sessionOf(Service service) throws ReflectiveOperationException {
        Object compat = read("mediaSession", service);
        return compat == null ? null
                : (MediaSession) compat.getClass().getMethod("getMediaSession").invoke(compat);
    }

    static boolean isPlaying(Service service) throws ReflectiveOperationException {
        return (Boolean) read("playing", service);
    }

    static void letSleep(Service service) throws ReflectiveOperationException {
        PowerManager.WakeLock lock = (PowerManager.WakeLock) read("wakeLock", service);
        if (lock != null && lock.isHeld()) lock.release();
    }

    /** Throws what Android answers, if it refuses. */
    static void enterForeground(Service service) throws ReflectiveOperationException {
        call("enterPlayingState", service);
    }

    static void updateNotification(Service service) throws ReflectiveOperationException {
        call("updateNotification", service);
    }

    private static void call(String name, Service service) throws ReflectiveOperationException {
        Method method = Class.forName(NAME).getDeclaredMethod(name);
        method.setAccessible(true);
        try {
            method.invoke(service);
        } catch (InvocationTargetException e) {
            if (e.getCause() instanceof RuntimeException) throw (RuntimeException) e.getCause();
            throw e;
        }
    }

    private static Object read(String name, Object from) throws ReflectiveOperationException {
        Field field = Class.forName(NAME).getDeclaredField(name);
        field.setAccessible(true);
        return field.get(from);
    }
}
