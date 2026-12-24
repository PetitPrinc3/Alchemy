import 'dart:convert';
import 'dart:io';

import 'package:alchemy/api/updates.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  Map<String, dynamic> release(List<String> files, {String tag = 'v3.1.0'}) => {
    'tag_name': tag,
    'html_url': 'https://github.com/x/releases/tag/$tag',
    'body': '# New',
    'assets': [
      for (final String name in files)
        {
          'name': name,
          'browser_download_url': 'https://github.com/x/$name',
          'size': 4,
          'digest': 'sha256:abc',
        },
    ],
  };
  const List<String> phone = ['arm64-v8a', 'armeabi-v7a', 'armeabi'];

  test('compares versions as numbers', () {
    expect(compareVersions('3.0.10', '3.0.9') > 0, true);
    expect(compareVersions('v3.1', '3.1.0-debug'), 0);
    expect(compareVersions('2.9.9', '3.0.0') < 0, true);
    expect(compareVersions('nothing', '3.0.0') < 0, true);
  });

  test('takes the file of the device', () {
    final AppRelease split = AppRelease.fromGitHub(
      release([
        'app-armeabi-v7a-release.apk',
        'app-arm64-v8a-release.apk',
        'app-x86_64-release.apk',
        'source.zip',
      ]),
      phone,
    );
    expect(split.version, '3.1.0');
    expect(split.apk!.name, 'app-arm64-v8a-release.apk');
    expect(split.apk!.sha256, 'abc');
    expect(split.isAfter('3.0.0'), true);
    expect(split.isAfter('3.1.0'), false);

    String? pick(List<String> files) =>
        AppRelease.fromGitHub(release(files), phone).apk?.name;
    expect(pick(['alchemy.apk']), 'alchemy.apk');
    expect(pick(['app-x86_64-release.apk']), null);
    expect(pick([]), null);
  });

  group('downloads', () {
    late Directory directory;
    setUp(() => directory = Directory.systemTemp.createTempSync('update'));
    tearDown(() => directory.deleteSync(recursive: true));

    final List<int> bytes = utf8.encode('data');
    final AppUpdates updates = AppUpdates(
      MockClient((request) async => http.Response.bytes(bytes, 200)),
    );
    AppFile file({int size = 4, String? digest, String scheme = 'https'}) =>
        AppFile(name: 'a.apk', url: '$scheme://x/a.apk', size: size, sha256: digest);

    test('the whole file, or nothing', () async {
      final File target = File('${directory.path}/updates/a.apk');
      final List<double> progress = [];
      await updates.download(
        file(digest: '${sha256.convert(bytes)}'),
        target,
        onProgress: progress.add,
      );
      expect(target.readAsStringSync(), 'data');
      expect(progress.last, 1);

      for (final AppFile wrong in [
        file(size: 5),
        file(digest: '0' * 64),
        file(scheme: 'http'),
      ]) {
        final File other = File('${directory.path}/other/a.apk');
        bool hasFailed = false;
        try {
          await updates.download(wrong, other);
        } catch (_) {
          hasFailed = true;
        }
        expect(hasFailed, true);
        expect(other.existsSync(), false);
        expect(File('${other.path}.part').existsSync(), false);
      }
    });

    test('asks GitHub for the last one', () async {
      late http.Request asked;
      final AppRelease latest = await AppUpdates(
        MockClient((request) async {
          asked = request;
          return http.Response(jsonEncode(release(['a.apk'])), 200);
        }),
      ).latest(phone);
      expect(
        '${asked.url}',
        'https://api.github.com/repos/PetitPrinc3/Alchemy/releases/latest',
      );
      expect(latest.apk!.url, 'https://github.com/x/a.apk');
    });
  });
}
