import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:abelnotes/config/app_config.dart';
import 'package:abelnotes/core/platform/io.dart' as io;

/// Metadata for a newer APK published on GitHub Releases.
class GithubReleaseInfo {
  const GithubReleaseInfo({
    required this.tagName,
    required this.versionLabel,
    required this.apkUrl,
    required this.apkName,
    this.notes = '',
  });

  final String tagName;
  final String versionLabel;
  final String apkUrl;
  final String apkName;
  final String notes;
}

/// Result of handing a downloaded APK to the Android system installer.
enum ApkInstallResult {
  started,
  needsPermission,
  failed,
}

/// Checks a GitHub repository's latest release for a newer Android APK,
/// downloads it into the app cache directory, and invokes the native
/// Android installer via [MethodChannel].
class GithubUpdateService {
  GithubUpdateService({
    String? repo,
    http.Client? client,
    this.currentVersion = AppConfig.appVersion,
    this.currentBuildNumber = AppConfig.appBuildNumber,
  })  : repo = (repo ?? AppConfig.githubUpdateRepo).trim(),
        _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const MethodChannel channel = MethodChannel('abelnotes/apk_installer');

  final String repo;
  final http.Client _client;
  final bool _ownsClient;
  final String currentVersion;
  final int currentBuildNumber;

  void dispose() {
    if (_ownsClient) _client.close();
  }

  /// Queries `/releases/latest` and returns [GithubReleaseInfo] if a newer
  /// version with an `.apk` asset exists, otherwise `null`.
  Future<GithubReleaseInfo?> checkForUpdate() async {
    if (repo.isEmpty || !repo.contains('/')) return null;
    final uri = Uri.https('api.github.com', '/repos/$repo/releases/latest');
    final resp = await _client.get(uri, headers: const {
      'Accept': 'application/vnd.github+json',
      'User-Agent': 'AbelNotes-Updater',
    }).timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) return null;
    final data = jsonDecode(resp.body);
    if (data is! Map<String, dynamic>) return null;
    return parseReleaseJson(
      data,
      currentVersion: currentVersion,
      currentBuildNumber: currentBuildNumber,
    );
  }

  /// Pure parser for a GitHub release payload; exposed for unit tests.
  static GithubReleaseInfo? parseReleaseJson(
    Map<String, dynamic> data, {
    required String currentVersion,
    required int currentBuildNumber,
  }) {
    if (data['draft'] == true || data['prerelease'] == true) return null;
    final tagName = (data['tag_name'] as String?)?.trim() ?? '';
    if (tagName.isEmpty) return null;
    if (!isNewerVersion(tagName, currentVersion, currentBuildNumber)) {
      return null;
    }

    final assets = data['assets'];
    if (assets is! List) return null;
    Map<String, dynamic>? picked;
    for (final raw in assets) {
      if (raw is! Map<String, dynamic>) continue;
      final name = (raw['name'] as String?) ?? '';
      final url = (raw['browser_download_url'] as String?) ?? '';
      if (!name.toLowerCase().endsWith('.apk') || url.isEmpty) continue;
      if (picked == null) {
        picked = raw;
      } else {
        final lower = name.toLowerCase();
        // Prefer universal or arm64 APKs when multiple ABIs are uploaded.
        if (lower.contains('arm64') || lower.contains('universal')) {
          picked = raw;
        }
      }
    }
    if (picked == null) return null;

    final cleanLabel =
        tagName.startsWith('v') || tagName.startsWith('V')
            ? tagName.substring(1)
            : tagName;
    return GithubReleaseInfo(
      tagName: tagName,
      versionLabel: cleanLabel,
      apkUrl: picked['browser_download_url'] as String,
      apkName: picked['name'] as String,
      notes: (data['body'] as String?)?.trim() ?? '',
    );
  }

  /// Compares a remote tag (e.g. `v0.40.2`, `0.40.2+102`) against the
  /// installed `currentVersion` and `currentBuildNumber`.
  static bool isNewerVersion(
    String remoteTag,
    String currentVersion,
    int currentBuildNumber,
  ) {
    final remote = _parseVersion(remoteTag);
    final current = _parseVersion('$currentVersion+$currentBuildNumber');
    if (remote == null || current == null) return false;
    for (var i = 0; i < 3; i++) {
      if (remote.parts[i] != current.parts[i]) {
        return remote.parts[i] > current.parts[i];
      }
    }
    if (remote.build != null) {
      return remote.build! > (current.build ?? 0);
    }
    return false;
  }

  static ({List<int> parts, int? build})? _parseVersion(String raw) {
    var s = raw.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    final plusIdx = s.indexOf('+');
    int? build;
    if (plusIdx != -1) {
      build = int.tryParse(s.substring(plusIdx + 1).trim());
      s = s.substring(0, plusIdx);
    }
    // Strip pre-release suffix like -rc.1 if present.
    final dashIdx = s.indexOf('-');
    if (dashIdx != -1) s = s.substring(0, dashIdx);
    final segments = s.split('.');
    if (segments.isEmpty || segments.length > 3) return null;
    final nums = <int>[];
    for (final seg in segments) {
      final n = int.tryParse(seg);
      if (n == null || n < 0) return null;
      nums.add(n);
    }
    while (nums.length < 3) {
      nums.add(0);
    }
    return (parts: nums, build: build);
  }

  /// Streams [release.apkUrl] into a temporary file and returns its local path.
  Future<String> downloadApk(
    GithubReleaseInfo release, {
    void Function(double? progress)? onProgress,
  }) async {
    final req = http.Request('GET', Uri.parse(release.apkUrl));
    req.headers['User-Agent'] = 'AbelNotes-Updater';
    final resp = await _client.send(req).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw io.HttpException(
          'APK download failed (HTTP ${resp.statusCode})');
    }
    final dir = await getTemporaryDirectory();
    final safeTag = release.versionLabel.replaceAll(RegExp(r'[^0-9A-Za-z._-]'), '_');
    final filePath = p.join(dir.path, 'abelnotes_update_$safeTag.apk');
    final file = io.File(filePath);
    final sink = file.openWrite();
    final total = resp.contentLength;
    var received = 0;
    try {
      await for (final chunk in resp.stream) {
        sink.add(chunk);
        received += chunk.length;
        if (total != null && total > 0) {
          onProgress?.call((received / total).clamp(0.0, 1.0));
        } else {
          onProgress?.call(null);
        }
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    return filePath;
  }

  /// Hands [apkPath] to Android's package installer via [channel].
  Future<ApkInstallResult> installApk(String apkPath) async {
    try {
      final res = await channel.invokeMethod<String>('install', {
        'path': apkPath,
      });
      return switch (res) {
        'started' => ApkInstallResult.started,
        'needs_permission' => ApkInstallResult.needsPermission,
        _ => ApkInstallResult.failed,
      };
    } on PlatformException {
      return ApkInstallResult.failed;
    } on MissingPluginException {
      return ApkInstallResult.failed;
    }
  }
}
