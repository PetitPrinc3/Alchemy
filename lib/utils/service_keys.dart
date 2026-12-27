/// Keys of the services that ask for one. None is needed to listen to music.
///
/// They come from the build, with `--dart-define-from-file=lib/.env`, or from the
/// settings of the app. The names are those of the file.
enum ServiceKey {
  acrcloudHost(String.fromEnvironment('acrcloudHost')),
  acrcloudSongApiKey(String.fromEnvironment('acrcloudSongApiKey')),
  acrcloudSongApiSecret(String.fromEnvironment('acrcloudSongApiSecret')),
  acrcloudHumsApiKey(String.fromEnvironment('acrcloudHumsApiKey')),
  acrcloudHumsApiSecret(String.fromEnvironment('acrcloudHumsApiSecret')),
  lastFmApiKey(String.fromEnvironment('lastFmApiKey')),
  lastFmApiSecret(String.fromEnvironment('lastFmApiSecret'));

  const ServiceKey(this._built);

  final String _built;

  /// Those typed in the settings, by name. They win over the build.
  static Map<String, String> typed = {};

  String get value {
    final String own = _clean(typed[name] ?? '');
    return own.isNotEmpty ? own : _clean(_built);
  }

  /// Copied from a file or from an address bar, they come with quotes, or with
  /// "https://".
  String _clean(String key) {
    final String plain = key.trim().replaceAll(_quotes, '').trim();
    return this == acrcloudHost
        ? plain.replaceFirst(_scheme, '').split('/').first
        : plain;
  }

  static final RegExp _quotes = RegExp('^["\']|["\']\$');
  static final RegExp _scheme = RegExp('^https?://');

  bool get isBuiltIn => _built.isNotEmpty;

  static bool _has(List<ServiceKey> keys) =>
      keys.every((key) => key.value.isNotEmpty);

  static bool get canRecognizeSongs =>
      _has(const [acrcloudHost, acrcloudSongApiKey, acrcloudSongApiSecret]);
  static bool get canRecognizeHums =>
      _has(const [acrcloudHost, acrcloudHumsApiKey, acrcloudHumsApiSecret]);
  static bool get canScrobble => _has(const [lastFmApiKey, lastFmApiSecret]);
}
