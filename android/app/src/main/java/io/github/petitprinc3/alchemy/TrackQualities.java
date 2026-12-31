package io.github.petitprinc3.alchemy;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.BooleanSupplier;

/**
 * In which quality each track is read: the one of the network that is there when it is first asked
 * for. A queue made at home follows the user outside, where the data can be counted.
 *
 * <p>A track keeps its own from then on. The player comes back for each part of it, and the two
 * qualities are two different files.
 */
final class TrackQualities {
    /** Far more than the tracks a player can have open */
    private static final int KEPT = 300;

    private final BooleanSupplier isMetered;
    private final Map<String, MusicSource.Quality> known =
            new LinkedHashMap<String, MusicSource.Quality>(16, 0.75f, true) {
                @Override
                protected boolean removeEldestEntry(Map.Entry<String, MusicSource.Quality> eldest) {
                    return size() > KEPT;
                }
            };
    private boolean isLowOnWifi;
    private boolean isLowOnMobile;

    /** @param isMetered whether the network of the moment is paid by the megabyte */
    TrackQualities(BooleanSupplier isMetered) {
        this.isMetered = isMetered;
    }

    synchronized void set(boolean isLowOnWifi, boolean isLowOnMobile) {
        if (this.isLowOnWifi == isLowOnWifi && this.isLowOnMobile == isLowOnMobile) return;
        this.isLowOnWifi = isLowOnWifi;
        this.isLowOnMobile = isLowOnMobile;
        known.clear();
    }

    synchronized MusicSource.Quality of(String id) {
        MusicSource.Quality quality = known.get(id);
        if (quality == null) {
            boolean isLow = isLowOnWifi == isLowOnMobile
                    ? isLowOnWifi : isMetered.getAsBoolean() ? isLowOnMobile : isLowOnWifi;
            quality = isLow ? MusicSource.Quality.LOW : MusicSource.Quality.HIGH;
            known.put(id, quality);
        }
        return quality;
    }
}
