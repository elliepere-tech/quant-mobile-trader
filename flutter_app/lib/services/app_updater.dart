import 'dart:convert';
import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

class UpdateInfo {
  final String version;
  final int buildNumber;
  final String apkUrl;
  final String releaseNotes;

  const UpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.apkUrl,
    required this.releaseNotes,
  });
}

class AppUpdater {
  static const String currentVersion = '0.2.1';
  static const int currentBuild = 3;

  /// Default GitHub Releases latest endpoint (works directly if repo is public,
  /// or with an optional token / custom server version.json URL).
  static const String defaultCheckUrl =
      'https://api.github.com/repos/elliepere-tech/quant-mobile-trader/releases/latest';

  static Future<UpdateInfo?> checkForUpdate({
    String checkUrl = defaultCheckUrl,
    String? bearerToken,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(checkUrl));
      req.headers.set('User-Agent', 'QuantMobileTrader/$currentVersion');
      req.headers.set('Accept', 'application/json');
      if (bearerToken != null && bearerToken.trim().isNotEmpty) {
        req.headers.set('Authorization', 'Bearer ${bearerToken.trim()}');
      }
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}: 请确认仓库已设为公开或填写有效更新地址/Token');
      }
      final data = jsonDecode(body) as Map<String, dynamic>;

      // Case 1: Custom version.json format {version, build, apk_url, notes}
      if (data.containsKey('apk_url')) {
        final remoteBuild = (data['build'] as num?)?.toInt() ?? 0;
        final remoteVer = (data['version'] as String?) ?? '0.0.0';
        if (remoteBuild > currentBuild || _isNewerVersion(remoteVer, currentVersion)) {
          return UpdateInfo(
            version: remoteVer,
            buildNumber: remoteBuild,
            apkUrl: data['apk_url'] as String,
            releaseNotes: (data['notes'] as String?) ?? '修复与功能优化',
          );
        }
        return null;
      }

      // Case 2: GitHub Releases API format
      final tag = ((data['tag_name'] as String?) ?? '').replaceFirst(RegExp(r'^v'), '');
      final notes = (data['body'] as String?) ?? '新版本可用';
      final assets = (data['assets'] as List?) ?? const [];
      String? apkUrl;
      for (final a in assets) {
        final name = (a['name'] as String?) ?? '';
        if (name.endsWith('.apk')) {
          apkUrl = a['browser_download_url'] as String?;
          break;
        }
      }
      if (apkUrl != null && _isNewerVersion(tag, currentVersion)) {
        return UpdateInfo(
          version: tag,
          buildNumber: currentBuild + 1,
          apkUrl: apkUrl,
          releaseNotes: notes,
        );
      }
      return null;
    } finally {
      client.close();
    }
  }

  static Future<void> downloadAndInstall({
    required String apkUrl,
    String? bearerToken,
    required void Function(double progress) onProgress,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(apkUrl));
      req.headers.set('User-Agent', 'QuantMobileTrader/$currentVersion');
      if (bearerToken != null && bearerToken.trim().isNotEmpty) {
        req.headers.set('Authorization', 'Bearer ${bearerToken.trim()}');
      }
      final resp = await req.close();
      if (resp.statusCode != 200) {
        throw Exception('下载失败 (HTTP ${resp.statusCode})');
      }

      final dir = await getTemporaryDirectory();
      final apkFile = File('${dir.path}/quant_mobile_update.apk');
      final sink = apkFile.openWrite();
      final total = resp.contentLength;
      var received = 0;

      await for (final chunk in resp) {
        sink.add(chunk);
        received += chunk.length;
        if (total > 0) {
          onProgress((received / total).clamp(0.0, 1.0));
        }
      }
      await sink.flush();
      await sink.close();
      onProgress(1.0);

      final result = await OpenFilex.open(
        apkFile.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw Exception('拉起安装器失败: ${result.message}');
      }
    } finally {
      client.close();
    }
  }

  static bool _isNewerVersion(String remote, String local) {
    final rParts = remote.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final lParts = local.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = rParts.length > lParts.length ? rParts.length : lParts.length;
    for (var i = 0; i < len; i++) {
      final r = i < rParts.length ? rParts[i] : 0;
      final l = i < lParts.length ? lParts[i] : 0;
      if (r > l) return true;
      if (r < l) return false;
    }
    return false;
  }
}
