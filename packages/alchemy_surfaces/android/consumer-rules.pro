# PlayerService reaches these by name
-keepclassmembers class com.ryanheise.audioservice.AudioService {
    static com.ryanheise.audioservice.AudioService instance;
    private android.support.v4.media.session.MediaSessionCompat mediaSession;
    private boolean playing;
    private android.os.PowerManager$WakeLock wakeLock;
    private void updateNotification();
    private void enterPlayingState();
}
-keepclassmembers class android.support.v4.media.session.MediaSessionCompat {
    public java.lang.Object getMediaSession();
}
