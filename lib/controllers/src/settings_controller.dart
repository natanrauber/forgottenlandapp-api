import 'package:forgottenlandapp_adapters/adapters.dart';
import 'package:forgottenlandapp_utils/utils.dart';
import 'package:shelf/shelf.dart';

import '../../utils/src/error_handler.dart';

class SettingsController {
  SettingsController(this.databaseClient);

  final IDatabaseClient databaseClient;

  Future<Response> get(Request request, String value) async {
    if (value == 'features') return _getFeatures();
    return ApiResponse.notFound();
  }

  Future<Response> _getFeatures() async {
    try {
      dynamic response = await databaseClient.from('features').select();
      return ApiResponse.success(data: _withCreaturesFlag(response));
    } catch (e) {
      return handleError(e);
    }
  }

  /// The Creatures page ships in the app, but the `features` table has no
  /// row for it, so the client-side flag is always off and the button stays
  /// disabled. Return a default enabled `Creatures` entry when the table
  /// does not have one yet; a row in the table always wins over the
  /// default, so the flag can still be switched off from the database.
  List<dynamic> _withCreaturesFlag(dynamic response) {
    final List<dynamic> features = response is List<dynamic>
        ? <dynamic>[...response]
        : <dynamic>[];
    final bool hasCreatures = features.any(
      (dynamic e) => e is Map<String, dynamic> && e['name'] == 'Creatures',
    );
    if (!hasCreatures) {
      features.add(<String, dynamic>{'name': 'Creatures', 'enabled': true});
    }
    return features;
  }
}
