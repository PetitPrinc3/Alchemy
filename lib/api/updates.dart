import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../utils/project.dart';

/// Below 0 if [a] came before [b]. Only looks at the numbers: "v3.1" is
/// "3.1.0-debug".
int compareVersions(String a, String b) {
  final List<int> x = _numbers(a);
  final List<int> y = _numbers(b);
  for (int i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i].compareTo(y[i]);
  }
  return 0;
}

final RegExp _version = RegExp(r'(\d+)(?:\.(\d+))?(?:\.(\d+))?');

List<int> _numbers(String text) {
  final RegExpMatch? match = _version.firstMatch(text);
  return [for (int i = 1; i <= 3; i++) int.tryParse(match?[i] ?? '') ?? 0];
}

/// A version of the app, as GitHub lists it.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.page,
    this.notes = '',
    this.apk,
  });

  /// [abis] are the processors that the device can run, the best first.
  factory AppRelease.fromGitHub(Map<String, dynamic> json, List<String> abis) {
    final List<AppFile> files = [
      for (final Object? asset in json['assets'] as List? ?? const [])
        if (asset case {
          'name': final String name,
          'browser_download_url': final String url,
        } when name.toLowerCase().endsWith('.apk'))
          AppFile(
            name: name,
            url: url,
            size: (asset['size'] as num?)?.toInt(),
            sha256: _digest(asset['digest']),
          ),
    ];
    return AppRelease(
      version: '${json['tag_name']}'.replaceFirst(RegExp('^[vV]'), ''),
      page: json['html_url'] as String? ?? '$projectPage/releases',
      notes: json['body'] as String? ?? '',
      apk: _pick(files, abis),
    );
  }

  final String version;
  final String page;

  /// In Markdown
  final String notes;

  /// For this device. Null when the version only comes as source code.
  final AppFile? apk;

  bool isAfter(String installed) => compareVersions(version, installed) > 0;

  static const List<String> _abis = [
    'arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86', //
  ];

  static AppFile? _pick(List<AppFile> files, List<String> abis) {
    String? abiOf(AppFile file) =>
        _abis.where(file.name.toLowerCase().contains).firstOrNull;
    for (final String abi in abis) {
      for (final AppFile file in files) {
        if (abiOf(file) == abi) return file;
      }
    }
    // One for all of them
    return files.where((file) => abiOf(file) == null).firstOrNull;
  }

  static String? _digest(Object? text) =>
      text is String && text.startsWith('sha256:') ? text.substring(7) : null;
}

class AppFile {
  const AppFile({
    required this.name,
    required this.url,
    this.size,
    this.sha256,
  });

  final String name;
  final String url;
  final int? size;
  final String? sha256;
}

/// Looks for new versions of the app, where its code is.
class AppUpdates {
  const AppUpdates(this._client);

  final http.Client _client;

  static final Uri _latest = Uri.https(
    'api.github.com',
    '/repos${Uri.parse(projectPage).path}/releases/latest',
  );

  Future<AppRelease> latest(List<String> abis) async {
    final http.Response response = await _client.get(
      _latest,
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': userAgent,
      },
    );
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}', _latest);
    }
    return AppRelease.fromGitHub(
      jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>,
      abis,
    );
  }

  /// Puts [apk] in [file]. Nothing is left there unless all of it came.
  Future<void> download(
    AppFile apk,
    File file, {
    void Function(double progress)? onProgress,
  }) async {
    final Uri address = Uri.parse(apk.url);
    if (!address.isScheme('https')) throw http.ClientException('Not safe');
    final http.StreamedResponse response = await _client.send(
      http.Request('GET', address)..headers['User-Agent'] = userAgent,
    );
    if (response.statusCode != 200) {
      throw http.ClientException('HTTP ${response.statusCode}', address);
    }
    final int? size = apk.size ?? response.contentLength;
    await file.parent.create(recursive: true);
    final File partial = File('${file.path}.part');
    final IOSink sink = partial.openWrite();
    try {
      int received = 0;
      await sink.addStream(
        response.stream.map((chunk) {
          received += chunk.length;
          if (size != null && size > 0) onProgress?.call(received / size);
          return chunk;
        }),
      );
      await sink.close();
      if (size != null && received != size) {
        throw const HttpException('The file is not complete');
      }
      if (apk.sha256 != null) {
        final Digest digest = await sha256.bind(partial.openRead()).first;
        if ('$digest' != apk.sha256) {
          throw const HttpException(
            'The file is not the one that was published',
          );
        }
      }
      await partial.rename(file.path);
    } catch (_) {
      await sink.close().catchError((_) {});
      if (await partial.exists()) await partial.delete();
      rethrow;
    }
  }
}
