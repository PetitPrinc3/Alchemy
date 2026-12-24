package io.github.petitprinc3.alchemy.surfaces;

import android.appwidget.AppWidgetManager;
import android.os.Build;
import android.os.Bundle;
import android.util.SizeF;
import android.widget.RemoteViews;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** Builds a widget for each of the sizes that the launcher may give it. */
final class WidgetSizes {
    interface Builder {
        RemoteViews build(float width, float height);
    }

    static RemoteViews build(AppWidgetManager manager, int id, SizeF usual, Builder builder) {
        Bundle options = manager.getAppWidgetOptions(id);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            List<SizeF> sizes =
                    options.getParcelableArrayList(AppWidgetManager.OPTION_APPWIDGET_SIZES);
            if (sizes != null && !sizes.isEmpty()) {
                Map<SizeF, RemoteViews> views = new HashMap<>();
                // Portrait and landscape. More would be too heavy to send.
                for (SizeF size : sizes.subList(0, Math.min(2, sizes.size()))) {
                    views.put(size, builder.build(size.getWidth(), size.getHeight()));
                }
                return new RemoteViews(views);
            }
        }
        // Portrait: the narrowest and the tallest
        int width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH);
        int height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
        return builder.build(width > 0 ? width : usual.getWidth(),
                height > 0 ? height : usual.getHeight());
    }

    private WidgetSizes() {
    }
}
