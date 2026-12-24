import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

/// 딥링크(계획 3단계 · 결정 7). api 가 알림톡 · 메일로 보내는 웹 링크를 누르면 앱이 열리고 그 화면을 띄운다.
/// 웹의 `/.well-known/apple-app-site-association` · `assetlinks.json` 이 이 앱을 가리켜야 OS 가 앱으로 넘긴다.
/// 경로를 바꾸면 그 두 파일과 AndroidManifest.xml 도 같이 바꾼다.
const deepLinkPaths = ['/invite', '/password-reset/link', '/affiliations'];

/// 앱을 연 링크가 웹뷰로 열 주소면 그대로, 아니면 null. [base] 와 같은 https 출처의 [deepLinkPaths] 만 받는다.
/// `#token=…`(초대 · 비밀번호 재설정)은 웹이 읽으므로 지키고, 로그에는 남기지 않는다.
Uri? deepLinkTarget(Uri link, Uri base) =>
    link.scheme == 'https' &&
        link.scheme == base.scheme &&
        link.host == base.host &&
        link.port == base.port &&
        link.userInfo.isEmpty &&
        deepLinkPaths.contains(link.path)
    ? link
    : null;

/// 웹뷰에 실제로 열 주소. 지금 화면과 `#` 뒤만 다르면 웹뷰는 페이지를 다시 읽지 않아 새 토큰이 무시되므로,
/// 쿼리에 [now] 를 붙여 새로 읽게 한다(예: 만료된 재설정 링크 화면에서 새 링크를 누름).
Uri reloadingTarget(Uri target, Uri? current, DateTime now) =>
    target.hasFragment &&
        current != null &&
        current.removeFragment() == target.removeFragment()
    ? target.replace(
        queryParameters: {
          ...target.queryParameters,
          'opened': '${now.millisecondsSinceEpoch}',
        },
      )
    : target;

/// 꺼져 있던 앱을 링크로 열었으면 그 링크. 없거나 2초 안에 못 읽으면 null(그때도 [AppLinks.uriLinkStream] 으로 온다).
Future<Uri?> readInitialLink([Future<Uri?> Function()? read]) async {
  try {
    return await (read ?? AppLinks().getInitialLink)().timeout(
      const Duration(seconds: 2),
    );
  } catch (e, s) {
    reportDeepLinkError(e, s);
    return null;
  }
}

/// 예외 글에 링크(토큰)가 들어 있을 수 있어 종류만 남긴다.
void reportDeepLinkError(Object e, StackTrace s) => FlutterError.reportError(
  FlutterErrorDetails(
    exception: StateError('${e.runtimeType}'),
    stack: s,
    library: 'deep_link',
    context: ErrorDescription('앱을 연 링크를 읽지 못함'),
  ),
);
