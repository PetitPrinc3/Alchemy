import 'dart:convert';

import 'package:http/http.dart' as http;

import '../exports/deezer_export.dart';
import '../exports/foreign_library.dart';
import 'http_client.dart';

/// Reads a public playlist of Deezer from its page, like a browser does.
Future<ForeignPlaylist?> readDeezerLink(String link) async {
  String address = link.trim();
  if (isDeezerShortLink(address)) {
    final http.Request request = http.Request('GET', Uri.parse(address))
      ..followRedirects = false;
    final http.StreamedResponse response = await httpClient.send(request);
    address = response.headers['location'] ?? '';
  }
  final String? id = deezerPlaylistOf(address);
  if (id == null) return null;
  final http.Response response = await httpClient.get(
    Uri.https('www.deezer.com', '/en/playlist/$id'),
    headers: const {'User-Agent': _browser, 'Accept-Language': 'en'},
  );
  return parseDeezerPage(utf8.decode(response.bodyBytes));
}

const String _browser =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';
