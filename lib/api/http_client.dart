import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../utils/network.dart';

/// Called when a request fails because of the network.
void Function()? onRequestFailed;

/// Whether requests are refused right away, because the app is offline.
bool Function()? isRequestBlocked;

/// Shared client for every API call.
///
/// `http.get()` and `http.post()` open a new connection, TLS handshake included,
/// for each request. Reusing one client keeps connections alive between calls,
/// and the timeout prevents a screen from loading forever on a bad network.
final http.Client httpClient = _AppClient(
  IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 10)),
  const Duration(seconds: 25),
);

/// For pictures. They are read ten at a time: without a limit, ten that stopped
/// on the way keep all the others waiting, for minutes.
final http.Client pictureClient = PatientClient(
  IOClient(HttpClient()..connectionTimeout = const Duration(seconds: 10)),
  const Duration(seconds: 15),
);

/// Nothing was reached. Asking again, or someone else, would not help.
bool isNetworkFailure(Object e) =>
    e is TimeoutException ||
    e is IOException ||
    e is http.ClientException ||
    e is OfflineException;

class _AppClient extends http.BaseClient {
  _AppClient(this._inner, this._timeout);

  final http.Client _inner;
  final Duration _timeout;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (isRequestBlocked?.call() ?? false) throw const OfflineException();
    try {
      return await _inner.send(request).timeout(_timeout);
    } catch (e) {
      if (isNetworkFailure(e)) onRequestFailed?.call();
      rethrow;
    }
  }

  @override
  void close() => _inner.close();
}

/// Gives up on an answer that stops coming, however long the whole of it takes.
class PatientClient extends http.BaseClient {
  PatientClient(this._inner, this._patience);

  final http.Client _inner;
  final Duration _patience;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (isRequestBlocked?.call() ?? false) throw const OfflineException();
    final http.StreamedResponse answer =
        await _inner.send(request).timeout(_patience);
    return http.StreamedResponse(
      answer.stream.timeout(_patience),
      answer.statusCode,
      contentLength: answer.contentLength,
      request: answer.request,
      headers: answer.headers,
      isRedirect: answer.isRedirect,
      persistentConnection: answer.persistentConnection,
      reasonPhrase: answer.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
