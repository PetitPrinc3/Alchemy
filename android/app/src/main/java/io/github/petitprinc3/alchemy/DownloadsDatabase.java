package io.github.petitprinc3.alchemy;

import android.content.Context;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;

/** The queue of downloads, shared by the app and by the service that empties it. */
public class DownloadsDatabase extends SQLiteOpenHelper {
    private static final int VERSION = 1;

    public DownloadsDatabase(Context context) {
        super(context, context.getDatabasePath("downloads").toString(), null, VERSION);
    }

    @Override
    public void onCreate(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE " + Download.TABLE + " (id INTEGER PRIMARY KEY AUTOINCREMENT, "
                + "path TEXT, private INTEGER, state INTEGER, trackId TEXT, title TEXT, "
                + "image TEXT, url TEXT, meta TEXT)");
    }

    @Override
    public void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        // Only a queue: what is downloaded is known from the files
        db.execSQL("DROP TABLE IF EXISTS " + Download.TABLE);
        onCreate(db);
    }

    @Override
    public void onDowngrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        onUpgrade(db, oldVersion, newVersion);
    }
}
