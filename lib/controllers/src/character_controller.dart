import 'dart:async';

import 'package:forgottenlandapp_adapters/adapters.dart';
import 'package:forgottenlandapp_models/models.dart';
import 'package:forgottenlandapp_utils/utils.dart';
import 'package:shelf/shelf.dart';
import 'package:shelf_router/shelf_router.dart';

import '../../utils/src/error_handler.dart';
import 'highscores_controller.dart';

typedef HE = HighscoresEntry;
typedef OE = OnlineEntry;

class CharacterController {
  CharacterController(this.env, this.databaseClient, this.httpClient, this.highscoresCtrl) {
    pathTibiaData = env[EnvVar.pathTibiaDataApi];
    pathTibiaDataSelfHosted = env[EnvVar.pathTibiaDataApiSelfHosted];
  }

  final Env env;
  final IDatabaseClient databaseClient;
  final IHttpClient httpClient;
  final HighscoresController highscoresCtrl;

  String? pathTibiaData;
  String? pathTibiaDataSelfHosted;

  Future<Response> get(Request request) async {
    String? name = request.params['name']?.toLowerCase().replaceAll('%20', ' ');
    if (name == null) return ApiResponse.error('Missing param "name"');

    try {
      // Public TibiaData's /character endpoint returns 502 while other
      // endpoints work, which broke search on every client branch (they
      // share this API). Prefer the self-hosted instance (same v4 shape,
      // already used for highscores), fall back to public, and only
      // report Not Found when an upstream actually answered.
      // Bound the whole fallback chain well inside the client's 10s
      // receive timeout (adapters MyDioClient): sequentially awaiting
      // two upstreams that can each take ~10s meant a successful public
      // fallback often arrived after the client had already given up.
      // The self-hosted instance gets a short first slice; the public
      // fallback gets whatever is left of the budget. Timeouts count
      // as gateway failures (null), never as Not Found.
      final Stopwatch budget = Stopwatch()..start();
      MyHttpResponse? response = await _getCharacter(pathTibiaDataSelfHosted, name, _selfHostedSlice);
      if (response?.statusCode != 200) {
        final Duration remaining = _lookupBudget - budget.elapsed;
        final MyHttpResponse? fallback =
            remaining > Duration.zero ? await _getCharacter(pathTibiaData, name, remaining) : null;
        if (fallback?.statusCode == 200) response = fallback;
        // An upstream 400/404 means the character does not exist; only
        // gateway-style failures (502 etc.) are server errors.
        if (response?.statusCode != 200 &&
            (response?.statusCode == 400 ||
                response?.statusCode == 404 ||
                fallback?.statusCode == 400 ||
                fallback?.statusCode == 404)) {
          return ApiResponse.notFound();
        }
        response ??= fallback;
      }
      if (response?.statusCode != 200) {
        return ApiResponse.error('TibiaData character lookup failed: ${response?.statusCode ?? 'timeout'}');
      }
      final MyHttpResponse character = response!;
      if (_notFound(name, character)) return ApiResponse.notFound();
      if (_notOnRookgaard(character)) return ApiResponse.notAcceptable();
      await _getExpGain(name, character);
      await _getOnlineTime(name, character);
      await _getRookmaster(name, character);
      return ApiResponse.success(data: character.dataAsMap['character']);
    } catch (e) {
      return handleError(e);
    }
  }

  // Total budget for the self-hosted + public lookup chain, and the
  // first slice given to the self-hosted instance before falling back.
  // Leaves headroom inside the client's 10s receive timeout for the
  // exp-gain/online-time/rookmaster lookups that follow.
  static const Duration _lookupBudget = Duration(seconds: 8);
  static const Duration _selfHostedSlice = Duration(seconds: 4);

  /// Null on timeout: the underlying request is abandoned (the HTTP
  /// client has no per-request timeout/cancel), but the caller stops
  /// waiting so the fallback still fits the client's receive timeout.
  Future<MyHttpResponse?> _getCharacter(String? base, String name, Duration timeout) async {
    try {
      return await httpClient.get('$base/character/${name.replaceAll(' ', '%20')}').timeout(timeout);
    } on TimeoutException {
      return null;
    }
  }

  dynamic _characterInfo(MyHttpResponse response) => response.dataAsMap['character']?['character'];

  bool _notFound(String name, MyHttpResponse response) =>
      _characterInfo(response)?['name']?.toString().toLowerCase() != name;

  bool _notOnRookgaard(MyHttpResponse response) =>
      _characterInfo(response)?['residence']?.toString().toLowerCase() != 'rookgaard';

  Future<void> _getExpGain(String name, MyHttpResponse res) async {
    res.dataAsMap['character']['experiencegained'] = <String, dynamic>{};
    List<String> timeframes = <String>['today', 'yesterday', 'last7days', 'last30days'];
    for (String tf in timeframes) {
      final Record? rec = await highscoresCtrl.localGetExpGain('all', 'experiencegained+$tf', null);
      if (rec == null) continue;
      for (HE e in rec.list) {
        if (e.match(name)) res.dataAsMap['character']['experiencegained'][tf] = e.toJson();
      }
    }
  }

  Future<void> _getOnlineTime(String name, MyHttpResponse res) async {
    res.dataAsMap['character']['onlinetime'] = <String, dynamic>{};
    List<String> timeframes = <String>['today', 'yesterday', 'last7days', 'last30days'];
    for (String tf in timeframes) {
      final Online? online = await highscoresCtrl.localGetOnlineTime('all', 'onlinetime+$tf', null);
      if (online == null) continue;
      for (OE e in online.list) {
        if (e.match(name)) res.dataAsMap['character']['onlinetime'][tf] = e.toJson();
      }
    }
  }

  Future<void> _getRookmaster(String name, MyHttpResponse res) async {
    final Record? rec = await highscoresCtrl.localGetRookmaster('all', null);
    if (rec == null) return;
    for (HE e in rec.list) {
      if (e.match(name)) res.dataAsMap['character']['rookmaster'] = e.toJson();
    }
  }
}
