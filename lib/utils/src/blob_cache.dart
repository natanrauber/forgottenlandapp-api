import 'dart:async';
import 'dart:convert';

/// In-memory cache for Supabase JSON blobs, shared by every controller.
///
/// Supabase egress is the scarce resource (free-plan quota, no second
/// grace period), and most tables here are ETL-written blobs that change
/// on a known cadence, so re-reading the same blob per request is pure
/// egress. Values are stored as encoded JSON: every caller decodes its
/// own copy, so the mutations callers apply to parsed records (world
/// filtering, rank assignment, `isOnline` flags) can never leak into
/// the cached blob or into another request.
///
/// Guarantees:
/// - Fresh hit: returned without calling the loader (no Supabase read).
/// - Single-flight: concurrent misses for one key share one loader call.
/// - Stale-on-error: if the loader throws and any previous value exists,
///   the stale value is served instead of failing the request. With no
///   previous value the error propagates unchanged, so cold-start
///   failures keep their existing error handling.
/// - Null and empty-list results are not cached: a missing row or an
///   empty table is cheap to re-read and must not hide newly seeded
///   data for a whole TTL.
class BlobCache {
  BlobCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// The one cache shared across controllers (overview, highscores and
  /// character all read the same blobs through it).
  static final BlobCache shared = BlobCache();

  // TTLs follow each source's ETL cadence, not the request rate.
  /// Online-now ticks: matches the existing 60s overview cache.
  static const Duration ttlLive = Duration(seconds: 60);

  /// Today's exp-gain / online-time blobs (provisional, updated
  /// through the day).
  static const Duration ttlToday = Duration(minutes: 5);

  /// Feature flags and the verified-livestreams list: small, but a
  /// flag flip should not wait long to take effect.
  static const Duration ttlFlags = Duration(minutes: 5);
  static const Duration ttlVerifiedStreams = Duration(minutes: 15);

  /// Daily-cadence blobs: yesterday/period highscores, rook-master,
  /// bazaar and event calendar (daily ETL rows).
  static const Duration ttlDaily = Duration(hours: 1);

  /// Bound on distinct keys (events search/page variants are the only
  /// unbounded key space); the oldest entry is evicted past this.
  static const int maxEntries = 256;

  final DateTime Function() _now;
  final Map<String, _BlobEntry> _entries = <String, _BlobEntry>{};
  final Map<String, Future<String?>> _inFlight = <String, Future<String?>>{};

  /// Returns the cached JSON value for [key], loading and caching it
  /// via [load] when missing or older than [ttl]. The returned value
  /// is a fresh decode on every call and is safe for the caller to
  /// mutate. Returns null only when [load] returns null.
  Future<dynamic> get(
    String key,
    Duration ttl,
    Future<dynamic> Function() load,
  ) async {
    final _BlobEntry? entry = _entries[key];
    if (entry != null && _now().difference(entry.at) < ttl) {
      return jsonDecode(entry.json);
    }
    final Future<String?> flight =
        _inFlight.putIfAbsent(key, () => _load(key, load));
    final String? json = await flight;
    return json == null ? null : jsonDecode(json);
  }

  Future<String?> _load(String key, Future<dynamic> Function() load) async {
    try {
      final dynamic value = await load();
      if (value == null) return null;
      // Empty lists are served to this caller but not stored.
      if (value is List<dynamic> && value.isEmpty) return jsonEncode(value);
      final String json = jsonEncode(value);
      _entries[key] = _BlobEntry(json, _now());
      _evictOldest();
      return json;
    } catch (_) {
      final _BlobEntry? stale = _entries[key];
      if (stale == null) rethrow;
      // Restart the TTL on the stale value so an outage retries the
      // loader at most once per TTL per key instead of per request;
      // recovery is then picked up within one TTL.
      _entries[key] = _BlobEntry(stale.json, _now());
      return stale.json;
    } finally {
      // ignore: unawaited_futures
      _inFlight.remove(key);
    }
  }

  void _evictOldest() {
    while (_entries.length > maxEntries) {
      String oldestKey = _entries.keys.first;
      for (final MapEntry<String, _BlobEntry> e in _entries.entries) {
        if (e.value.at.isBefore(_entries[oldestKey]!.at)) oldestKey = e.key;
      }
      _entries.remove(oldestKey);
    }
  }
}

class _BlobEntry {
  _BlobEntry(this.json, this.at);

  final String json;
  final DateTime at;
}
