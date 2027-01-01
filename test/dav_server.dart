import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A WebDAV server in memory.
class DavServer {
  DavServer({this.root = '/', this.hasTags = true});

  /// Where it answers
  final String root;
  final bool hasTags;

  final Map<String, List<int>> files = {};
  final Set<String> folders = {};
  final Map<String, int> _versions = {};
  int _version = 0;

  /// Number of files written, or sent whole
  int written = 0;
  int sent = 0;

  /// Code that it answers to everything, or an error that it throws
  int? broken;
  Object? failure;

  /// Tags that are never the ones it expects
  bool isStubborn = false;

  /// Called before a file is written, once
  FutureOr<void> Function()? onWrite;

  static const String user = 'ida', password = 'pass é';

  late final http.Client client = MockClient((request) async {
    await Future<void>.delayed(Duration.zero);
    if (failure != null) throw failure!;
    if (broken case final int code) return http.Response('', code);
    final String path = request.url.path;
    if (!path.startsWith(root)) return http.Response('<html>', 404);
    if (request.headers['Authorization'] !=
        'Basic ${base64Encode(utf8.encode('$user:$password'))}') {
      return http.Response('', 401);
    }
    final String parent = path.substring(0, path.lastIndexOf('/') + 1);
    switch (request.method) {
      case 'PROPFIND':
        return http.Response(
            '', path == root || folders.contains(path) ? 207 : 404);
      case 'MKCOL':
        return http.Response('', folders.add(path) ? 201 : 405);
      case 'GET':
        final List<int>? bytes = files[path];
        if (bytes == null) return http.Response('', 404);
        final String tag = '"${_versions[path]}"';
        if (hasTags && request.headers['If-None-Match'] == tag) {
          return http.Response('', 304, headers: {'etag': tag});
        }
        sent++;
        return http.Response.bytes(bytes, 200,
            headers: {if (hasTags) 'etag': tag});
      case 'PUT':
        final FutureOr<void> Function()? before = onWrite;
        onWrite = null;
        await before?.call();
        if (!folders.contains(parent)) return http.Response('', 409);
        final String? over = request.headers['If-Match'];
        if (hasTags &&
            (over != null && (isStubborn || over != '"${_versions[path]}"') ||
                request.headers['If-None-Match'] == '*' &&
                    files.containsKey(path))) {
          return http.Response('', 412);
        }
        written++;
        files[path] = request.bodyBytes;
        _versions[path] = ++_version;
        return http.Response('', 204,
            headers: {if (hasTags) 'etag': '"$_version"'});
    }
    return http.Response('', 405);
  });
}
