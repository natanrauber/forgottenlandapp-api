import 'package:forgottenlandapp_adapters/adapters.dart';
import 'package:forgottenlandapp_utils/utils.dart';
import 'package:shelf/shelf.dart';

import '../../utils/utils.dart';

abstract class ICalendarController {
  Future<Response> get(Request request);
}

class CalendarController implements ICalendarController {
  CalendarController(this.databaseClient);

  final IDatabaseClient databaseClient;

  @override
  Future<Response> get(Request request) async {
    try {
      // Served from the daily ETL cache (table `event-calendar`, one
      // row scraped from the official Tibia.com event calendar).
      // Never scrape Tibia.com per request: it intermittently serves
      // a security block to this host. A stale row (data.updated_at)
      // beats an error, so age is reported, not enforced.
      dynamic response = await BlobCache.shared.get(
        'calendar',
        BlobCache.ttlDaily,
        () => databaseClient.from('event-calendar').select('data').maybeSingle(),
      );
      if (response == null) return ApiResponse.noContent();
      return ApiResponse.success(
        data: response['data'] as Map<String, dynamic>,
      );
    } catch (e) {
      return ApiResponse.error(e);
    }
  }
}
