import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:staff/app_version.dart';

void main() {
  group('updateNeed', () {
    UpdateNeed need(String current, String min, String latest) =>
        updateNeed(current, (min: min, latest: latest));

    test('최소보다 낮으면 막고, 최신보다 낮으면 안내, 아니면 아무것도 안 한다', () {
      expect(need('1.0.0', '1.1.0', '1.2.0'), UpdateNeed.required);
      expect(need('1.1.0', '1.1.0', '1.2.0'), UpdateNeed.notice);
      expect(need('1.2.0', '1.1.0', '1.2.0'), UpdateNeed.none);
      expect(need('1.3.0', '1.1.0', '1.2.0'), UpdateNeed.none);
    });

    test('글자가 아니라 숫자로 비교한다', () {
      expect(need('1.10.0', '1.9.0', '1.10.0'), UpdateNeed.none);
      expect(need('1.9.0', '1.10.0', '1.10.0'), UpdateNeed.required);
      expect(need('2.0.0', '1.99.99', '2.0.0'), UpdateNeed.none);
    });

    test('버전을 읽지 못하면 막지 않는다', () {
      expect(need('unknown', '1.1.0', '1.2.0'), UpdateNeed.none);
      expect(need('1.0.0', 'x', '1.2.0'), UpdateNeed.none);
      expect(need('1.0.0', '1.1.0', ''), UpdateNeed.none);
    });
  });

  group('fetchAppVersions', () {
    late HttpServer server;
    late Uri base;
    late FutureOr<void> Function(HttpRequest) answer;
    final requested = <String>[];
    final reported = <FlutterErrorDetails>[];
    final original = FlutterError.onError;

    setUp(() async {
      requested.clear();
      reported.clear();
      FlutterError.onError = reported.add;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://127.0.0.1:${server.port}');
      server.listen((request) async {
        requested.add(request.uri.toString());
        await answer(request);
      });
    });
    tearDown(() async {
      FlutterError.onError = original;
      await server.close(force: true);
    });

    void reply(int status, String body) => answer = (request) async {
      request.response.statusCode = status;
      request.response.write(body);
      await request.response.close();
    };
    Future<AppVersions?> fetch(
      TargetPlatform platform, {
      Duration timeout = const Duration(seconds: 5),
    }) => HttpOverrides.runWithHttpOverrides(
      () => fetchAppVersions(base, platform, timeout: timeout),
      _RealHttp(),
    );
    final body = jsonEncode({
      'android': {'minVersion': '1.0.0', 'latestVersion': '1.1.0'},
      'ios': {'minVersion': '1.2.0', 'latestVersion': '1.3.0'},
    });

    test('웹의 /app-version.json 에서 이 플랫폼 값을 읽는다', () async {
      reply(200, body);
      expect(await fetch(TargetPlatform.android), (
        min: '1.0.0',
        latest: '1.1.0',
      ));
      expect(await fetch(TargetPlatform.iOS), (min: '1.2.0', latest: '1.3.0'));
      expect(requested, ['/app-version.json', '/app-version.json']);
      expect(reported, isEmpty);
    });

    test('이 플랫폼 값이 null 이면 null', () async {
      reply(200, '{"android":null,"ios":null}');
      expect(await fetch(TargetPlatform.android), isNull);
    });

    test('오류 상태 · JSON 아닌 본문 · 다른 모양이면 null 이고 보고한다', () async {
      for (final (status, text) in [
        (503, ''),
        (200, '<html></html>'),
        (200, '[]'),
        (200, '{"android":{"minVersion":1}}'),
        // 문자열이어도 버전 모양이 아니면 읽지 못한 것으로 본다 — 막힌 앱이 이 응답으로 풀리지 않게.
        (200, '{"android":{"minVersion":"9.0.0","latestVersion":""}}'),
        (200, '{"android":{"minVersion":"v2","latestVersion":"2.0.0"}}'),
      ]) {
        reported.clear();
        reply(status, text);
        expect(await fetch(TargetPlatform.android), isNull, reason: text);
        expect(reported, hasLength(1), reason: '$status $text');
      }
    });

    test('다른 곳으로 돌려보내면 따라가지 않는다', () async {
      answer = (request) async {
        await request.response.redirect(base.resolve('/login'));
      };
      expect(await fetch(TargetPlatform.android), isNull);
      expect(requested, ['/app-version.json']);
    });

    test('답이 없으면 시간 제한에 끊고 null', () async {
      answer = (_) {};
      expect(
        await fetch(
          TargetPlatform.android,
          timeout: const Duration(milliseconds: 100),
        ),
        isNull,
      );
      expect(reported.single.exception, isA<TimeoutException>());
    });
  });

  group('UpdateNoticeLog', () {
    late Directory directory;
    setUp(() async => directory = await Directory.systemTemp.createTemp());
    tearDown(() => directory.delete(recursive: true));

    test('같은 최신 버전은 하루에 한 번, 다음 날이나 새 버전이면 다시 띄운다', () async {
      final log = UpdateNoticeLog(() async => directory);
      final today = DateTime(2026, 12, 24, 9);
      expect(await log.due('1.1.0', today), isTrue);
      await log.record('1.1.0', today);
      expect(await log.due('1.1.0', DateTime(2026, 12, 24, 23, 59)), isFalse);
      expect(await log.due('1.2.0', today), isTrue);
      expect(await log.due('1.1.0', DateTime(2026, 12, 25)), isTrue);
    });

    test('기록은 앱을 다시 켜도(새 UpdateNoticeLog) 남아 같은 날 같은 버전은 다시 띄우지 않는다', () async {
      final today = DateTime(2026, 12, 24, 9);
      await UpdateNoticeLog(() async => directory).record('1.1.0', today);
      final restarted = UpdateNoticeLog(() async => directory);
      expect(await restarted.due('1.1.0', DateTime(2026, 12, 24, 23)), isFalse);
      expect(await restarted.due('1.1.0', DateTime(2026, 12, 25)), isTrue);
      expect(await restarted.due('1.2.0', today), isTrue);
    });

    test('저장소를 못 써도 던지지 않고, 앱을 켠 동안은 한 번만 띄운다', () async {
      final reported = <FlutterErrorDetails>[];
      final original = FlutterError.onError;
      FlutterError.onError = reported.add;
      addTearDown(() => FlutterError.onError = original);
      final log = UpdateNoticeLog(() async => throw StateError('없음'));
      final now = DateTime(2026, 12, 24);
      expect(await log.due('1.1.0', now), isTrue);
      await log.record('1.1.0', now);
      expect(await log.due('1.1.0', now), isFalse);
      expect(reported, isNotEmpty);
    });
  });

  test('스토어 주소는 플랫폼마다 이 앱을 가리킨다', () {
    expect(
      storeUrl(TargetPlatform.android).toString(),
      'https://play.google.com/store/apps/details?id=kr.co.whaleerp.staff',
    );
    expect(
      storeUrl(TargetPlatform.iOS).toString(),
      'https://apps.apple.com/app/id6851035866',
    );
  });

  testWidgets('막는 화면은 정한 문구와 업데이트 버튼 하나만 보인다', (tester) async {
    var pressed = 0;
    await tester.pumpWidget(
      MaterialApp(home: UpdateRequiredView(onUpdate: () => pressed++)),
    );
    expect(find.text('업데이트가 필요합니다'), findsOneWidget);
    expect(
      find.text('지금 버전은 더 이상 지원되지 않습니다.\n업데이트하면 이어서 사용할 수 있습니다.'),
      findsOneWidget,
    );
    expect(find.byWidgetPredicate((w) => w is ButtonStyleButton), findsOne);
    await tester.tap(find.text('업데이트'));
    expect(pressed, 1);
  });

  testWidgets('막는 화면은 글자를 크게 키운 작은 화면에서도 넘치지 않는다', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(3)),
          child: UpdateRequiredView(onUpdate: () {}),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('안내 팝업은 [나중에]면 false, [업데이트]면 true', (tester) async {
    bool? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showUpdateNotice(context),
            child: const Text('열기'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(find.text('새 버전이 나왔습니다'), findsOneWidget);
    expect(find.text('업데이트하지 않아도 계속 사용할 수 있습니다.'), findsOneWidget);
    await tester.tap(find.text('나중에'));
    await tester.pumpAndSettle();
    expect(result, isFalse);
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('업데이트'));
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });

  group('blockedAfterCheck', () {
    const versions = (min: '1.2.0', latest: '1.3.0');
    test('읽지 못하면 지금 상태를 그대로 둔다 — 켤 때는 열고, 이미 막혔으면 막은 채로', () {
      expect(
        blockedAfterCheck(blocked: false, current: '1.0.0', versions: null),
        isFalse,
      );
      expect(
        blockedAfterCheck(blocked: true, current: '1.0.0', versions: null),
        isTrue,
      );
    });
    test('읽으면 최소 버전으로 다시 정한다 — 최소를 내리면 풀린다', () {
      expect(
        blockedAfterCheck(blocked: false, current: '1.0.0', versions: versions),
        isTrue,
      );
      expect(
        blockedAfterCheck(
          blocked: true,
          current: '1.0.0',
          versions: (min: '1.0.0', latest: '1.3.0'),
        ),
        isFalse,
      );
      expect(
        blockedAfterCheck(blocked: true, current: '1.2.0', versions: versions),
        isFalse,
      );
    });
  });
}

/// flutter_test 는 HttpClient 를 가짜(늘 400)로 바꾼다. 로컬 서버를 부르려고 진짜로 되돌린다.
class _RealHttp extends HttpOverrides {}
