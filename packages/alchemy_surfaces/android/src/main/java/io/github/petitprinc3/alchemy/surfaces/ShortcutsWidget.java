package io.github.petitprinc3.alchemy.surfaces;

import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.Context;
import android.os.Bundle;
import android.util.SizeF;
import android.widget.RemoteViews;

/** Favorites, Flow, downloads and search, one tap away. The first two play at once. */
public final class ShortcutsWidget extends AppWidgetProvider {
    private static final SizeF USUAL = new SizeF(300, 90);

    @Override
    public void onUpdate(Context context, AppWidgetManager manager, int[] ids) {
        for (int id : ids) update(context, manager, id);
    }

    @Override
    public void onAppWidgetOptionsChanged(Context context, AppWidgetManager manager, int id,
            Bundle options) {
        update(context, manager, id);
    }

    private static void update(Context context, AppWidgetManager manager, int id) {
        manager.updateAppWidget(id, WidgetSizes.build(manager, id, USUAL,
                (width, height) -> build(context, width)));
    }

    private static RemoteViews build(Context context, float width) {
        RemoteViews views = new RemoteViews(context.getPackageName(),
                width >= 220 ? R.layout.widget_shortcuts : R.layout.widget_shortcuts_square);
        views.setOnClickPendingIntent(R.id.loved, CommandReceiver.intent(context, "loved"));
        views.setOnClickPendingIntent(R.id.flow, CommandReceiver.intent(context, "flow"));
        views.setOnClickPendingIntent(R.id.offline, SurfacesPlugin.open(context, "downloads"));
        views.setOnClickPendingIntent(R.id.search, SurfacesPlugin.open(context, "search"));
        return views;
    }
}
