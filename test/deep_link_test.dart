import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:staff/deep_link.dart';
import 'package:staff/main.dart';

void main() {
  final base = Uri.parse('https://staff-dev.whaleerp.co.kr');

  group('deepLinkTarget', () {
    test('api 가 보내는 링크 세 개를 토큰까지 그대로 연다', () {
      for (final path in [
        '/invite#token=abc',
        '/password-reset/link#token=a%2Bb',
        '/affiliations',
      ]) {
        final link = Uri.parse('$base$path');
        expect(deepLinkTarget(link, base).toString(), '$base$path');
      }
    });

    test('다른 출처 · 다른 경로는 열지 않는다', () {
      for (final link in [
        'https://evil.com/invite',
        'https://staff-dev.whaleerp.co.kr.evil.com/invite',
        'https://staff-dev.whaleerp.co.kr:8443/invite',
        'https://user@staff-dev.whaleerp.co.kr/invite',
        'http://staff-dev.whaleerp.co.kr/invite',
        'whaleerp://staff-dev.whaleerp.co.kr/invite',
        'https://staff-dev.whaleerp.co.kr/home',
        'https://staff-dev.whaleerp.co.kr/invite/x',
      ]) {
        expect(deepLinkTarget(Uri.parse(link), base), isNull, reason: link);
      }
    });
  });

  group('reloadingTarget', () {
    final now = DateTime.fromMillisecondsSinceEpoch(7);
    final target = Uri.parse('$base/invite#token=new');

    test('지금 화면과 # 뒤만 다르면 새로 읽게 쿼리를 붙이고 토큰은 지킨다', () {
      for (final current in ['$base/invite', '$base/invite#token=old']) {
        expect(
          reloadingTarget(target, Uri.parse(current), now).toString(),
          '$base/invite?opened=7#token=new',
        );
      }
    });

    test('다른 화면이거나 토큰이 없으면 그대로', () {
      expect(reloadingTarget(target, Uri.parse('$base/home'), now), target);
      expect(reloadingTarget(target, null, now), target);
      final plain = Uri.parse('$base/affiliations');
      expect(reloadingTarget(plain, plain, now), plain);
    });
  });

  testWidgets('앱을 연 링크를 못 읽으면 null 이고 링크를 로그에 남기지 않는다', (tester) async {
    final reported = <FlutterErrorDetails>[];
    final original = FlutterError.onError;
    FlutterError.onError = reported.add;
    final failed = await readInitialLink(
      () async => throw const FormatException('https://x/invite#token=secret'),
    );
    Uri? late = base;
    unawaited(
      readInitialLink(() => Completer<Uri?>().future).then((v) => late = v),
    );
    await tester.pump(const Duration(seconds: 2));
    FlutterError.onError = original;
    expect(failed, isNull);
    expect(late, isNull);
    expect(reported, hasLength(2));
    expect(reported.join(), isNot(contains('secret')));
  });

  test('네이티브 설정의 도메인 · 경로가 WEB_URL 기본값 · deepLinkPaths 와 같다', () {
    final host = Uri.parse(webUrl).host;
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    List<String?> values(String name) =>
        RegExp('<data android:$name="([^"]+)"')
            .allMatches(manifest)
            .map((m) => m[1])
            .toList();
    expect(values('host'), [host]);
    expect(values('path'), deepLinkPaths);
    expect(
      File('ios/Runner/Runner.entitlements').readAsStringSync(),
      contains('<string>applinks:$host</string>'),
    );
  });
}
