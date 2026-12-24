import 'dart:async';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:staff/push.dart';

void main() {
  final base = Uri.parse('https://staff-dev.whaleerp.co.kr');

  group('pushTarget', () {
    test('path 를 웹 주소에 붙인다(쿼리 · 조각 포함)', () {
      expect(
        pushTarget({'path': '/notice/12?tab=read#top'}, base).toString(),
        'https://staff-dev.whaleerp.co.kr/notice/12?tab=read#top',
      );
    });

    test('path 가 없거나 문자열이 아니거나 / 로 시작하지 않으면 null', () {
      expect(pushTarget({}, base), isNull);
      expect(pushTarget({'path': 12}, base), isNull);
      expect(pushTarget({'path': ''}, base), isNull);
      expect(pushTarget({'path': 'notice/12'}, base), isNull);
    });

    test('다른 출처로 가는 path 는 null', () {
      for (final path in [
        '//evil.com/x',
        r'/\evil.com',
        'https://evil.com/x',
        'javascript:alert(1)',
        '/%2F%2Fevil.com',
      ]) {
        final target = pushTarget({'path': path}, base);
        expect(
          target == null || target.host == base.host,
          isTrue,
          reason: path,
        );
      }
      expect(pushTarget({'path': '//evil.com/x'}, base), isNull);
      expect(pushTarget({'path': r'/\evil.com'}, base), isNull);
    });
  });

  test('권한 이름', () {
    expect(pushPermissionName(AuthorizationStatus.authorized), 'granted');
    expect(pushPermissionName(AuthorizationStatus.provisional), 'provisional');
    expect(pushPermissionName(AuthorizationStatus.denied), 'denied');
    expect(
      pushPermissionName(AuthorizationStatus.deniedPermanently),
      'deniedPermanently',
    );
    expect(
      pushPermissionName(AuthorizationStatus.notDetermined),
      'notDetermined',
    );
  });

  group('pushPermissionHandler', () {
    test('지금 권한을 돌려준다', () async {
      expect(
        await pushPermissionHandler(
          () async => AuthorizationStatus.notDetermined,
        )([]),
        {'status': 'notDetermined'},
      );
    });

    testWidgets('2초 안에 답이 없으면 실패한다', (tester) async {
      Object? error;
      Future(
        () => pushPermissionHandler(
          () => Completer<AuthorizationStatus>().future,
        )([]),
      ).then((f) => f).catchError((Object e) => error = e);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(error, isA<TimeoutException>());
    });
  });

  group('requestPushPermissionHandler', () {
    test('권한 창 결과를 돌려준다', () async {
      expect(
        await requestPushPermissionHandler(
          () async => AuthorizationStatus.authorized,
        )([]),
        {'status': 'granted'},
      );
    });

    testWidgets('사용자가 고르는 동안은 기다리고 55초를 넘기면 실패한다', (tester) async {
      Object? error;
      Future(
        () => requestPushPermissionHandler(
          () => Completer<AuthorizationStatus>().future,
        )([]),
      ).then((f) => f).catchError((Object e) => error = e);
      await tester.pump(const Duration(seconds: 54));
      expect(error, isNull);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(error, isA<TimeoutException>());
    });
  });

  group('pushTokenHandler', () {
    test('권한이 있으면 토큰을 돌려준다', () async {
      expect(
        await pushTokenHandler(
          readPermission: () async => AuthorizationStatus.authorized,
          readToken: () async => 'tok',
        )([]),
        {'status': 'granted', 'token': 'tok'},
      );
    });

    test('권한이 없으면 토큰을 읽지 않고 token: null', () async {
      for (final status in [
        AuthorizationStatus.denied,
        AuthorizationStatus.deniedPermanently,
        AuthorizationStatus.notDetermined,
      ]) {
        var read = 0;
        expect(
          await pushTokenHandler(
            readPermission: () async => status,
            readToken: () async {
              read++;
              return 'tok';
            },
          )([]),
          {'status': pushPermissionName(status), 'token': null},
        );
        expect(read, 0);
      }
    });

    test('브리지를 네이티브로 한정하지 못하면 토큰을 읽지 않고 실패한다', () async {
      var read = 0;
      await expectLater(
        pushTokenHandler(
          readPermission: () async => AuthorizationStatus.authorized,
          readToken: () async {
            read++;
            return 'tok';
          },
          nativeGuarded: () async => false,
        )([]),
        throwsStateError,
      );
      expect(read, 0);
      expect(
        await pushTokenHandler(
          readPermission: () async => AuthorizationStatus.authorized,
          readToken: () async => 'tok',
          nativeGuarded: () async => true,
        )([]),
        {'status': 'granted', 'token': 'tok'},
      );
    });

    test('토큰이 비었으면 실패한다', () async {
      for (final token in [null, '']) {
        await expectLater(
          pushTokenHandler(
            readPermission: () async => AuthorizationStatus.authorized,
            readToken: () async => token,
          )([]),
          throwsStateError,
        );
      }
    });

    testWidgets('토큰을 8초 안에 못 받으면 실패한다', (tester) async {
      Object? error;
      Future(
        () => pushTokenHandler(
          readPermission: () async => AuthorizationStatus.authorized,
          readToken: () => Completer<String?>().future,
        )([]),
      ).then((f) => f).catchError((Object e) => error = e);
      await tester.pump(const Duration(seconds: 8));
      await tester.pump();
      expect(error, isA<TimeoutException>());
    });
  });
}
