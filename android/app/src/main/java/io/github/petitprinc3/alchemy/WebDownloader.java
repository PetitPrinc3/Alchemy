package io.github.petitprinc3.alchemy;

import org.schabi.newpipe.extractor.downloader.Downloader;
import org.schabi.newpipe.extractor.downloader.Request;
import org.schabi.newpipe.extractor.downloader.Response;
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.List;
import java.util.Map;

/** Lets the extractor of NewPipe reach the web, with what Android already has. */
final class WebDownloader extends Downloader {
    static final String USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0";
    private static final int TIMEOUT = 20_000;

    @Override
    public Response execute(Request request) throws IOException, ReCaptchaException {
        try {
            return AudioErrand.ask(request, WebDownloader::fetch);
        } catch (TooManyRequests e) {
            AudioErrand.forgetVisitors();
            throw new ReCaptchaException("Too many requests", request.url());
        }
    }

    private static final class TooManyRequests extends IOException {
    }

    private static Response fetch(Request request) throws IOException {
        HttpURLConnection connection =
                (HttpURLConnection) new URL(request.url()).openConnection();
        try {
            connection.setConnectTimeout(TIMEOUT);
            connection.setReadTimeout(TIMEOUT);
            connection.setRequestMethod(request.httpMethod());
            connection.setRequestProperty("User-Agent", USER_AGENT);
            for (Map.Entry<String, List<String>> header : request.headers().entrySet()) {
                boolean isFirst = true;
                for (String value : header.getValue()) {
                    if (isFirst) connection.setRequestProperty(header.getKey(), value);
                    else connection.addRequestProperty(header.getKey(), value);
                    isFirst = false;
                }
            }
            byte[] data = request.dataToSend();
            if (data != null) {
                connection.setDoOutput(true);
                connection.setFixedLengthStreamingMode(data.length);
                try (OutputStream body = connection.getOutputStream()) {
                    body.write(data);
                }
            }
            int code = connection.getResponseCode();
            if (code == 429) throw new TooManyRequests();
            String answer = read(connection, code);
            Loudness.read(request.url(), answer);
            return new Response(code, connection.getResponseMessage(),
                    connection.getHeaderFields(), answer, connection.getURL().toString());
        } finally {
            connection.disconnect();
        }
    }

    private static String read(HttpURLConnection connection, int code) throws IOException {
        InputStream source = code >= 400 ? connection.getErrorStream() : connection.getInputStream();
        if (source == null) return "";
        try (InputStream input = source) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[16384];
            int count;
            while ((count = input.read(buffer)) != -1) out.write(buffer, 0, count);
            return out.toString("UTF-8");
        }
    }
}
