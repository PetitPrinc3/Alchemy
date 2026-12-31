package io.github.petitprinc3.alchemy.surfaces;

import android.app.ActivityManager;
import android.app.usage.UsageStatsManager;
import android.content.Context;
import android.os.Build;
import android.os.PowerManager;

/** What the phone lets the app do in the background, in a line for the log. */
final class BatteryRules {
    private BatteryRules() {}

    static String describe(Context context) {
        StringBuilder text = new StringBuilder("Android API ").append(Build.VERSION.SDK_INT);
        PowerManager power = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
        text.append(power.isIgnoringBatteryOptimizations(context.getPackageName())
                ? ", battery unrestricted" : ", battery optimized");
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            ActivityManager activities =
                    (ActivityManager) context.getSystemService(Context.ACTIVITY_SERVICE);
            if (activities.isBackgroundRestricted()) text.append(", background restricted");
            UsageStatsManager usage =
                    (UsageStatsManager) context.getSystemService(Context.USAGE_STATS_SERVICE);
            text.append(", standby bucket ").append(usage.getAppStandbyBucket());
        }
        return text.toString();
    }
}
