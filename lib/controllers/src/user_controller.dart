import 'dart:convert';
import 'dart:math';

import 'package:forgottenlandapp_adapters/adapters.dart';
import 'package:forgottenlandapp_models/models.dart';
import 'package:forgottenlandapp_utils/utils.dart';
import 'package:shelf/shelf.dart';

class UserController {
  UserController(this.env, this.databaseClient, this.httpClient);

  final Env env;
  final IDatabaseClient databaseClient;
  final IHttpClient httpClient;

  Future<Response> signup(Request request) async {
    try {
      dynamic requestData = jsonDecode(await request.readAsString());
      dynamic name = requestData['name'];
      dynamic secret = requestData['secret'];

      List<dynamic> response = await databaseClient.from('account').select().eq('name', name);
      if (response.isNotEmpty && response.first['verified'] == true) return ApiResponse.conflict();

      String code = 'FL:${generateRandomCode()}';
      Map<String, dynamic> account = <String, dynamic>{
        'name': name,
        'secret': secret,
        'code': code,
        'verified': false,
        'subscriber': false,
      };

      await databaseClient.from('account').upsert(account).match(<String, Object>{'name': name});

      Map<String, dynamic> data = <String, dynamic>{'code': code};
      return ApiResponse.success(data: data);
    } catch (e) {
      return ApiResponse.error(e);
    }
  }

  String generateRandomCode() {
    const String characters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    Random random = Random.secure();

    return String.fromCharCodes(Iterable<int>.generate(
      20,
      (_) => characters.codeUnitAt(random.nextInt(characters.length)),
    ));
  }

  String generateSessionToken() {
    final Random random = Random.secure();
    final List<int> bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64UrlEncode(bytes);
  }

  Future<Response> verify(Request request) async {
    try {
      dynamic requestData = jsonDecode(await request.readAsString());
      dynamic name = requestData['name'];

      // Same upstream issue as character search: public TibiaData
      // /character returns 502. Prefer self-hosted, fall back to public.
      final String encodedName = name.toString().replaceAll(' ', '%20');
      MyHttpResponse r = await httpClient.get('${env[EnvVar.pathTibiaDataApiSelfHosted]}/character/$encodedName');
      if (!r.success) {
        final MyHttpResponse fallback =
            await httpClient.get('${env[EnvVar.pathTibiaDataApi]}/character/$encodedName');
        if (fallback.success) r = fallback;
        // Same mapping as character search (PR #22): an upstream 400/404
        // means the character does not exist, so verify answers 404;
        // only gateway-style failures (502 etc.) are server errors.
        if (!r.success &&
            (r.statusCode == 400 ||
                r.statusCode == 404 ||
                fallback.statusCode == 400 ||
                fallback.statusCode == 404)) {
          return ApiResponse.notFound();
        }
      }
      if (!r.success) return ApiResponse.error('TibiaData character lookup failed: ${r.statusCode}');

      // A 200 without a character payload is still a nonexistent
      // character (404), not a crash on the comment lookup (500).
      final dynamic character = r.dataAsMap['character']?['character'];
      if (character is! Map) return ApiResponse.notFound();
      final dynamic comment = character['comment'];

      List<dynamic> response = await databaseClient.from('account').select().eq('name', name);
      if (response.isEmpty) return ApiResponse.notFound();
      if (response.first['verified'] == true) return ApiResponse.accepted();
      // A character with no Tibia comment has nothing to verify against:
      // that is a failed verification (406), not a server error (500).
      if (comment is! String || !comment.contains(response.first['code'])) return ApiResponse.notAcceptable();

      await databaseClient.from('account').update(<String, Object>{
        'verified': true,
      }).match(<String, Object>{
        'name': name,
      });
      return ApiResponse.success();
    } catch (e) {
      return ApiResponse.error(e);
    }
  }

  Future<Response> signin(Request request) async {
    try {
      dynamic requestData = jsonDecode(await request.readAsString());
      dynamic name = requestData['name'];
      dynamic secret = requestData['secret'];

      List<dynamic> response = await databaseClient.from('account').select().eq('name', name);
      if (response.isEmpty) return ApiResponse.notAcceptable();

      dynamic account = response.first;
      if (account['secret'] != secret) return ApiResponse.notAcceptable();

      User user = User.fromJson(account);
      user.token = generateSessionToken();

      await databaseClient.from('session').upsert(<String, Object>{
        'name': user.name!,
        'date': DT.tibia.today(),
        'token': user.token!,
      }).match(<String, Object>{'name': name});

      return ApiResponse.success(data: user.toJson());
    } catch (e) {
      return ApiResponse.error(e);
    }
  }

  Future<Response> validateSession(Request request) async {
    try {
      dynamic requestData = jsonDecode(await request.readAsString());
      dynamic name = requestData['name'];
      dynamic token = requestData['token'];
      if (name == null || token == null) return ApiResponse.notAcceptable();

      // A session is valid only when the presented token matches the opaque
      // token stored server-side for this user, issued today. Tokens are
      // random and unguessable, so they cannot be forged like the old
      // sha256(name + date) token.
      List<dynamic> response = await databaseClient
          .from('session')
          .select()
          .eq('name', name)
          .eq('token', token)
          .eq('date', DT.tibia.today());
      if (response.isEmpty) return ApiResponse.notAcceptable();

      return ApiResponse.success();
    } catch (e) {
      return ApiResponse.error(e);
    }
  }
}
