package io.github.petitprinc3.alchemy;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;

import java.io.File;
import java.util.ArrayList;
import java.util.List;

/**
 * The queue of downloads, and how loud the downloaded tracks are. Shared by the app and by the service
 * that downloads, which is another process.
 */
public class DownloadsDatabase extends SQLiteOpenHelper {
    private static final int VERSION = 3;
    private static final String LOUDNESS = "Loudness";

    public DownloadsDatabase(Context context) {
        super(context, context.getDatabasePath("downloads").toString(), null, VERSION);
    }

    @Override
    public void onCreate(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE " + Download.TABLE + " (id INTEGER PRIMARY KEY AUTOINCREMENT, "
                + "path TEXT, private INTEGER, state INTEGER, trackId TEXT, title TEXT, "
                + "image TEXT, url TEXT, meta TEXT, reason TEXT)");
        createLoudness(db);
    }

    private static void createLoudness(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE IF NOT EXISTS " + LOUDNESS + " (id TEXT PRIMARY KEY, lufs REAL)");
    }

    @Override
    public void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        if (oldVersion < newVersion) {
            if (oldVersion < 2) createLoudness(db);
            if (oldVersion < 3) {
                db.execSQL("ALTER TABLE " + Download.TABLE + " ADD COLUMN reason TEXT");
            }
            return;
        }
        // Only a queue: what is downloaded is known from the files
        db.execSQL("DROP TABLE IF EXISTS " + Download.TABLE);
        onCreate(db);
    }

    @Override
    public void onDowngrade(SQLiteDatabase db, int oldVersion, int newVersion) {
        onUpgrade(db, oldVersion, newVersion);
    }

    // ---- Loudness of the downloads, by the name of their file ----

    static void keepLoudness(SQLiteDatabase db, String id, double lufs) {
        ContentValues row = new ContentValues();
        row.put("id", id);
        row.put("lufs", lufs);
        db.insertWithOnConflict(LOUDNESS, null, row, SQLiteDatabase.CONFLICT_REPLACE);
    }

    /** @return in LUFS, or null */
    static Double loudness(SQLiteDatabase db, String id) {
        try (Cursor cursor = db.query(LOUDNESS, new String[]{"lufs"}, "id = ?", new String[]{id},
                null, null, null)) {
            return cursor.moveToFirst() ? cursor.getDouble(0) : null;
        }
    }

    /** Forgets the downloads that were removed. */
    static void forgetMissing(SQLiteDatabase db, File folder) {
        List<String> gone = new ArrayList<>();
        try (Cursor cursor = db.query(LOUDNESS, new String[]{"id"}, null, null, null, null, null)) {
            while (cursor.moveToNext()) {
                String id = cursor.getString(0);
                if (!new File(folder, id).exists()) gone.add(id);
            }
        }
        for (String id : gone) db.delete(LOUDNESS, "id = ?", new String[]{id});
    }
}
