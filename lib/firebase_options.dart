import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

/// Firebase 프로젝트 `whaleerp`(회사 Google 계정, 계획 결정 11)에 붙는 설정. 콘솔에서 받은 `google-services.json` ·
/// `GoogleService-Info.plist` 의 값을 옮겼다(flutterfire CLI 가 만드는 파일과 같은 모양). 그래서 Android 의
/// google-services Gradle 플러그인과 iOS plist 번들 없이 `Firebase.initializeApp(options: ...)` 으로 붙는다.
///
/// 여기 값은 비밀이 아니다. 앱이 어느 Firebase 프로젝트에 붙는지 알려 주는 식별자이고, 앱 패키지 안에 그대로 들어간다.
/// 직원 앱과 픽업 앱은 같은 프로젝트에 앱을 따로 등록한다(픽업 앱은 자기 저장소에 자기 값을 둔다).
abstract final class DefaultFirebaseOptions {
  /// 지금 운영체제의 설정. Android · iOS 밖에서는 null(Firebase 를 붙이지 않는다).
  static FirebaseOptions? get currentPlatform =>
      switch (defaultTargetPlatform) {
        TargetPlatform.android => android,
        TargetPlatform.iOS => ios,
        _ => null,
      };

  static const android = FirebaseOptions(
    apiKey: 'AIzaSyAGOj_DjmEkNcD_aSFiq2azh6ZKiUJNViQ',
    appId: '1:641951088088:android:42800803dc1b8cd6cdc6ad',
    messagingSenderId: '641951088088',
    projectId: 'whaleerp',
    storageBucket: 'whaleerp.firebasestorage.app',
  );

  static const ios = FirebaseOptions(
    apiKey: 'AIzaSyAMGAnl2TKkUgI_waNSD1GxozocGe_LJ-E',
    appId: '1:641951088088:ios:cef034df4e46f177cdc6ad',
    messagingSenderId: '641951088088',
    projectId: 'whaleerp',
    storageBucket: 'whaleerp.firebasestorage.app',
    iosBundleId: 'kr.co.whaleerp.staff',
  );
}
