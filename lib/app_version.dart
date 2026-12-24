import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

/// 강제 업데이트(계획 결정 12, 2026-12-24 재영 확정). 앱이 켜질 때와 다시 앞으로 올 때 웹의 `/app-version.json` 을
/// 읽는다. 앱이 아는 주소는 웹 하나라 웹이 api 의 값을 그대로 전달한다.
/// 읽지 못하면 막지 않는다 — 서버 장애로 직원이 출퇴근을 못 하면 안 되기 때문이다.

/// 이 플랫폼의 최소 · 최신 버전.
typedef AppVersions = ({String min, String latest});

// main.dart 의 primary 와 같은 값.
const _primary = Color(0xFF4C4DDC);

enum UpdateNeed { none, notice, required }

/// `1.2.3` 을 숫자 셋으로. 다른 모양이면 null.
List<int>? _parse(String version) {
  final match = RegExp(r'^(\d{1,9})\.(\d{1,9})\.(\d{1,9})$')
      .firstMatch(version);
  return match?.groups([1, 2, 3]).map((part) => int.parse(part!)).toList();
}

bool _isLower(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] < b[i];
  }
  return false;
}

/// 버전 확인 뒤 막을지. 읽지 못했으면([versions] 가 null) 지금 상태를 그대로 둔다 — 켤 때는 막지 않고 열고,
/// 이미 막힌 채 다시 앞으로 왔을 때는 막은 채로 둔다(비행기 모드로 풀리지 않게).
bool blockedAfterCheck({
  required bool blocked,
  required String current,
  required AppVersions? versions,
}) => versions == null
    ? blocked
    : updateNeed(current, versions) == UpdateNeed.required;

/// 앱 버전 [current](예: `1.0.0`, 빌드 번호 제외)에 무엇이 필요한지. 하나라도 읽을 수 없는 값이면 막지 않는다.
UpdateNeed updateNeed(String current, AppVersions versions) {
  final now = _parse(current);
  final min = _parse(versions.min);
  final latest = _parse(versions.latest);
  if (now == null || min == null || latest == null) return UpdateNeed.none;
  if (_isLower(now, min)) return UpdateNeed.required;
  return _isLower(now, latest) ? UpdateNeed.notice : UpdateNeed.none;
}

/// 웹에서 이 플랫폼의 버전 기준을 읽는다. 실패 · 시간 초과 · 다른 모양이면 보고하고 null, 값이 없으면 그냥 null.
Future<AppVersions?> fetchAppVersions(
  Uri base,
  TargetPlatform platform, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final client = HttpClient();
  try {
    return await () async {
      final request = await client.getUrl(base.resolve('/app-version.json'));
      // 로그인 화면 등으로 돌려보내면 버전 값이 아니다.
      request.followRedirects = false;
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('응답 ${response.statusCode}');
      }
      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final key = platform == TargetPlatform.iOS ? 'ios' : 'android';
      final versions = json[key] as Map<String, dynamic>?;
      if (versions == null) return null;
      final result = (
        min: versions['minVersion'] as String,
        latest: versions['latestVersion'] as String,
      );
      // 모양이 틀린 값(빈 문자열 등)은 읽지 못한 것으로 본다. 그대로 넘기면 updateNeed 가 none 으로 보고 막힘이 풀린다.
      if (_parse(result.min) == null || _parse(result.latest) == null) {
        throw FormatException('버전 모양이 아님', body);
      }
      return result;
    }().timeout(timeout);
  } catch (e, s) {
    _report(e, s, '앱 버전 기준을 읽지 못해 막지 않음');
    return null;
  } finally {
    client.close(force: true);
  }
}

/// 새 버전 안내를 하루 한 번(같은 최신 버전 기준)만 띄우려고 마지막에 띄운 날과 버전을 파일 하나에 저장한다.
class UpdateNoticeLog {
  UpdateNoticeLog(this._directory);

  final Future<Directory> Function() _directory;
  // 파일을 못 써도 앱을 켠 동안에는 되풀이하지 않게 메모리에도 기억한다.
  String? _last;

  Future<File> _file() async =>
      File('${(await _directory()).path}/update_notice.txt');

  static String _entry(String latest, DateTime now) =>
      '${now.year}-${now.month}-${now.day} $latest';

  Future<bool> due(String latest, DateTime now) async {
    try {
      final file = await _file();
      if (_last == null && await file.exists()) {
        _last = await file.readAsString();
      }
    } catch (e, s) {
      _report(e, s, '새 버전 안내 기록을 읽지 못함');
    }
    return _last != _entry(latest, now);
  }

  Future<void> record(String latest, DateTime now) async {
    final entry = _last = _entry(latest, now);
    try {
      await (await _file()).writeAsString(entry);
    } catch (e, s) {
      _report(e, s, '새 버전 안내 기록을 쓰지 못함');
    }
  }
}

/// 이 앱의 스토어 화면. 스토어 앱이 https 주소를 받아 연다. iPhone 의 숫자는 App Store Connect 의 앱 ID 다.
Uri storeUrl(TargetPlatform platform) => Uri.parse(
  platform == TargetPlatform.iOS
      ? 'https://apps.apple.com/app/id6851035866'
      : 'https://play.google.com/store/apps/details?id=kr.co.whaleerp.staff',
);

/// 새 버전 안내 팝업. [업데이트]면 true, [나중에]나 뒤로 가기면 false.
Future<bool> showUpdateNotice(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text(
          '새 버전이 나왔습니다',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        content: const Text('업데이트하지 않아도 계속 사용할 수 있습니다.'),
        actions: [
          TextButton(
            style: TextButton.styleFrom(foregroundColor: Colors.black54),
            onPressed: () => Navigator.pop(context, false),
            child: const Text('나중에'),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: _primary),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('업데이트'),
          ),
        ],
      ),
    ) ??
    false;

/// 최소 버전보다 낮은 앱을 막는 화면. 닫는 방법이 없다. 아래 화면은 눌리지도, 화면 읽기로 읽히지도 않는다.
class UpdateRequiredView extends StatelessWidget {
  const UpdateRequiredView({
    super.key,
    required this.onUpdate,
    this.storeFailed = false,
  });

  final VoidCallback onUpdate;

  /// [업데이트]를 눌렀는데 스토어를 열지 못했으면 참 — 막는 화면에는 닫을 길이 없어 화면 안에 직접 찾는 방법을 알린다.
  final bool storeFailed;

  @override
  Widget build(BuildContext context) => BlockSemantics(
    child: Material(
      color: Colors.white,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '업데이트가 필요합니다',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 12),
                const Text(
                  '지금 버전은 더 이상 지원되지 않습니다.\n업데이트하면 이어서 사용할 수 있습니다.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, height: 1.5),
                ),
                const SizedBox(height: 28),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _primary,
                    minimumSize: const Size(200, 48),
                  ),
                  onPressed: onUpdate,
                  child: const Text('업데이트'),
                ),
                if (storeFailed) ...[
                  const SizedBox(height: 16),
                  const Text(
                    storeFailedMessage,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 14, height: 1.5),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 스토어를 열지 못했을 때의 안내 — 막는 화면 · 안내 팝업 뒤 스낵바에 같은 문구를 쓴다.
const storeFailedMessage =
    '스토어를 열지 못했습니다.\nPlay 스토어나 App Store에서 「웨일ERP 직원」을 검색해 업데이트해 주세요.';

void _report(Object e, StackTrace s, String context) =>
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: e,
        stack: s,
        library: 'app_version',
        context: ErrorDescription(context),
      ),
    );
