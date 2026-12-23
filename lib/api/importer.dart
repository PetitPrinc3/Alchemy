import 'dart:async';

import 'package:logging/logging.dart';

import '../api/deezer.dart';
import '../api/definitions.dart';
import '../api/download.dart';
import '../utils/track_match.dart';

Importer importer = Importer();

class Importer {
  //Options
  bool download = false;

  late String title;
  late String description;
  late List<ImporterTrack> tracks;
  late String playlistId;
  Playlist? playlist;

  bool done = false;
  bool busy = false;

  late StreamController _streamController;

  Stream get updateStream => _streamController.stream;
  int get ok =>
      tracks.fold(0, (v, t) => (t.state == TrackImportState.OK) ? v + 1 : v);
  int get error =>
      tracks.fold(0, (v, t) => (t.state == TrackImportState.ERROR) ? v + 1 : v);

  Importer();

  //Start importing wrapper
  Future<void> start(
      String title, String? description, List<ImporterTrack> tracks) async {
    //Save variables
    playlist = null;
    this.title = title;
    this.description = description ?? '';
    this.tracks = tracks.map((t) {
      t.state = TrackImportState.NONE;
      return t;
    }).toList();

    //Create playlist
    playlistId = await deezerAPI.createPlaylist(title: title);

    busy = true;
    done = false;
    _streamController = StreamController.broadcast();
    _start();
  }

  //Start importer
  Future _start() async {
    for (int i = 0; i < tracks.length; i++) {
      try {
        String? id = await _searchTrack(tracks[i]);
        //Not found
        if (id == null) {
          tracks[i].state = TrackImportState.ERROR;
          _streamController.add(tracks[i]);
          continue;
        }
        //Add to playlist
        await deezerAPI.addToPlaylist(id, playlistId.toString());
        tracks[i].state = TrackImportState.OK;
      } catch (_) {
        //Error occurred, mark as error
        tracks[i].state = TrackImportState.ERROR;
      }
      _streamController.add(tracks[i]);
    }
    // A failure here must not leave the import running for ever
    try {
      //Get full playlist
      playlist = await deezerAPI.playlist(playlistId, nb: 10000);
      playlist?.library = true;

      //Download
      if (download) {
        await downloadManager.addOfflinePlaylist(playlist!, private: false);
      }
    } catch (e) {
      Logger.root.warning('Imported playlist not loaded: $e');
    }

    //Mark as done
    done = true;
    busy = false;
    //To update UI
    _streamController.add(null);
    _streamController.close();
  }

  //Find track on Deezer servers
  Future<String?> _searchTrack(ImporterTrack track) =>
      deezerAPI.finder.findTrack(MusicMatch(
        title: track.title,
        artists: track.artists,
        isrc: track.isrc,
        duration: track.duration,
      ));
}

class ImporterTrack {
  String title;
  List<String> artists;
  String? isrc;
  Duration? duration;
  TrackImportState state;

  ImporterTrack(this.title, this.artists,
      {this.isrc, this.duration, this.state = TrackImportState.NONE});
}

enum TrackImportState { NONE, ERROR, OK }
