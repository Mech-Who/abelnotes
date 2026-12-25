import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:abelnotes/features/app_update/github_update_notice.dart';
import 'package:abelnotes/features/app_update/github_update_service.dart';
import 'package:abelnotes/l10n/app_localizations.dart';
import 'package:abelnotes/ui/theme/hw_theme.dart';

class _FakeUpdateService extends GithubUpdateService {
  _FakeUpdateService(this.release) : super(repo: 'Mech-Who/abelnotes');

  final GithubReleaseInfo? release;
  int installCalls = 0;

  @override
  Future<GithubReleaseInfo?> checkForUpdate() async => release;

  @override
  Future<String> downloadApk(
    GithubReleaseInfo release, {
    void Function(double? progress)? onProgress,
  }) async {
    onProgress?.call(0.5);
    onProgress?.call(1.0);
    return '/tmp/fake.apk';
  }

  @override
  Future<ApkInstallResult> installApk(String apkPath) async {
    installCalls++;
    return ApkInstallResult.needsPermission;
  }
}

void main() {
  group('GithubUpdateService.isNewerVersion', () {
    test('detects newer semver tags', () {
      expect(GithubUpdateService.isNewerVersion('v0.40.2', '0.40.1', 101), isTrue);
      expect(GithubUpdateService.isNewerVersion('0.41.0', '0.40.1', 101), isTrue);
      expect(GithubUpdateService.isNewerVersion('v1.0.0', '0.40.1', 101), isTrue);
    });

    test('rejects same or older semver tags', () {
      expect(GithubUpdateService.isNewerVersion('v0.40.1', '0.40.1', 101), isFalse);
      expect(GithubUpdateService.isNewerVersion('v0.40.0', '0.40.1', 101), isFalse);
      expect(GithubUpdateService.isNewerVersion('v0.39.9', '0.40.1', 101), isFalse);
    });

    test('compares build number when semver matches', () {
      expect(
        GithubUpdateService.isNewerVersion('v0.40.1+102', '0.40.1', 101),
        isTrue,
      );
      expect(
        GithubUpdateService.isNewerVersion('v0.40.1+101', '0.40.1', 101),
        isFalse,
      );
    });
  });

  group('GithubUpdateService.parseReleaseJson', () {
    test('picks arm64/universal apk and ignores drafts/prereleases', () {
      final draft = GithubUpdateService.parseReleaseJson(
        {
          'tag_name': 'v0.41.0',
          'draft': true,
          'assets': [
            {'name': 'abelnotes-android.apk', 'browser_download_url': 'https://example.com/a.apk'},
          ],
        },
        currentVersion: '0.40.1',
        currentBuildNumber: 101,
      );
      expect(draft, isNull);

      final info = GithubUpdateService.parseReleaseJson(
        {
          'tag_name': 'v0.41.0',
          'draft': false,
          'prerelease': false,
          'assets': [
            {'name': 'abelnotes-windows.zip', 'browser_download_url': 'https://example.com/w.zip'},
            {'name': 'abelnotes-armeabi.apk', 'browser_download_url': 'https://example.com/v7.apk'},
            {'name': 'abelnotes-arm64.apk', 'browser_download_url': 'https://example.com/v8.apk'},
          ],
        },
        currentVersion: '0.40.1',
        currentBuildNumber: 101,
      );
      expect(info, isNotNull);
      expect(info!.versionLabel, '0.41.0');
      expect(info.apkUrl, 'https://example.com/v8.apk');
    });
  });

  testWidgets('GithubUpdateNotice shows update card when newer release exists',
      (tester) async {
    final service = _FakeUpdateService(const GithubReleaseInfo(
      tagName: 'v0.41.0',
      versionLabel: '0.41.0',
      apkUrl: 'https://example.com/abelnotes.apk',
      apkName: 'abelnotes.apk',
    ));

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HwThemeScope(
          palette: hwPaletteFor(HwThemeVariant.paper),
          variant: HwThemeVariant.paper,
          child: GithubUpdateNotice(
            enabled: true,
            service: service,
            child: const Scaffold(body: SizedBox.expand()),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(find.textContaining('v0.41.0'), findsOneWidget);
    expect(find.text('更新'), findsOneWidget);
  });
}
