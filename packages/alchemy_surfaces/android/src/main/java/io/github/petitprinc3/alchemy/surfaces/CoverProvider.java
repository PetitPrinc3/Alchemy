package io.github.petitprinc3.alchemy.surfaces;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.ParcelFileDescriptor;
import android.os.Process;
import android.util.Base64;

import java.io.File;
import java.io.FileNotFoundException;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.MalformedURLException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Covers for Android Auto, which only reads local addresses: {@code content://…covers/web/NAME/URL},
 * with the address in base 64. The downloaded one if there is one, then the cache, then the network.
 * Those of the files of the phone are at {@code content://…covers/phone/ID-VERSION}. Read only.
 */
public final class CoverProvider extends ContentProvider {
    private static final Pattern NAME = Pattern.compile("[\\w-]{8,40}");
    /** The only places where covers are: another app must not use this one to reach the rest. */
    private static final Pattern HOST = Pattern.compile(
            "(.+\\.)?(googleusercontent\\.com|ggpht\\.com|ytimg\\.com|mzstatic\\.com)");
    private static final Pattern FILE = Pattern.compile("([0-9]{1,18})-([0-9]{1,18})");
    private static final int MAX_FILES = 300;

    /** What shows the player outside of the app. Others have no business with your files. */
    private static final List<String> SCREENS = Arrays.asList(
            "com.google.android.projection.gearhead",
            "com.google.android.googlequicksearchbox",
            "com.google.android.carassistant",
            "com.google.android.apps.automotive.templates.host",
            "com.android.car.media",
            "com.android.systemui");

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public ParcelFileDescriptor openFile(Uri uri, String mode) throws FileNotFoundException {
        List<String> path = uri.getPathSegments();
        if ("r".equals(mode) && path.size() == 2 && "phone".equals(path.get(0))) {
            return openPhoneCover(path.get(1));
        }
        // Nothing else than these two forms may become a path or an address
        if (!"r".equals(mode) || path.size() != 3 || !"web".equals(path.get(0))
                || !NAME.matcher(path.get(1)).matches()) {
            throw new FileNotFoundException(uri.toString());
        }
        return ParcelFileDescriptor.open(
                find(path.get(1), addressOf(path.get(2))), ParcelFileDescriptor.MODE_READ_ONLY);
    }

    private static URL addressOf(String encoded) throws FileNotFoundException {
        try {
            URL address = new URL(new String(
                    Base64.decode(encoded, Base64.URL_SAFE), StandardCharsets.UTF_8));
            if ("https".equals(address.getProtocol())
                    && HOST.matcher(address.getHost()).matches()) return address;
        } catch (MalformedURLException | IllegalArgumentException e) {
            // Not one of ours
        }
        throw new FileNotFoundException(encoded);
    }

    private ParcelFileDescriptor openPhoneCover(String name) throws FileNotFoundException {
        Context context = getContext();
        Matcher file = FILE.matcher(name);
        boolean isAllowed = Binder.getCallingUid() == Process.myUid()
                || SCREENS.contains(getCallingPackage());
        if (context == null || !isAllowed || !file.matches()) {
            throw new FileNotFoundException(name);
        }
        File cover = PhoneMusic.cover(context, Long.parseLong(file.group(1)),
                Long.parseLong(file.group(2)));
        if (cover == null) throw new FileNotFoundException(name);
        return ParcelFileDescriptor.open(cover, ParcelFileDescriptor.MODE_READ_ONLY);
    }

    private File find(String name, URL address) throws FileNotFoundException {
        Context context = getContext();
        if (context == null) throw new FileNotFoundException();
        File downloads = context.getExternalFilesDir(null);
        if (downloads != null) {
            File image = new File(downloads, "offline/images/" + name + ".jpg");
            if (image.length() > 0) return image;
        }
        File folder = new File(context.getCacheDir(), "covers");
        File cached = new File(folder, name + ".jpg");
        if (cached.length() > 0) return cached;
        try {
            if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("No cache");
            download(address, cached);
            trim(folder);
            return cached;
        } catch (IOException e) {
            throw new FileNotFoundException(name + ": " + e.getMessage());
        }
    }

    private static void download(URL url, File to) throws IOException {
        HttpURLConnection connection = (HttpURLConnection) url.openConnection();
        connection.setConnectTimeout(5000);
        connection.setReadTimeout(8000);
        // Renamed once complete: a cut download must not become a broken cover
        File part = File.createTempFile("cover", ".part", to.getParentFile());
        try (InputStream in = connection.getInputStream();
                FileOutputStream out = new FileOutputStream(part)) {
            byte[] buffer = new byte[16384];
            for (int n = in.read(buffer); n > 0; n = in.read(buffer)) out.write(buffer, 0, n);
        } catch (IOException e) {
            part.delete();
            throw e;
        } finally {
            connection.disconnect();
        }
        if (!part.renameTo(to)) {
            part.delete();
            throw new IOException("Not saved");
        }
    }

    private static void trim(File folder) {
        File[] files = folder.listFiles();
        if (files == null || files.length <= MAX_FILES) return;
        Arrays.sort(files, (a, b) -> Long.compare(a.lastModified(), b.lastModified()));
        for (int i = 0; i < files.length - MAX_FILES * 3 / 4; i++) files[i].delete();
    }

    @Override
    public String getType(Uri uri) {
        return "image/jpeg";
    }

    @Override
    public Cursor query(Uri uri, String[] projection, String selection, String[] args,
            String order) {
        return null;
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        throw new UnsupportedOperationException();
    }

    @Override
    public int delete(Uri uri, String selection, String[] args) {
        throw new UnsupportedOperationException();
    }

    @Override
    public int update(Uri uri, ContentValues values, String selection, String[] args) {
        throw new UnsupportedOperationException();
    }
}
