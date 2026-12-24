import 'dart:async';

import 'package:forgottenlandapp_api/utils/utils.dart';
import 'package:test/test.dart';

void main() {
  late DateTime now;
  late BlobCache cache;
  const Duration ttl = Duration(minutes: 5);

  setUp(() {
    now = DateTime(2026, 12, 24);
    cache = BlobCache(now: () => now);
  });

  test('fresh hit does not call the loader again', () async {
    int loads = 0;
    Future<dynamic> load() async => <String, dynamic>{'n': ++loads};

    expect(await cache.get('k', ttl, load), <String, dynamic>{'n': 1});
    now = now.add(const Duration(minutes: 4));
    expect(await cache.get('k', ttl, load), <String, dynamic>{'n': 1});
    expect(loads, 1);
  });

  test('expired entry reloads', () async {
    int loads = 0;
    Future<dynamic> load() async => <String, dynamic>{'n': ++loads};

    await cache.get('k', ttl, load);
    now = now.add(ttl);
    expect(await cache.get('k', ttl, load), <String, dynamic>{'n': 2});
  });

  test('concurrent misses share one loader call (single-flight)', () async {
    int loads = 0;
    final Completer<dynamic> gate = Completer<dynamic>();
    Future<dynamic> load() {
      loads++;
      return gate.future;
    }

    final Future<dynamic> a = cache.get('k', ttl, load);
    final Future<dynamic> b = cache.get('k', ttl, load);
    gate.complete(<String, dynamic>{'n': 1});

    expect(await a, <String, dynamic>{'n': 1});
    expect(await b, <String, dynamic>{'n': 1});
    expect(loads, 1);
  });

  test('stale value is served when the loader throws', () async {
    await cache.get('k', ttl, () async => <String, dynamic>{'n': 1});
    now = now.add(ttl);

    int loads = 0;
    Future<dynamic> failing() async {
      loads++;
      throw StateError('supabase down');
    }

    expect(await cache.get('k', ttl, failing), <String, dynamic>{'n': 1});
    // The stale TTL restarts, so the outage is not retried per request.
    expect(await cache.get('k', ttl, failing), <String, dynamic>{'n': 1});
    expect(loads, 1);
    // After that TTL the loader is retried and recovery is picked up.
    now = now.add(ttl);
    expect(
      await cache.get('k', ttl, () async => <String, dynamic>{'n': 2}),
      <String, dynamic>{'n': 2},
    );
  });

  test('error propagates when there is no stale value', () async {
    expect(
      () => cache.get('k', ttl, () async => throw StateError('down')),
      throwsStateError,
    );
  });

  test('null and empty-list results are served but not cached', () async {
    int loads = 0;
    Future<dynamic> loadNull() async {
      loads++;
      return null;
    }

    expect(await cache.get('n', ttl, loadNull), isNull);
    expect(await cache.get('n', ttl, loadNull), isNull);
    expect(loads, 2);

    Future<dynamic> loadEmpty() async {
      loads++;
      return <dynamic>[];
    }

    expect(await cache.get('e', ttl, loadEmpty), <dynamic>[]);
    expect(await cache.get('e', ttl, loadEmpty), <dynamic>[]);
    expect(loads, 4);
  });

  test('caller mutations never leak into the cached blob', () async {
    Future<dynamic> load() async => <String, dynamic>{
          'list': <dynamic>[
            <String, dynamic>{'name': 'a', 'isOnline': false},
          ],
        };

    final dynamic first = await cache.get('k', ttl, load);
    first['list'][0]['isOnline'] = true;
    first['list'].clear();

    final dynamic second = await cache.get('k', ttl, load);
    expect(second['list'], hasLength(1));
    expect(second['list'][0]['isOnline'], isFalse);
  });

  test('keys are independent', () async {
    await cache.get('a', ttl, () async => <String, dynamic>{'n': 1});
    expect(
      await cache.get('b', ttl, () async => <String, dynamic>{'n': 2}),
      <String, dynamic>{'n': 2},
    );
  });
}
