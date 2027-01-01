package io.github.petitprinc3.alchemy.surfaces;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ContentResolver;
import android.content.Context;
import android.content.Intent;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import android.util.Log;

import java.io.BufferedInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

/**
 * A folder that the user chose, to keep copies of their library. Android opens this one to the app,
 * and no other. What is in there stays when the app is uninstalled.
 */
final class CopyFolder implements MethodChannel.MethodCallHandler,
        PluginRegistry.ActivityResultListener {
    private static final String TAG = "CopyFolder";
    private static final int REQUEST = 7103;
    private static final int READ_AND_WRITE =
            Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION;

    private final Context context;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    /** One at a time: a copy is not deleted while another one is written */
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private Activity activity;
    private MethodChannel.Result choosing;

    CopyFolder(Context context, BinaryMessenger messenger) {
        this.context = context;
        channel = new MethodChannel(messenger, "alchemy/copies");
        channel.setMethodCallHandler(this);
    }

    void setActivity(Activity activity) {
        this.activity = activity;
    }

    void dispose() {
        channel.setMethodCallHandler(null);
        worker.shutdown();
    }

    private interface Task {
        Object run() throws IOException;
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "choose":
                choose(result);
                break;
            case "phone":
                result.success(Build.MODEL);
                break;
            case "write":
                run(result, () -> {
                    write(uri(call, "folder"), new File((String) call.argument("path")),
                            call.argument("name"));
                    return null;
                });
                break;
            case "list":
                run(result, () -> list(uri(call, "folder")));
                break;
            case "read":
                run(result, () -> {
                    try (InputStream from = open(uri(call, "file"));
                         OutputStream to = new FileOutputStream((String) call.argument("path"))) {
                        copy(from, to);
                    }
                    return null;
                });
                break;
            case "delete":
                run(result, () -> DocumentsContract.deleteDocument(
                        context.getContentResolver(), uri(call, "file")));
                break;
            default:
                result.notImplemented();
        }
    }

    private static Uri uri(MethodCall call, String name) {
        return Uri.parse(call.argument(name));
    }

    /** Folders can be on a card, or belong to an app that asks its server: not on the UI thread. */
    private void run(MethodChannel.Result result, Task task) {
        worker.execute(() -> {
            try {
                Object answer = task.run();
                main.post(() -> result.success(answer));
            } catch (FileNotFoundException | SecurityException | IllegalArgumentException e) {
                // Deleted, moved, on a card that was removed, or no longer allowed
                fail(result, "GONE", e);
            } catch (IOException | RuntimeException e) {
                fail(result, "FAILED", e);
            }
        });
    }

    private void fail(MethodChannel.Result result, String code, Exception e) {
        Log.w(TAG, code, e);
        main.post(() -> result.error(code, String.valueOf(e), null));
    }

    // ---- Choosing ----

    private void choose(MethodChannel.Result result) {
        if (activity == null) {
            result.error("FAILED", "No screen", null);
            return;
        }
        answer(null);
        try {
            activity.startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(READ_AND_WRITE | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),
                    REQUEST);
            choosing = result;
        } catch (ActivityNotFoundException e) {
            result.error("FAILED", String.valueOf(e), null);
        }
    }

    private void answer(Map<String, Object> folder) {
        MethodChannel.Result asked = choosing;
        choosing = null;
        if (asked != null) asked.success(folder);
    }

    @Override
    public boolean onActivityResult(int request, int code, Intent data) {
        if (request != REQUEST) return false;
        Uri folder = code == Activity.RESULT_OK && data != null ? data.getData() : null;
        MethodChannel.Result asked = choosing;
        if (folder == null || asked == null) {
            answer(null);
            return true;
        }
        choosing = null;
        run(asked, () -> {
            ContentResolver files = context.getContentResolver();
            // Until the user takes it back, even after the phone starts again
            files.takePersistableUriPermission(folder, READ_AND_WRITE);
            for (UriPermission other : files.getPersistedUriPermissions()) {
                if (!other.getUri().equals(folder)) {
                    files.releasePersistableUriPermission(other.getUri(), READ_AND_WRITE);
                }
            }
            Map<String, Object> chosen = new HashMap<>();
            chosen.put("address", folder.toString());
            chosen.put("name", nameOf(folder));
            return chosen;
        });
        return true;
    }

    private static Uri root(Uri folder) {
        return DocumentsContract.buildDocumentUriUsingTree(
                folder, DocumentsContract.getTreeDocumentId(folder));
    }

    private String nameOf(Uri folder) {
        try (Cursor row = context.getContentResolver().query(root(folder),
                new String[]{Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
            if (row != null && row.moveToFirst() && !row.isNull(0)) return row.getString(0);
        }
        return folder.getLastPathSegment();
    }

    // ---- Files ----

    private InputStream open(Uri file) throws IOException {
        InputStream stream = context.getContentResolver().openInputStream(file);
        if (stream == null) throw new IOException("Not opened: " + file);
        return stream;
    }

    /** Always a new file, read again once it is written: a copy that cannot be read is worse than none. */
    private void write(Uri folder, File from, String name) throws IOException {
        ContentResolver files = context.getContentResolver();
        Uri made = DocumentsContract.createDocument(files, root(folder), "application/json", name);
        if (made == null) throw new IOException("Not created: " + name);
        boolean isGood = false;
        try {
            try (InputStream source = new FileInputStream(from);
                 OutputStream to = files.openOutputStream(made)) {
                if (to == null) throw new IOException("Not opened: " + name);
                copy(source, to);
            }
            isGood = isSame(from, made);
            if (!isGood) throw new IOException("Not the same once written: " + name);
        } finally {
            if (!isGood) remove(made);
        }
    }

    private void remove(Uri file) {
        try {
            DocumentsContract.deleteDocument(context.getContentResolver(), file);
        } catch (IOException | RuntimeException e) {
            Log.w(TAG, "Left there", e);
        }
    }

    private boolean isSame(File file, Uri copy) throws IOException {
        try (InputStream a = new BufferedInputStream(new FileInputStream(file), 1 << 16);
             InputStream b = new BufferedInputStream(open(copy), 1 << 16)) {
            int next;
            do {
                next = a.read();
                if (next != b.read()) return false;
            } while (next >= 0);
            return true;
        }
    }

    private static void copy(InputStream from, OutputStream to) throws IOException {
        byte[] bytes = new byte[1 << 16];
        int count;
        while ((count = from.read(bytes)) >= 0) to.write(bytes, 0, count);
        to.flush();
    }

    private List<Map<String, Object>> list(Uri folder) throws IOException {
        List<Map<String, Object>> found = new ArrayList<>();
        Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(
                folder, DocumentsContract.getTreeDocumentId(folder));
        try (Cursor rows = context.getContentResolver().query(children,
                new String[]{Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
                        Document.COLUMN_SIZE}, null, null, null)) {
            if (rows == null) throw new FileNotFoundException(String.valueOf(folder));
            while (rows.moveToNext()) {
                Map<String, Object> file = new HashMap<>();
                file.put("address", DocumentsContract.buildDocumentUriUsingTree(
                        folder, rows.getString(0)).toString());
                file.put("name", rows.getString(1));
                file.put("size", rows.isNull(2) ? 0L : rows.getLong(2));
                found.add(file);
            }
        }
        return found;
    }
}
