import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'firebase_options.dart';
import 'native_bridge.dart';

/// 앱 푸시(계획 4단계 · 결정 11). Firebase Cloud Messaging(FCM) 으로 받고, iOS 는 FCM 이 APNs 로 넘긴다.
///
/// 앱이 하는 일은 셋이다: 알림 권한 묻기 · 기기 토큰 주기(브리지), 알림을 누르면 그 화면 열기.
/// 토큰을 api 에 등록하는 일은 api 팀 협의 뒤 웹이 한다(앱은 서버를 부르지 않는다).

/// Firebase 를 붙인다. 실패해도 앱은 뜬다(푸시만 빠진다). 붙었으면 true.
/// `main()` 이 첫 프레임 전에 기다리므로 붙이기 · 배너 설정을 합쳐 5초로 끊는다 — 둘 중 어느 네이티브 호출이 답하지 않아도
/// 스플래시에 머물지 않고 푸시 없이 시작한다(PR #11 pr-agent 리뷰).
Future<bool> initPush() async {
  final options = DefaultFirebaseOptions.currentPlatform;
  if (options == null) return false;
  try {
    await () async {
      await Firebase.initializeApp(options: options);
      // iOS: 앱을 쓰는 중에 온 알림도 배너로 보인다(기본은 안 보임). Android 에는 영향이 없다.
      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(
            alert: true,
            badge: true,
            sound: true,
          );
    }().timeout(const Duration(seconds: 5));
    return true;
  } catch (e, s) {
    _report(e, s, 'Firebase 를 붙이지 못해 푸시 없이 시작');
    return false;
  }
}

/// 꺼져 있던 앱을 알림을 눌러 열었으면 그 알림. 없거나 2초 안에 못 읽으면 null.
Future<RemoteMessage?> readInitialPush() async {
  try {
    return await FirebaseMessaging.instance.getInitialMessage().timeout(
      const Duration(seconds: 2),
    );
  } catch (e, s) {
    _report(e, s, '앱을 연 알림을 읽지 못함');
    return null;
  }
}

/// 알림을 눌렀을 때 열 주소. 알림 데이터의 `path`(웹 주소 아래 경로, `/` 로 시작)를 웹 주소에 붙인다.
/// 다른 출처로 가거나(`//host`, `\`, 스킴 포함) `path` 가 없으면 null — 그때는 지금 화면 그대로 둔다.
/// `path` 라는 이름은 앱 쪽 안이다. api 가 알림을 보낼 때 같은 이름으로 넣기로 협의해야 한다.
Uri? pushTarget(Map<String, dynamic> data, Uri base) {
  final path = data['path'];
  if (path is! String ||
      !path.startsWith('/') ||
      path.startsWith('//') ||
      path.contains(r'\')) {
    return null;
  }
  final ref = Uri.tryParse(path);
  if (ref == null || ref.hasScheme || ref.hasAuthority) return null;
  final target = base.resolveUri(ref);
  return target.scheme == base.scheme &&
          target.host == base.host &&
          target.port == base.port
      ? target
      : null;
}

/// 웹에 넘기는 알림 권한 이름. Android 12 이하는 권한 창이 없어 처음부터 `granted`(설정에서 알림을 껐으면 `denied`)다.
/// `deniedPermanently` 는 Android 13+ 에서 두 번 거절해 OS 가 더는 묻지 않는 상태다(설정에서만 켤 수 있음).
/// iOS 는 한 번 거절하면 늘 `denied` 이고 역시 다시 묻지 않는다.
String pushPermissionName(AuthorizationStatus status) => switch (status) {
  AuthorizationStatus.authorized => 'granted',
  AuthorizationStatus.provisional => 'provisional',
  AuthorizationStatus.denied => 'denied',
  AuthorizationStatus.deniedPermanently => 'deniedPermanently',
  AuthorizationStatus.notDetermined => 'notDetermined',
};

bool _canReceive(AuthorizationStatus status) =>
    status == AuthorizationStatus.authorized ||
    status == AuthorizationStatus.provisional;

/// 브리지 `pushPermission`: 지금 알림 권한. 묻지 않는다.
BridgeHandler pushPermissionHandler(
  Future<AuthorizationStatus> Function() read,
) =>
    (_) async => {
      'status': pushPermissionName(
        await read().timeout(const Duration(seconds: 2)),
      ),
    };

/// 브리지 `requestPushPermission`: 아직 정하지 않았으면 OS 알림 권한 창을 띄우고 결과를 돌려준다.
/// 이미 정했으면 창 없이 지금 값을 돌려준다(OS 가 다시 묻지 않는다). 사용자가 고르는 동안 기다리므로
/// 앱 안에서 55초로 끊는다(웹은 60초 기다린다). 넘으면 `failed`.
BridgeHandler requestPushPermissionHandler(
  Future<AuthorizationStatus> Function() request,
) =>
    (_) async => {
      'status': pushPermissionName(
        await request().timeout(const Duration(seconds: 55)),
      ),
    };

/// 브리지 `pushToken`: 이 기기의 FCM 토큰. 권한이 없으면 묻지 않고 `token: null` 로 답한다.
/// 토큰을 8초 안에 못 받으면 `failed`.
/// [nativeGuarded] 가 false 면 넘기지 않는다(`failed`) — `deviceId` 와 같다. Android 웹뷰가 문서 시작 스크립트를 지원하지 않으면
/// 브리지를 맨 위 화면에 네이티브로 한정하지 못해, 오래 남는 기기 토큰을 믿을 수 없는 프레임에 줄 수 있다(PR #11 pr-agent 리뷰).
BridgeHandler pushTokenHandler({
  required Future<AuthorizationStatus> Function() readPermission,
  required Future<String?> Function() readToken,
  Future<bool> Function()? nativeGuarded,
}) => (_) async {
  if (nativeGuarded != null && !await nativeGuarded()) {
    throw StateError('웹뷰가 브리지를 맨 위 화면에 네이티브로 한정하지 못해 푸시 토큰을 넘기지 않음');
  }
  final status = await readPermission().timeout(const Duration(seconds: 2));
  if (!_canReceive(status)) {
    return {'status': pushPermissionName(status), 'token': null};
  }
  final token = await readToken().timeout(const Duration(seconds: 8));
  if (token == null || token.isEmpty) {
    throw StateError('푸시 토큰을 받지 못함');
  }
  return {'status': pushPermissionName(status), 'token': token};
};

/// FCM 토큰을 읽는다. iOS 는 APNs 토큰이 먼저 와야 FCM 토큰을 줄 수 있어(없으면 예외), 앱을 켠 직후라면 잠깐(최대 3초) 기다린다.
Future<String?> readFcmToken() async {
  final messaging = FirebaseMessaging.instance;
  if (defaultTargetPlatform == TargetPlatform.iOS) {
    for (var i = 0; i < 10 && await messaging.getAPNSToken() == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }
  // getToken 은 17.x 에서 deprecated(새 register/onRegistered 는 FID 로 보내는 방식이고 기본으로 꺼져 있다).
  // api 가 보내는 FCM HTTP v1 은 여전히 이 토큰으로 보내므로 지금은 이것을 쓴다.
  // ignore: deprecated_member_use
  return messaging.getToken();
}

/// 디버그 · 프로필 빌드에서만 알림 권한을 묻고 FCM 토큰을 로그에 찍는다. Firebase 콘솔 「테스트 메시지 전송」으로 수신을
/// 확인하는 용도다(웹이 아직 권한을 묻지 않아, 묻지 않으면 iOS 는 알림을 보이지 않는다).
/// 릴리스(스토어) 빌드에서는 아무것도 하지 않는다(권한은 웹이 `requestPushPermission`, 토큰은 `pushToken` 으로 받는다).
void logPushTokenInDebug() {
  // 프로필 빌드도 포함: iOS 디버그 빌드는 홈 화면 · 알림에서 열 수 없어 실기기 푸시 확인은 프로필로 한다.
  if (kReleaseMode) return;
  FirebaseMessaging.instance
      .requestPermission()
      .then((_) => readFcmToken())
      .then(
        (token) => debugPrint('[push] FCM 토큰: $token'),
        onError: (Object e, StackTrace s) => _report(e, s, '디버그 토큰 출력 실패'),
      );
}

void _report(Object e, StackTrace s, String context) {
  FlutterError.reportError(
    FlutterErrorDetails(
      exception: e,
      stack: s,
      library: 'push',
      context: ErrorDescription(context),
    ),
  );
}
