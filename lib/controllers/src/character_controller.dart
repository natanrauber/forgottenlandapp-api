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
      MyHttpResponse response = await _getCharacter(pathTibiaDataSelfHosted, name);
      if (response.statusCode != 200) {
        final MyHttpResponse fallback = await _getCharacter(pathTibiaData, name);
        if (fallback.statusCode == 200) response = fallback;
        // An upstream 400/404 means the character does not exist; only
        // gateway-style failures (502 etc.) are server errors.
        if (response.statusCode != 200 &&
            (response.statusCode == 400 || response.statusCode == 404 || fallback.statusCode == 400 || fallback.statusCode == 404)) {
          return ApiResponse.notFound();
        }
      }
      if (response.statusCode != 200) return ApiResponse.error('TibiaData character lookup failed: ${response.statusCode}');
      if (_notFound(name, response)) return ApiResponse.notFound();
      if (_notOnRookgaard(response)) return ApiResponse.notAcceptable();
      await _getExpGain(name, response);
      await _getOnlineTime(name, response);
      await _getRookmaster(name, response);
      return ApiResponse.success(data: response.dataAsMap['character']);
    } catch (e) {
      return handleError(e);
    }
  }

  Future<MyHttpResponse> _getCharacter(String? base, String name) =>
      httpClient.get('$base/character/${name.replaceAll(' ', '%20')}');

  // The upstream payload has no `character` entry (or no nested
  // `character` object) for a nonexistent character, so guard each level
  // instead of indexing into null, which threw and surfaced as a 500
  // instead of the intended 404.
  Map<dynamic, dynamic>? _characterData(MyHttpResponse response) {
    final dynamic character = response.dataAsMap['character'];
    if (character is! Map<dynamic, dynamic>) return null;
    final dynamic characterData = character['character'];
    if (characterData is! Map<dynamic, dynamic>) return null;
    return characterData;
  }

  bool _notFound(String name, MyHttpResponse response) =>
      _characterData(response)?['name']?.toString().toLowerCase() != name;

  bool _notOnRookgaard(MyHttpResponse response) =>
      _characterData(response)?['residence']?.toString().toLowerCase() != 'rookgaard';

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
