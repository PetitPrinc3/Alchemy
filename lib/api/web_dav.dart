import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../utils/project.dart';
import 'http_client.dart';

enum ServerProblem {
  /// Nothing answers: no network, or a server that is only at home
  unreachable,

  /// Its certificate was made by itself, or is too old
  certificate,

  /// Without encryption, and out of the local network
  notSecure,

  /// Wrong name or password, or not allowed there
  refused,

  /// It answers, but it is something else
  notWebDav,
  full,
  other,
}

class ServerException implements Exception {
  const ServerException(this.problem, [this.details]);

  final ServerProblem problem;
  final Object? details;

  @override
  String toString() => 'Server: ${problem.name}${details == null ? '' : ', $details'}';
}

/// Someone else wrote the file since it was read.
class ConflictException implements Exception {
  const ConflictException();
}

/// A file as it was read. The tag tells whether it changed, if the server gives
/// one.
typedef ServerFile = ({List<int> bytes, String? tag});

/// A folder on a server of the user, that speaks WebDAV: Nextcloud, a NAS...
class WebDav {
  WebDav({
    required this.folder,
    required this.user,
    required this.password,
    required http.Client client,
  }) : _client = client;

  /// Ends with a slash
  final Uri folder;
  final String user;
  final String password;
  final http.Client _client;

  static const String _name = 'Alchemy';

  // ---- Finding it ----

  /// Tries what the user typed, then where the usual servers keep it.
  static Future<WebDav> find(String address, String user, String password,
      {required http.Client client}) async {
    final String typed = address.trim();
    if (typed.isEmpty) throw const ServerException(ServerProblem.notWebDav);
    final bool hasScheme = RegExp(r'^https?://', caseSensitive: false)
        .hasMatch(typed);
    final Uri? secure = Uri.tryParse(hasScheme ? typed : 'https://$typed');
    if (secure == null || secure.host.isEmpty) {
      throw const ServerException(ServerProblem.notWebDav);
    }
    if (!isSafe(secure)) throw const ServerException(ServerProblem.notSecure);

    ServerException? problem;
    for (final Uri base in [
      secure,
      // At home, many are not encrypted
      if (!hasScheme && isLocal(secure.host)) Uri.parse('http://$typed'),
    ]) {
      try {
        return await _findUnder(base, user, password, client);
      } on ServerException catch (e) {
        if (e.problem == ServerProblem.refused) rethrow;
        // What the first one says is closer to what was typed
        problem ??= e;
      }
    }
    throw problem!;
  }

  static Future<WebDav> _findUnder(
      Uri base, String user, String password, http.Client client) async {
    final Uri root = base.replace(
        path: base.path.endsWith('/') ? base.path : '${base.path}/',
        query: null,
        fragment: null);
    final Uri plain = Uri(
        scheme: root.scheme,
        host: root.host,
        port: root.hasPort ? root.port : null,
        path: root.path);
    ServerException? problem;
    for (final String path in [
      if (!plain.path.contains('dav')) ...[
        // Nextcloud and ownCloud. The second one also takes an e-mail address
        'remote.php/dav/files/${Uri.encodeComponent(user)}/',
        'remote.php/webdav/',
      ],
      '',
      if (!plain.path.contains('dav')) ...['webdav/', 'dav/'],
    ]) {
      final WebDav server = WebDav(
        folder: plain.resolve(path),
        user: user,
        password: password,
        client: client,
      );
      try {
        if (!await server._isThere()) continue;
        final WebDav found = WebDav(
          folder: server.folder.path.endsWith('/$_name/')
              ? server.folder
              : server.folder.resolve('$_name/'),
          user: user,
          password: password,
          client: client,
        );
        await found._create();
        return found;
      } on ServerException catch (e) {
        if (e.problem != ServerProblem.other &&
            e.problem != ServerProblem.notWebDav) {
          rethrow;
        }
        problem ??= e;
      }
    }
    throw problem ?? const ServerException(ServerProblem.notWebDav);
  }

  static bool isSafe(Uri address) =>
      address.isScheme('https') || isLocal(address.host);

  /// At home, or behind a private network: the password does not cross the
  /// Internet.
  static bool isLocal(String host) {
    final InternetAddress? address = InternetAddress.tryParse(host);
    if (address == null) {
      return !host.contains('.') ||
          const ['.local', '.lan', '.home', '.internal', '.home.arpa']
              .any(host.toLowerCase().endsWith);
    }
    final List<int> b = address.rawAddress;
    return address.isLoopback ||
        address.isLinkLocal ||
        (b.length == 4
            ? b[0] == 10 ||
                b[0] == 192 && b[1] == 168 ||
                b[0] == 172 && b[1] >= 16 && b[1] < 32 ||
                b[0] == 100 && b[1] >= 64 && b[1] < 128
            : b[0] & 0xfe == 0xfc);
  }

  // ---- Talking to it ----

  Future<http.Response> _send(String method, Uri address,
      {Map<String, String> headers = const {}, List<int>? body}) async {
    Uri to = address;
    for (int i = 0; i < 4; i++) {
      final http.Request request = http.Request(method, to)
        ..followRedirects = false
        ..headers.addAll({
          'Authorization':
              'Basic ${base64Encode(utf8.encode('$user:$password'))}',
          'User-Agent': userAgent,
          // The tag of a compressed answer is not the one of the file
          'Accept-Encoding': 'identity',
          ...headers,
        });
      if (body != null) request.bodyBytes = body;
      final http.Response answer;
      try {
        answer = await http.Response.fromStream(await _client.send(request));
      } on HandshakeException catch (e) {
        throw ServerException(ServerProblem.certificate, e);
      } catch (e) {
        if (!isNetworkFailure(e)) rethrow;
        throw ServerException(ServerProblem.unreachable, e);
      }
      final String? moved = answer.headers['location'];
      if (answer.statusCode ~/ 100 != 3 ||
          answer.statusCode == 304 ||
          moved == null) {
        return answer;
      }
      final Uri next = to.resolve(moved);
      // The password only goes where the user sent it
      if (next.host != to.host || !isSafe(next)) {
        throw const ServerException(ServerProblem.notWebDav, 'moved');
      }
      to = next;
    }
    throw const ServerException(ServerProblem.notWebDav, 'moved again');
  }

  static ServerException _problemOf(http.Response answer) =>
      ServerException(switch (answer.statusCode) {
        401 || 403 => ServerProblem.refused,
        413 || 507 => ServerProblem.full,
        404 || 405 || 501 => ServerProblem.notWebDav,
        _ => ServerProblem.other,
      }, answer.statusCode);

  Future<bool> _isThere() async {
    final http.Response answer =
        await _send('PROPFIND', folder, headers: const {'Depth': '0'});
    if (answer.statusCode == 207) return true;
    if (const {401, 429}.contains(answer.statusCode) ||
        answer.statusCode >= 500 && answer.statusCode != 501) {
      throw _problemOf(answer);
    }
    return false;
  }

  Future<void> _create() async {
    final http.Response answer = await _send('MKCOL', folder);
    // 405: it is there already
    if (answer.statusCode ~/ 100 == 2 || answer.statusCode == 405) return;
    // Some say something else about it
    if (await _isThere()) return;
    throw _problemOf(answer);
  }

  /// Null if there is none. Without content if it is still the one of [tag].
  Future<ServerFile?> read(String name, {String? tag}) async {
    final http.Response answer = await _send('GET', folder.resolve(name),
        headers: {if (tag != null) 'If-None-Match': tag});
    return switch (answer.statusCode) {
      200 => (bytes: answer.bodyBytes, tag: _tagOf(answer)),
      304 => (bytes: const <int>[], tag: tag),
      404 || 409 => null,
      _ => throw _problemOf(answer),
    };
  }

  /// Gives the tag of what was written, if the server says it. Throws a
  /// [ConflictException] if the file is no longer the one of [over]; there must
  /// be none if [isNew].
  Future<String?> write(String name, List<int> bytes,
      {String? over, bool isNew = false}) async {
    Future<http.Response> put() => _send('PUT', folder.resolve(name),
        headers: {
          'Content-Type': 'application/octet-stream',
          // Weak tags only tell that two files look alike
          if (over != null && !over.startsWith('W/')) 'If-Match': over,
          if (isNew) 'If-None-Match': '*',
        },
        body: bytes);
    http.Response answer = await put();
    // The folder was removed
    if (answer.statusCode == 404 || answer.statusCode == 409) {
      await _create();
      answer = await put();
    }
    if (answer.statusCode == 412) throw const ConflictException();
    if (answer.statusCode ~/ 100 != 2) throw _problemOf(answer);
    return _tagOf(answer);
  }

  static String? _tagOf(http.Response answer) => answer.headers['etag'];
}
