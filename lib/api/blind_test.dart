import 'dart:math';

import '../service/audio_service.dart';
import '../settings.dart';
import '../utils/connectivity.dart';
import 'blind_questions.dart';
import 'cache.dart';
import 'deezer.dart';
import 'definitions.dart';
import 'music_library.dart';
import 'phone_library.dart';

class BlindTestRanking {
  final int best;
  final int? rank;
  final int? players;
  final List<(String name, int score)> top;
  const BlindTestRanking({
    required this.best,
    this.rank,
    this.players,
    this.top = const [],
  });
}

/// One game: questions, answers and points.
abstract class BlindTestGame {
  final Playlist playlist;
  final BlindTestSubType type;
  BlindTestGame(this.playlist, this.type);

  final List<BlindQuestion> questions = [];
  int points = 0;

  /// The official game needs the network. The other one is played on the device,
  /// with the downloads when there is no network.
  factory BlindTestGame.of(Playlist playlist, BlindTestSubType type) =>
      settings.blindTestType == BlindTestType.DEEZER &&
              !network.isOffline &&
              !PhoneLibrary.owns(playlist.id)
          ? _OfficialGame(playlist, type)
          : LocalGame(playlist, type);

  Future<void> load();

  Future<void> play(AudioPlayerHandler player, BlindQuestion question);

  /// Sends an answer. Returns the id of the right one.
  Future<String> answer(BlindQuestion question, String id, Duration left);

  Future<BlindTestRanking> finish();

  /// Before playing.
  Future<BlindTestRanking?> ranking();

}

/// Made from the tracks of the playlist, scores kept on the device.
class LocalGame extends BlindTestGame {
  LocalGame(super.playlist, super.type);

  @override
  Future<void> load() async {
    List<Track> tracks = playlist.tracks ?? const [];
    if (tracks.length < (playlist.trackCount ?? 0) || tracks.isEmpty) {
      await for (final Playlist page
          in musicLibrary.playlist(playlist.id ?? '')) {
        tracks = page.tracks ?? tracks;
      }
    }
    questions.addAll(makeBlindQuestions(
      tracks.where((t) => musicLibrary.isPlayable(t.id)).toList(),
      type,
      Random(),
    ));
  }

  @override
  Future<void> play(AudioPlayerHandler player, BlindQuestion question) =>
      player.playBlindTest(
          track: question.track, cover: playlist.image?.full);

  @override
  Future<String> answer(
      BlindQuestion question, String id, Duration left) async {
    final String good = question.track!.id!;
    if (id == good) points += pointsFor(left);
    return good;
  }

  String get _key => '${playlist.id}_${type.name}';

  @override
  Future<BlindTestRanking> ranking() async =>
      BlindTestRanking(best: cache.blindTestScores[_key] ?? 0);

  @override
  Future<BlindTestRanking> finish() async {
    if (points > (cache.blindTestScores[_key] ?? 0)) {
      cache.blindTestScores[_key] = points;
      await cache.save();
    }
    return ranking();
  }
}

/// Questions, answers and scores come from Deezer.
class _OfficialGame extends BlindTestGame {
  _OfficialGame(super.playlist, super.type);

  String? _token;

  static Future<Map<String, dynamic>> _call(
      String operation, String query, Map<String, dynamic> variables) async {
    final Map<dynamic, dynamic> answer = await deezerAPI.callPipeApi(params: {
      'operationName': operation,
      'query': query,
      'variables': variables,
    });
    final Object? data = answer['data'];
    if (data is! Map<String, dynamic>) {
      throw Exception('${answer['errors'] ?? 'No answer'}');
    }
    return data;
  }

  @override
  Future<void> load() async {
    final Map<String, dynamic> data = await _call(
      'StartBlindtestSession',
      _startQuery,
      {
        'additionalPlayers': 0,
        'id': playlist.id,
        'questionType':
            type == BlindTestSubType.TRACKS ? 'TRACKS' : 'ARTISTS',
      },
    );
    final dynamic session = data['blindTestStartSession'];
    _token = session['token'];
    for (final dynamic question in session['questions']) {
      questions.add(BlindQuestion(
        mediaToken: question['mediaToken']['payload'],
        choices: [
          for (final dynamic choice in question['choices'])
            if (choice['id'] != null)
              Track(
                id: choice['id'],
                title: choice['title'],
                artists: [
                  for (final dynamic edge
                      in choice['contributors']?['edges'] ?? const [])
                    Artist(
                      id: edge['node']['id'],
                      name: edge['node']['name'],
                      image: ImageDetails(
                        fullUrl: edge['node']['picture']?['large']?[0],
                        thumbUrl: edge['node']['picture']?['small']?[0],
                      ),
                    ),
                ],
              ),
        ],
      ));
    }
    if (questions.isEmpty) throw const NotEnoughTracks();
  }

  @override
  Future<void> play(AudioPlayerHandler player, BlindQuestion question) =>
      player.playBlindTest(
          mediaToken: question.mediaToken, cover: playlist.image?.full);

  @override
  Future<String> answer(
      BlindQuestion question, String id, Duration left) async {
    final Map<String, dynamic> data = await _call(
      'MakeBlindtestGuess',
      _guessQuery,
      {
        'answerId': id,
        'questionScore': '${pointsFor(left)}',
        'step': questions.indexOf(question),
        'token': _token,
      },
    );
    final dynamic guess = data['blindTestMakeAGuess'];
    _token = guess['state']['token'];
    points += guess['scoreVariation'] as int;
    final String good = guess['answer']['id'];
    question.track = question.choices.where((t) => t.id == good).firstOrNull ??
        Track(id: good);
    return good;
  }

  @override
  Future<BlindTestRanking> ranking() async {
    final (Map<String, dynamic> score, Map<String, dynamic> board) = await (
      _call('Score', _scoreQuery, {'id': playlist.id}),
      _call('Leaderboard', _boardQuery, {'blindtestId': playlist.id}),
    ).wait;
    final dynamic test = board['blindTest'];
    final dynamic leaders = test?['leaderboard'];
    return BlindTestRanking(
      best: score['me']?['games']?['blindTest']?['bestScore'] ?? 0,
      rank: test?['userRank'],
      players: leaders?['playersCount'],
      top: [
        for (final dynamic player in leaders?['topRankedPlayers'] ?? const [])
          (player['user']?['name'] ?? '', player['bestScore'] ?? 0),
      ],
    );
  }

  @override
  Future<BlindTestRanking> finish() async {
    await _call('SaveScore', _saveQuery, {'id': playlist.id, 'score': points});
    return ranking();
  }

  static const String _startQuery =
      'mutation StartBlindtestSession(\$id: String!, \$additionalPlayers: Int = 0, \$questionType: BlindTestQuestionTypeInput = TRACKS) {\n  blindTestStartSession(\n    id: \$id\n    type: PLAYLIST\n    additionalPlayers: \$additionalPlayers\n    questionType: \$questionType\n  ) {\n    token\n    additionalTokens {\n      token\n      __typename\n    }\n    maxScorePerQuestion\n    blindTest {\n      id\n      title\n      cover {\n        ...Picture\n        __typename\n      }\n      __typename\n    }\n    questions {\n      mediaToken {\n        payload\n        expiresAt\n        __typename\n      }\n      choices {\n        ...Choices\n        __typename\n      }\n      __typename\n    }\n    __typename\n  }\n}\n\nfragment Picture on Picture {\n  ...PictureSmall\n  ...PictureMedium\n  ...PictureLarge\n  __typename\n}\n\nfragment PictureSmall on Picture {\n  id\n  small: urls(pictureRequest: {height: 100, width: 100})\n  __typename\n}\n\nfragment PictureMedium on Picture {\n  id\n  medium: urls(pictureRequest: {width: 264, height: 264})\n  __typename\n}\n\nfragment PictureLarge on Picture {\n  id\n  large: urls(pictureRequest: {width: 500, height: 500})\n  __typename\n}\n\nfragment Choices on Track {\n  id\n  title\n  contributors {\n    edges {\n      node {\n        ... on Artist {\n          id\n          name\n          picture {\n            ...Picture\n            __typename\n          }\n          __typename\n        }\n        __typename\n      }\n      __typename\n    }\n    __typename\n  }\n  album {\n    id\n    cover {\n      ...Picture\n      __typename\n    }\n    __typename\n  }\n  __typename\n}';
  static const String _guessQuery =
      'mutation MakeBlindtestGuess(\$token: String!, \$answerId: String!, \$questionScore: String!, \$step: Int!) {\n  blindTestMakeAGuess(\n    token: \$token\n    guess: \$answerId\n    value: \$questionScore\n    step: \$step\n  ) {\n    answer {\n      id\n      __typename\n    }\n    state {\n      token\n      __typename\n    }\n    scoreVariation\n    __typename\n  }\n}';
  static const String _scoreQuery =
      'query Score(\$id: String!) {\n  me {\n    games {\n      blindTest {\n        bestScore(id: \$id, type: PLAYLIST)\n        hasPlayed\n        __typename\n      }\n      __typename\n    }\n    __typename\n  }\n}';
  static const String _boardQuery =
      'query Leaderboard(\$blindtestId: String!) {\n  blindTest(id: \$blindtestId, type: PLAYLIST) {\n    ...UserScoreAndRank\n    leaderboard {\n      topRankedPlayers {\n        user {\n          name\n          id\n          picture {\n            ...Picture\n            __typename\n          }\n          __typename\n        }\n        rank\n        bestScore\n        __typename\n      }\n      playersCount\n      __typename\n    }\n    __typename\n  }\n}\n\nfragment UserScoreAndRank on BlindTest {\n  id\n  userRank\n  userBestScore\n  __typename\n}\n\nfragment Picture on Picture {\n  ...PictureSmall\n  ...PictureMedium\n  ...PictureLarge\n  __typename\n}\n\nfragment PictureSmall on Picture {\n  id\n  small: urls(pictureRequest: {height: 100, width: 100})\n  __typename\n}\n\nfragment PictureMedium on Picture {\n  id\n  medium: urls(pictureRequest: {width: 264, height: 264})\n  __typename\n}\n\nfragment PictureLarge on Picture {\n  id\n  large: urls(pictureRequest: {width: 500, height: 500})\n  __typename\n}';
  static const String _saveQuery =
      'mutation SaveScore(\$id: String!, \$score: Int!) {\n  saveBlindTestScore(id: \$id, type: PLAYLIST, score: \$score) {\n    status\n    __typename\n  }\n}';
}
