# MediaCard reads these by name
-keepclassmembers class com.ryanheise.audioservice.AudioService {
    static com.ryanheise.audioservice.AudioService instance;
    private android.support.v4.media.session.MediaSessionCompat mediaSession;
    private void updateNotification();
}
-keepclassmembers class android.support.v4.media.session.MediaSessionCompat {
    public java.lang.Object getMediaSession();
}
