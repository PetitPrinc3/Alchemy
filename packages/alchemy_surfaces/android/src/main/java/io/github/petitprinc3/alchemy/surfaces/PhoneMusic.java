package io.github.petitprinc3.alchemy.surfaces;

import android.Manifest;
import android.content.ContentResolver;
import android.content.ContentUris;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.ContentObserver;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.provider.MediaStore;
import android.util.Size;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.StandardMethodCodec;

/**
 * The music files of the phone, as Android lists them. Read only: nothing is ever written, moved or
 * deleted there.
 */
final class PhoneMusic implements MethodChannel.MethodCallHandler {
    private static final Uri MUSIC = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI;
    private static final int COVER_SIZE = 640;
    /** Copying an album changes the library for each of its files. */
    private static final long CHANGE_DELAY = 2500;

    private final Context context;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService covers = Executors.newFixedThreadPool(3);
    private final Runnable tellChanged;
    private ContentObserver observer;

    PhoneMusic(Context context, BinaryMessenger messenger) {
        this.context = context;
        // Thousands of files: read, and turned into a message, away from the main thread
        channel = new MethodChannel(messenger, "alchemy/phone_music", StandardMethodCodec.INSTANCE,
                messenger.makeBackgroundTaskQueue());
        channel.setMethodCallHandler(this);
        tellChanged = () -> channel.invokeMethod("changed", null);
    }

    void dispose() {
        channel.setMethodCallHandler(null);
        main.removeCallbacks(tellChanged);
        covers.shutdown();
        if (observer != null) context.getContentResolver().unregisterContentObserver(observer);
        observer = null;
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "access":
                Map<String, Object> access = new HashMap<>();
                access.put("granted", isAllowed(context));
                access.put("sdk", Build.VERSION.SDK_INT);
                result.success(access);
                break;
            case "scan":
                try {
                    if (!isAllowed(context)) throw new SecurityException("Not allowed");
                    watch();
                    result.success(scan());
                } catch (RuntimeException e) {
                    result.error("scan", e.toString(), null);
                }
                break;
            case "cover":
                long id = ((Number) call.argument("id")).longValue();
                long version = ((Number) call.argument("version")).longValue();
                covers.execute(() -> {
                    File cover = cover(context, id, version);
                    main.post(() -> result.success(cover == null ? null : cover.getPath()));
                });
                break;
            default:
                result.notImplemented();
        }
    }

    static boolean isAllowed(Context context) {
        String permission = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
                ? Manifest.permission.READ_MEDIA_AUDIO
                : Manifest.permission.READ_EXTERNAL_STORAGE;
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED
                // Asked for by the exports of the app
                || (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
                        && Environment.isExternalStorageManager());
    }

    /** Tells the app when files are added or removed. */
    private synchronized void watch() {
        if (observer != null) return;
        observer = new ContentObserver(main) {
            @Override
            public void onChange(boolean selfChange) {
                main.removeCallbacks(tellChanged);
                main.postDelayed(tellChanged, CHANGE_DELAY);
            }
        };
        context.getContentResolver().registerContentObserver(MUSIC, true, observer);
    }

    /** One row a file. The order of the columns is known by {@code phone_music.dart}. */
    private List<List<Object>> scan() {
        List<String> columns = new ArrayList<>(Arrays.asList(
                MediaStore.Audio.Media._ID,
                MediaStore.Audio.Media.TITLE,
                MediaStore.Audio.Media.ARTIST,
                MediaStore.Audio.Media.ALBUM,
                MediaStore.Audio.Media.TRACK,
                MediaStore.Audio.Media.YEAR,
                MediaStore.Audio.Media.DURATION,
                MediaStore.Audio.Media.SIZE,
                MediaStore.Audio.Media.MIME_TYPE,
                MediaStore.Audio.Media.DATE_ADDED,
                MediaStore.Audio.Media.DATE_MODIFIED,
                MediaStore.Audio.Media.DATA));
        // Refused by older versions, which do not know about it
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            columns.add(MediaStore.Audio.Media.ALBUM_ARTIST);
        }
        List<List<Object>> rows = new ArrayList<>();
        try (Cursor cursor = context.getContentResolver().query(MUSIC,
                columns.toArray(new String[0]),
                MediaStore.Audio.Media.IS_MUSIC + " != 0", null, null)) {
            while (cursor != null && cursor.moveToNext()) {
                List<Object> row = new ArrayList<>(columns.size());
                for (int i = 0; i < columns.size(); i++) {
                    switch (cursor.getType(i)) {
                        case Cursor.FIELD_TYPE_NULL:
                            row.add(null);
                            break;
                        case Cursor.FIELD_TYPE_INTEGER:
                            row.add(cursor.getLong(i));
                            break;
                        default:
                            row.add(cursor.getString(i));
                    }
                }
                rows.add(row);
            }
        }
        return rows;
    }

    // ---- Covers ----

    /**
     * The picture inside a file, or the one of its folder, as a small JPEG. Null if there is none.
     * The version, its date, makes a changed file be read again.
     */
    static File cover(Context context, long id, long version) {
        File folder = new File(context.getCacheDir(), "phone_covers");
        File file = new File(folder, id + "-" + version + ".jpg");
        if (file.length() > 0) return file;
        File none = new File(folder, id + "-" + version + ".none");
        if (none.exists() || !isAllowed(context)) return null;
        if (!folder.isDirectory() && !folder.mkdirs() && !folder.isDirectory()) return null;
        try {
            Bitmap picture = readCover(context, ContentUris.withAppendedId(MUSIC, id));
            if (picture == null) {
                none.createNewFile();
                return null;
            }
            // Renamed once complete: it may be asked for by two screens at once
            File part = File.createTempFile("cover", ".part", folder);
            try (FileOutputStream out = new FileOutputStream(part)) {
                picture.compress(Bitmap.CompressFormat.JPEG, 88, out);
            }
            picture.recycle();
            if (part.renameTo(file)) return file;
            part.delete();
        } catch (IOException | RuntimeException e) {
            // Removed meanwhile, or a card taken out
        }
        return null;
    }

    private static Bitmap readCover(Context context, Uri uri) throws IOException {
        ContentResolver resolver = context.getContentResolver();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            try {
                return resolver.loadThumbnail(uri, new Size(COVER_SIZE, COVER_SIZE), null);
            } catch (IOException e) {
                return null; // How it says that there is none
            }
        }
        byte[] picture = null;
        MediaMetadataRetriever retriever = new MediaMetadataRetriever();
        try {
            retriever.setDataSource(context, uri);
            picture = retriever.getEmbeddedPicture();
        } catch (RuntimeException e) {
            // Not a file it can read
        } finally {
            retriever.release();
        }
        return picture == null ? null : decode(picture);
    }

    /** Pictures in files can be huge: not read larger than needed. */
    private static Bitmap decode(byte[] picture) {
        BitmapFactory.Options options = new BitmapFactory.Options();
        options.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(picture, 0, picture.length, options);
        options.inSampleSize = 1;
        int side = Math.min(options.outWidth, options.outHeight);
        while (side / (options.inSampleSize * 2) >= COVER_SIZE) options.inSampleSize *= 2;
        options.inJustDecodeBounds = false;
        return BitmapFactory.decodeByteArray(picture, 0, picture.length, options);
    }
}
