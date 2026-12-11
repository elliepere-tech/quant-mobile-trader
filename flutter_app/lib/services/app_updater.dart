import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

class UpdateInfo {
  final String version;
  final int buildNumber;
  final String apkUrl;
  final bool isGitHubApiAsset;
  final String releaseNotes;

  const UpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.apkUrl,
    this.isGitHubApiAsset = false,
    required this.releaseNotes,
  });
}

class SavedUpdateConfig {
  final String checkUrl;
  final String token;

  const SavedUpdateConfig({required this.checkUrl, required this.token});
}

class AppUpdater {
  static const String currentVersion = '0.2.43';
  static const int currentBuild = 45;

  static const String defaultCheckUrl =
      'http://111.229.101.39/quant-mobile/release/version.json';
  static const String githubCheckUrl =
      'https://api.github.com/repos/elliepere-tech/quant-mobile-trader/releases/latest';
  static const String lanCheckUrl =
      'http://10.131.118.60:8788/release/version.json';

  static Future<File> _configFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/update_config.json');
  }

  static Future<SavedUpdateConfig> loadConfig() async {
    try {
      final f = await _configFile();
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        var url = ((j['check_url'] as String?) ?? '').trim();
        if (url.isEmpty || url == githubCheckUrl) {
          url = defaultCheckUrl;
        }
        return SavedUpdateConfig(
          checkUrl: url,
          token: (j['token'] as String?) ?? '',
        );
      }
    } catch (_) {}
    return const SavedUpdateConfig(checkUrl: defaultCheckUrl, token: '');
  }

  static Future<void> saveConfig(String checkUrl, String token) async {
    try {
      final f = await _configFile();
      await f.writeAsString(jsonEncode({
        'check_url': checkUrl.trim(),
        'token': token.trim(),
      }));
    } catch (_) {}
  }

  static Future<UpdateInfo?> checkForUpdate({
    String checkUrl = defaultCheckUrl,
    String? bearerToken,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 12);
    final hasToken = bearerToken != null && bearerToken.trim().isNotEmpty;
    try {
      final req = await client.getUrl(Uri.parse(checkUrl));
      req.headers.set('User-Agent', 'QuantMobileTrader/$currentVersion');
      req.headers.set('Accept', 'application/vnd.github+json');
      if (hasToken) {
        req.headers.set('Authorization', 'Bearer ${bearerToken.trim()}');
      }
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();
      if (resp.statusCode == 404) {
        throw Exception('私有仓库需填写一次 GitHub Token（或点下方切换局域网更新源）');
      }
      if (resp.statusCode != 200) {
        throw Exception('HTTP ${resp.statusCode}');
      }
      final data = jsonDecode(body) as Map<String, dynamic>;

      // Case 1: Custom / LAN version.json format
      if (data.containsKey('apk_url')) {
        final remoteBuild = (data['build'] as num?)?.toInt() ?? 0;
        final remoteVer = (data['version'] as String?) ?? '0.0.0';
        if (remoteBuild > currentBuild || _isNewerVersion(remoteVer, currentVersion)) {
          return UpdateInfo(
            version: remoteVer,
            buildNumber: remoteBuild,
            apkUrl: data['apk_url'] as String,
            isGitHubApiAsset: false,
            releaseNotes: (data['notes'] as String?) ?? '修复与功能优化',
          );
        }
        return null;
      }

      // Case 2: GitHub Releases API format (supports Private repos via asset API url!)
      final tag = ((data['tag_name'] as String?) ?? '').replaceFirst(RegExp(r'^v'), '');
      final notes = (data['body'] as String?) ?? '新版本可用';
      final assets = (data['assets'] as List?) ?? const [];
      String? apkUrl;
      bool useApiAsset = false;
      for (final a in assets) {
        final name = (a['name'] as String?) ?? '';
        if (name.endsWith('.apk')) {
          if (hasToken && a['url'] != null) {
            // Private repo requires API asset URL + Accept: application/octet-stream
            apkUrl = a['url'] as String?;
            useApiAsset = true;
          } else {
            apkUrl = a['browser_download_url'] as String?;
          }
          break;
        }
      }
      if (apkUrl != null && _isNewerVersion(tag, currentVersion)) {
        return UpdateInfo(
          version: tag,
          buildNumber: currentBuild + 1,
          apkUrl: apkUrl,
          isGitHubApiAsset: useApiAsset,
          releaseNotes: notes,
        );
      }
      return null;
    } finally {
      client.close();
    }
  }

  static Future<void> downloadAndInstall({
    required UpdateInfo info,
    String? bearerToken,
    required void Function(double progress, int receivedBytes, int totalBytes) onProgress,
    void Function(String stage)? onStage,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..idleTimeout = const Duration(seconds: 25);
    try {
      onStage?.call('正在连接下载服务器...');
      final uri = Uri.parse(info.apkUrl);
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 20));
      req.headers.set('User-Agent', 'QuantMobileTrader/$currentVersion');
      if (info.isGitHubApiAsset) {
        req.headers.set('Accept', 'application/octet-stream');
      }
      if (bearerToken != null &&
          bearerToken.trim().isNotEmpty &&
          (info.isGitHubApiAsset || uri.host == 'api.github.com')) {
        req.headers.set('Authorization', 'Bearer ${bearerToken.trim()}');
      }
      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) {
        throw Exception('下载失败 (HTTP ${resp.statusCode})');
      }

      final dir = await getTemporaryDirectory();
      final safeVer = info.version.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
      final apkFile = File('${dir.path}/quant_mobile_update_$safeVer.apk');
      if (await apkFile.exists()) {
        await apkFile.delete();
      }
      final sink = apkFile.openWrite();
      final total = resp.contentLength;
      var received = 0;

      onStage?.call('正在下载安装包...');
      onProgress(0.0, 0, total);
      try {
        await for (final chunk in resp.timeout(
          const Duration(seconds: 25),
          onTimeout: (s) => s.addError(TimeoutException('下载数据流超时（25秒无响应）')),
        )) {
          sink.add(chunk);
          received += chunk.length;
          final pct = total > 0 ? (received / total).clamp(0.0, 1.0) : -1.0;
          onProgress(pct, received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      onProgress(1.0, received, total > 0 ? total : received);
      onStage?.call('下载完成，正在拉起安卓安装器...');

      final result = await OpenFilex.open(
        apkFile.path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw Exception('拉起安装器失败: ${result.message}');
      }
    } on TimeoutException catch (e) {
      throw Exception('${e.message ?? "连接或下载超时"}，请重试或切换局域网秒更源');
    } finally {
      client.close(force: true);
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
