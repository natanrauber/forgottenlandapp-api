import 'package:forgottenlandapp_adapters/adapters.dart';
import 'package:forgottenlandapp_models/models.dart';
import 'package:forgottenlandapp_utils/utils.dart';
import 'package:shelf/shelf.dart';

import '../../utils/utils.dart';
import '../controllers.dart';

class HighscoresController {
  HighscoresController(
    this.env,
    this.databaseClient,
    this.httpClient,
    this.onlineCtrl,
  );

  final Env env;
  final IDatabaseClient databaseClient;
  final IHttpClient httpClient;
  final IOnlineController onlineCtrl;

  Future<Response> get(
      Request request, String world, String category, String page) async {
    int pageAux = int.tryParse(page) ?? 1;

    if (category.contains('experiencegained'))
      return getExpGain(world, category, pageAux);
    if (category.contains('onlinetime'))
      return getOnlineTime(world, category, pageAux);
    if (category.contains('rookmaster')) return getRookmaster(world, pageAux);
    return getFromTibiaData(world, category, pageAux);
  }

  Future<Response> getFromTibiaData(
      String? world, String? category, int page) async {
    try {
      Record? record = await _getFromTibiaData(world, category, page);
      if (record == null) return ApiResponse.noContent();
      return ApiResponse.success(data: record.toJson());
    } catch (e) {
      return handleError(e);
    }
  }

  Future<Record?> _getFromTibiaData(
      String? world, String? category, int page) async {
    MyHttpResponse response = await httpClient.get(
      '${env[EnvVar.pathTibiaDataApiSelfHosted]}/highscores/$world/$category/none/$page',
    );
    if (!response.success) return null;
    if (response.dataAsMap['highscores'] is! Map<String, dynamic>) return null;

    Record record = Record.fromJson(
        response.dataAsMap['highscores'] as Map<String, dynamic>);
    if (record.list.isEmpty) return null;
    return record;
  }

  List<T> _filterWorld<T>(String world, List<T> list) {
    if (world == 'all') return list;
    if (list is List<OnlineEntry>) {
      list.removeWhere(
          (T e) => (e as OnlineEntry).world?.toLowerCase() != world);
    } else if (list is List<HighscoresEntry>) {
      list.removeWhere(
          (T e) => (e as HighscoresEntry).world?.name?.toLowerCase() != world);
    }
    return list;
  }

  List<T> _addMissingRank<T>(int? page, List<T> list) {
    if (list.isEmpty) return list;
    int offset = page == null ? 0 : 50 * (page - 1);
    if (list is List<HighscoresEntry>) {
      for (T e in list) {
        (e as HighscoresEntry).rank = list.indexOf(e) + 1 + offset;
      }
    } else if (list is List<OnlineEntry>) {
      for (T e in list) {
        (e as OnlineEntry).rank = list.indexOf(e) + 1 + offset;
      }
    }
    return list;
  }

  Future<Response> getExpGain(String world, String category, int? page) async {
    String? table = tableFromCategory[category];

    if (page != null && page <= 0)
      return ApiResponse.error('Invalid page number');
    if (table == null) return ApiResponse.error('Invalid category');

    try {
      Record? record = await localGetExpGain(world, category, page);
      if (record == null) return ApiResponse.noContent();
      return ApiResponse.success(data: record.toJson());
    } catch (e) {
      return handleError(e);
    }
  }

  Future<Record?> localGetExpGain(
      String world, String category, int? page) async {
    String table = tableFromCategory[category]!;
    Map<String, Object> query = queryFromCategory[category]!;
    // Blob cache: character lookup alone re-reads this blob once per
    // timeframe; the query values are in the key so a day rollover
    // never serves yesterday's "today" blob.
    dynamic response = await BlobCache.shared.get(
      'expgain:$category:${query.values.join('/')}',
      category.endsWith('+today') ? BlobCache.ttlToday : BlobCache.ttlDaily,
      () => databaseClient
          .from(table)
          .select('data,timestamp')
          .match(query)
          .maybeSingle(),
    );
    if (response is! Map<String, dynamic>) return null;
    if (response['data'] is! Map<String, dynamic>) return null;

    Record record = Record.fromJson(response['data'] as Map<String, dynamic>);
    record.timestamp = response['timestamp'] as String?;
    record.list = _filterWorld<HighscoresEntry>(world, record.list);
    if (page != null)
      record.list =
          record.list.getSegment<HighscoresEntry>(size: 50, index: page - 1);
    record.list = _addMissingRank<HighscoresEntry>(page, record.list);

    if (record.list.isEmpty) return null;
    return record;
  }

  Future<Response> getOnlineTime(
      String world, String category, int? page) async {
    String? table = tableFromCategory[category];

    if (page != null && page <= 0)
      return ApiResponse.error('Invalid page number');
    if (table == null) return ApiResponse.error('Invalid category');

    try {
      Online? online = await localGetOnlineTime(world, category, page);
      if (online == null) return ApiResponse.noContent();
      return ApiResponse.success(data: online.toJson());
    } catch (e) {
      return handleError(e);
    }
  }

  Future<Online?> localGetOnlineTime(
      String world, String category, int? page) async {
    String? table = tableFromCategory[category]!;
    Map<String, Object> query = queryFromCategory[category]!;
    dynamic response = await BlobCache.shared.get(
      'onlinetime:$category:${query.values.join('/')}',
      category.endsWith('+today') ? BlobCache.ttlToday : BlobCache.ttlDaily,
      () =>
          databaseClient.from(table).select('data').match(query).maybeSingle(),
    );
    if (response is! Map<String, dynamic>) return null;
    if (response['data'] is! Map<String, dynamic>) return null;

    Online online = Online.fromJson(response['data'] as Map<String, dynamic>);
    online.list = _filterWorld<OnlineEntry>(world, online.list);
    if (page != null)
      online.list =
          online.list.getSegment<OnlineEntry>(size: 50, index: page - 1);
    online.list = _addMissingRank<OnlineEntry>(page, online.list);

    if (online.list.isEmpty) return null;
    return online;
  }

  Future<Response> getRookmaster(String world, int? page) async {
    if (page != null && page < 0)
      return ApiResponse.error('Invalid page number');

    try {
      Record? record = await localGetRookmaster(world, page);
      if (record == null) return ApiResponse.noContent();
      return ApiResponse.success(data: record.toJson());
    } catch (e) {
      return handleError(e);
    }
  }

  Future<Record?> localGetRookmaster(String world, int? page) async {
    dynamic response = await BlobCache.shared.get(
      'rookmaster',
      BlobCache.ttlDaily,
      () => databaseClient
          .from('rook-master')
          .select('data,timestamp')
          .order('date')
          .limit(1)
          .maybeSingle(),
    );
    if (response == null) return null;

    Record record = Record.fromJson(response['data'] as Map<String, dynamic>);
    record.timestamp = response['timestamp'] as String?;
    record.list = _filterWorld<HighscoresEntry>(world, record.list);
    if (page != null)
      record.list =
          record.list.getSegment<HighscoresEntry>(size: 50, index: page - 1);
    record.list = _addMissingRank<HighscoresEntry>(page, record.list);

    if (record.list.isEmpty) return null;
    return record;
  }

  Future<Response> events(
      Request request, String world, String type, String page) async {
    int pageAux = int.tryParse(page) ?? 1;

    if (pageAux <= 0) return ApiResponse.error('Invalid page number');

    try {
      // `dynamic`: the postgrest builder type is not importable here without
      // adding a direct postgrest dependency (the DB client abstraction lives
      // in adapters); `dynamic` matches the existing `dynamic response` style
      // in this file, and `avoid_dynamic_calls` is disabled in analysis_options.
      dynamic query = databaseClient.from('character-events').select();
      // Case-insensitive world match: stored worlds are proper case
      // ('Antica') while clients have sent lowercase ('antica'), and an
      // exact `eq` never matched (issue #14). Escape LIKE wildcards so a
      // world name is matched literally.
      if (world.toLowerCase() != 'all') {
        final String pattern = world
            .replaceAll(r'\', r'\\')
            .replaceAll('%', r'\%')
            .replaceAll('_', r'\_');
        query = query.ilike('world', pattern);
      }
      if (type.toLowerCase() != 'all')
        query = query.eq('type', type.toLowerCase());
      // Optional character search (?search=term): case-insensitive
      // substring match, same semantics as the highscores/online
      // client-side search. LIKE wildcards escaped so the term is
      // matched literally.
      final String search =
          (request.url.queryParameters['search'] ?? '').trim();
      if (search.isNotEmpty) {
        final String pattern = search
            .replaceAll(r'\', r'\\')
            .replaceAll('%', r'\%')
            .replaceAll('_', r'\_');
        query = query.ilike('character', '%$pattern%');
      }
      // Newest day first; within a day, highest experience first
      // (pure exp_after desc, no level in the ordering). On an exact
      // date+exp_after tie, `type` descending puts a regression before
      // its paired death (same character/date/exp_after), so the death
      // renders below the level-down entry: alphabetically
      // 'regression' > 'death' > 'advancement'. PostgREST order cannot
      // express a CASE priority, and sorting in Dart would need fetching
      // every matching row (past the server row cap) before paginating;
      // this keeps pagination server-side, at the cost of an advancement
      // sorting after a regression/death only when exp_after ties exactly
      // across characters. Expanded deaths then order by real
      // `death_time` desc (most recent first, below the regression);
      // `id` is the final deterministic tiebreaker so
      // pagination never shuffles equal rows.
      // Rows are returned to the client as-is, so no select pruning;
      // the page is cached whole instead (events finalize daily,
      // today's rows are provisional through the day).
      final List<dynamic> rows = await BlobCache.shared.get(
        'events:${world.toLowerCase()}:${type.toLowerCase()}:$pageAux:'
            '${search.toLowerCase()}',
        BlobCache.ttlToday,
        () => query
            .order('date', ascending: false)
            .order('exp_after', ascending: false)
            .order('type', ascending: false)
            .order('death_time', ascending: false)
            .order('id', ascending: false)
            .range((pageAux - 1) * 50, pageAux * 50 - 1),
      ) as List<dynamic>;
      if (rows.isEmpty) return ApiResponse.noContent();
      return ApiResponse.success(data: rows);
    } catch (e) {
      return handleError(e);
    }
  }

  // Short in-memory cache: overview data changes at most every 5 min
  // (online ticks), so 60s cuts repeated Supabase blob reads (egress)
  // when several visitors load home at once, with negligible staleness.
  Map<String, dynamic>? _overviewCache;
  DateTime? _overviewCacheAt;

  Future<List<Map<String, dynamic>>> _latestEvents() async {
    dynamic query = databaseClient.from('character-events').select();
    final List<dynamic> rows = await query
        .order('date', ascending: false)
        .order('exp_after', ascending: false)
        .order('type', ascending: false)
        .order('death_time', ascending: false)
        .order('id', ascending: false)
        .range(0, 4);
    return rows.whereType<Map<String, dynamic>>().toList();
  }

  Future<T?> _safe<T>(Future<T?> future) async {
    try {
      return await future;
    } catch (_) {
      return null;
    }
  }

  Future<Response> overview(Request request) async {
    try {
      final DateTime now = DateTime.now();
      if (_overviewCache != null &&
          _overviewCacheAt != null &&
          now.difference(_overviewCacheAt!) < const Duration(seconds: 60)) {
        return ApiResponse.success(data: _overviewCache);
      }

      // All sources in parallel (was sequential awaits, ~3.5s); each is
      // isolated so one failing source no longer kills the whole overview.
      // Latest events top 5 ride along so home needs no separate
      // /events request; the full list loads only on the Events page.
      final List<dynamic> results =
          await Future.wait<dynamic>(<Future<dynamic>>[
        _safe<Online>(localGetOnlineTime('all', 'onlinetime+today', 1)),
        _safe<Record>(localGetExpGain('all', 'experiencegained+today', 1)),
        _safe<Record>(localGetRookmaster('all', 1)),
        _safe<Record>(_getFromTibiaData('all', 'experience', 1)),
        _safe<Online>(onlineCtrl.onlineNow()),
        _safe<List<Map<String, dynamic>>>(_latestEvents()),
      ]);
      Online? rOnlinetime = results[0] as Online?;
      Record? rExpgain = results[1] as Record?;
      Record? rRookmaster = results[2] as Record?;
      Record? rExperience = results[3] as Record?;
      Online? rOnline = results[4] as Online?;
      List<Map<String, dynamic>> rEvents =
          (results[5] as List<Map<String, dynamic>>?) ??
              <Map<String, dynamic>>[];

      if (rOnline != null) {
        for (OnlineEntry online in rOnline.list) {
          if (rOnlinetime?.list.any((OnlineEntry e) => e.name == online.name) ??
              false) {
            rOnlinetime?.list
                .firstWhere((OnlineEntry e) => e.name == online.name)
                .isOnline = true;
          }
          if (rExpgain?.list
                  .any((HighscoresEntry e) => e.name == online.name) ??
              false) {
            rExpgain?.list
                .firstWhere((HighscoresEntry e) => e.name == online.name)
                .isOnline = true;
          }
          if (rRookmaster?.list
                  .any((HighscoresEntry e) => e.name == online.name) ??
              false) {
            rRookmaster?.list
                .firstWhere((HighscoresEntry e) => e.name == online.name)
                .isOnline = true;
          }
          if (rExperience?.list
                  .any((HighscoresEntry e) => e.name == online.name) ??
              false) {
            rExperience?.list
                .firstWhere((HighscoresEntry e) => e.name == online.name)
                .isOnline = true;
          }
        }
      }

      Overview overview = Overview(
        experiencegained: _overviewSublist<HighscoresEntry>(rExpgain?.list),
        onlinetime: _overviewSublist<OnlineEntry>(rOnlinetime?.list),
        rookmaster: _overviewSublist<HighscoresEntry>(rRookmaster?.list),
        experience: _overviewSublist<HighscoresEntry>(rExperience?.list),
        online: _overviewSublist<OnlineEntry>(rOnline?.list, length: 25),
        events: rEvents,
        timestamp: DT.tibia.timeStamp(),
      );
      _overviewCache = overview.toJson();
      _overviewCacheAt = now;
      return ApiResponse.success(data: _overviewCache);
    } catch (e) {
      return handleError(e);
    }
  }

  List<E> _overviewSublist<E>(List<E>? list, {int length = 5}) {
    if (list == null) return <E>[];
    if (list.length <= length) return list;
    return list.sublist(0, length);
  }
}
