import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:abelnotes/config/app_config.dart';
import 'package:abelnotes/core/platform/io.dart' as io;
import 'package:abelnotes/features/app_update/github_update_service.dart';
import 'package:abelnotes/features/app_update/update_card.dart';
import 'package:abelnotes/l10n/app_localizations.dart';

enum _UpdatePhase {
  idle,
  available,
  downloading,
  needsPermission,
  failed,
}

/// Checks GitHub Releases on direct Android builds and shows a paper card at
/// the bottom of the home screen when a newer APK is available.
class GithubUpdateNotice extends StatefulWidget {
  const GithubUpdateNotice({
    super.key,
    this.enabled,
    this.service,
    required this.child,
  });

  /// Defaults to direct Android builds (disabled on Play/FOSS/non-Android).
  final bool? enabled;
  final GithubUpdateService? service;
  final Widget child;

  @override
  State<GithubUpdateNotice> createState() => _GithubUpdateNoticeState();
}

class _GithubUpdateNoticeState extends State<GithubUpdateNotice>
    with WidgetsBindingObserver {
  static const _checkInterval = Duration(hours: 1);

  late final bool _enabled = widget.enabled ??
      (!kIsWeb &&
          io.Platform.isAndroid &&
          !AppConfig.isPlayBuild &&
          !AppConfig.isFossBuild &&
          AppConfig.githubUpdateRepo.isNotEmpty);

  late final GithubUpdateService _service =
      widget.service ?? GithubUpdateService();
  late final bool _ownsService = widget.service == null;

  _UpdatePhase _phase = _UpdatePhase.idle;
  GithubReleaseInfo? _release;
  String? _downloadedPath;
  double? _progress;
  bool _dismissed = false;
  bool _checking = false;
  DateTime? _lastCheck;
  Timer? _initialTimer;

  @override
  void initState() {
    super.initState();
    if (!_enabled) return;
    WidgetsBinding.instance.addObserver(this);
    _initialTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) unawaited(_check());
    });
  }

  @override
  void dispose() {
    _initialTimer?.cancel();
    if (_enabled) WidgetsBinding.instance.removeObserver(this);
    if (_ownsService) _service.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !_enabled) return;
    final last = _lastCheck;
    if (last == null || DateTime.now().difference(last) >= _checkInterval) {
      unawaited(_check());
    }
  }

  Future<void> _check() async {
    if (_checking || _phase == _UpdatePhase.downloading) return;
    _checking = true;
    _lastCheck = DateTime.now();
    try {
      final info = await _service.checkForUpdate();
      if (!mounted || info == null) return;
      if (_release?.tagName == info.tagName && _phase != _UpdatePhase.idle) {
        return;
      }
      setState(() {
        _release = info;
        _downloadedPath = null;
        _dismissed = false;
        _phase = _UpdatePhase.available;
      });
    } catch (_) {
      // Offline or rate-limited: stay quiet until next launch/resume.
    } finally {
      _checking = false;
    }
  }

  Future<void> _startUpdate() async {
    final release = _release;
    if (release == null || _phase == _UpdatePhase.downloading) return;
    try {
      var apkPath = _downloadedPath;
      if (apkPath == null || !await io.File(apkPath).exists()) {
        setState(() {
          _phase = _UpdatePhase.downloading;
          _progress = 0.0;
        });
        apkPath = await _service.downloadApk(
          release,
          onProgress: (p) {
            if (!mounted) return;
            setState(() => _progress = p);
          },
        );
        if (!mounted) return;
        _downloadedPath = apkPath;
      }
      final result = await _service.installApk(apkPath);
      if (!mounted) return;
      switch (result) {
        case ApkInstallResult.started:
          setState(() => _phase = _UpdatePhase.available);
        case ApkInstallResult.needsPermission:
          setState(() => _phase = _UpdatePhase.needsPermission);
        case ApkInstallResult.failed:
          setState(() => _phase = _UpdatePhase.failed);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _phase = _UpdatePhase.failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isZh = Localizations.localeOf(context).languageCode == 'zh';
    final phase = _dismissed ? _UpdatePhase.idle : _phase;
    void dismiss() => setState(() => _dismissed = true);
    final version = _release?.versionLabel ?? '';

    UpdateCard? card;
    switch (phase) {
      case _UpdatePhase.idle:
        card = null;
      case _UpdatePhase.available:
        card = UpdateCard(
          text: version.isEmpty
              ? l10n.updateNoticeReady
              : (isZh
                  ? 'AbelNotes v$version 有新版本可用。'
                  : 'AbelNotes v$version is ready.'),
          secondary: UpdateAction(l10n.updateNoticeLater, dismiss),
          primary: UpdateAction(l10n.updateGateButton, () {
            unawaited(_startUpdate());
          }),
        );
      case _UpdatePhase.downloading:
        final pct = _progress != null
            ? ' ${(_progress! * 100).round()}%'
            : '';
        card = UpdateCard(
          text: isZh
              ? '正在下载 AbelNotes v$version…$pct'
              : 'Downloading AbelNotes v$version…$pct',
          writing: true,
        );
      case _UpdatePhase.needsPermission:
        card = UpdateCard(
          text: isZh
              ? '请在系统设置中允许安装未知应用，然后再次点击更新。'
              : 'Allow installing unknown apps in Settings, then tap Update again.',
          secondary: UpdateAction(l10n.updateNoticeLater, dismiss),
          primary: UpdateAction(l10n.updateGateButton, () {
            unawaited(_startUpdate());
          }),
        );
      case _UpdatePhase.failed:
        card = UpdateCard(
          text: isZh
              ? '更新下载或安装失败，请检查网络后重试。'
              : 'The update failed. Check your connection and try again.',
          line: false,
          secondary: UpdateAction(l10n.updateNoticeLater, dismiss),
          primary: UpdateAction(l10n.updateGateButton, () {
            unawaited(_startUpdate());
          }),
        );
    }

    return UpdateCardHost(
      card: card,
      child: widget.child,
    );
  }
}
