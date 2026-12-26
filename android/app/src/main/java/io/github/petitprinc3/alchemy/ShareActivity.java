package io.github.petitprinc3.alchemy;

import android.app.Activity;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.database.Cursor;
import android.net.Uri;
import android.os.Bundle;
import android.provider.OpenableColumns;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.UUID;

import io.github.petitprinc3.alchemy.surfaces.SurfacesPlugin;

/**
 * Receives what other apps share with Alchemy: the link of a playlist, or the file of a library.
 * Then opens the app on it. Shows nothing by itself.
 */
public final class ShareActivity extends Activity {
    private static final String TAG = "ShareActivity";
    /** Read by {@code shared.dart}, which deletes the files once they are read. */
    private static final String TEXT = "shared:text:";
    private static final String FILE = "shared:file:";
    private static final String FOLDER = "shared";
    private static final int CHUNK = 64 * 1024;
    /** Years of listening weigh a few tens of megabytes. */
    private static final long LONGEST = 512L * 1024 * 1024;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        Intent intent = getIntent();
        // Created again because the screen turned: the first one is still at it
        if (state != null || intent == null || !Intent.ACTION_SEND.equals(intent.getAction())) {
            finish();
            return;
        }
        Context context = getApplicationContext();
        // The right to read the file goes away with this activity
        new Thread(() -> {
            String screen = null;
            try {
                screen = read(context, intent);
            } catch (IOException | RuntimeException e) {
                Log.w(TAG, "Not read", e);
            }
            String asked = screen == null ? TEXT : screen;
            runOnUiThread(() -> {
                startActivity(SurfacesPlugin.intent(context, asked));
                finish();
            });
        }, "share").start();
    }

    private static String read(Context context, Intent intent) throws IOException {
        Uri file = intent.getParcelableExtra(Intent.EXTRA_STREAM);
        if (file == null) {
            CharSequence text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT);
            return text == null ? null : TEXT + text;
        }
        // Another app must not make this one read its own files
        if (!ContentResolver.SCHEME_CONTENT.equals(file.getScheme())
                || file.getAuthority() == null
                || file.getAuthority().startsWith(context.getPackageName())) {
            return null;
        }
        File folder = new File(new File(context.getCacheDir(), FOLDER),
                UUID.randomUUID().toString());
        if (!folder.mkdirs()) throw new IOException("No room in " + folder);
        File copy = new File(folder, nameOf(context, file));
        try (InputStream input = context.getContentResolver().openInputStream(file);
             OutputStream output = new FileOutputStream(copy)) {
            if (input == null) return null;
            byte[] chunk = new byte[CHUNK];
            long total = 0;
            int count;
            while ((count = input.read(chunk)) != -1) {
                total += count;
                if (total > LONGEST) throw new IOException("Too long");
                output.write(chunk, 0, count);
            }
        }
        return FILE + copy.getPath();
    }

    /** What the file is called tells what is in it. */
    private static String nameOf(Context context, Uri file) {
        String name = null;
        try (Cursor cursor = context.getContentResolver().query(file,
                new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) name = cursor.getString(0);
        }
        if (name == null) name = file.getLastPathSegment();
        // Never a way out of the folder
        name = name == null ? "" : name.replaceAll("[/\\\\\\p{Cntrl}]", "_");
        return name.isEmpty() || name.startsWith(".") ? "file" + name : name;
    }
}
