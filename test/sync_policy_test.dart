import 'package:abelnotes/core/sync/sync_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SyncPolicy', () {
    test('defaults match legacy real-time all-notebooks behavior', () {
      const p = SyncPolicy.defaults;
      expect(p.enabled, isTrue);
      expect(p.frequencyMode, SyncFrequencyMode.realtime);
      expect(p.isRealtime, isTrue);
      expect(p.isInterval, isFalse);
      expect(p.isManualOnly, isFalse);
      expect(p.syncOnOpen, isTrue);
      expect(p.syncOnClose, isTrue);
      expect(p.syncOnReconnect, isTrue);
      expect(p.scopeMode, SyncScopeMode.all);
      expect(p.allowsNotebook('nb-1', const {}), isTrue);
    });

    test('disabling sync blocks every notebook regardless of scope', () {
      const p = SyncPolicy(enabled: false, scopeMode: SyncScopeMode.all);
      expect(p.allowsNotebook('nb-1', const {'nb-1': 'f-1'}), isFalse);
      expect(p.isRealtime, isFalse);
      expect(p.isInterval, isFalse);
      expect(p.isManualOnly, isFalse);
    });

    test('folder scope filters by assigned folder and supports unfiled', () {
      const map = {'nb-work': 'f-work', 'nb-home': 'f-home'};
      const onlyWork = SyncPolicy(
        scopeMode: SyncScopeMode.folders,
        scopeFolderIds: {'f-work'},
      );
      expect(onlyWork.allowsNotebook('nb-work', map), isTrue);
      expect(onlyWork.allowsNotebook('nb-home', map), isFalse);
      expect(onlyWork.allowsNotebook('nb-unfiled', map), isFalse);

      const withUnfiled = SyncPolicy(
        scopeMode: SyncScopeMode.folders,
        scopeFolderIds: {SyncPolicy.unfiledFolderId},
      );
      expect(withUnfiled.allowsNotebook('nb-unfiled', map), isTrue);
      expect(withUnfiled.allowsNotebook('nb-work', map), isFalse);
    });

    test('notebook scope filters to explicitly chosen ids', () {
      const p = SyncPolicy(
        scopeMode: SyncScopeMode.notebooks,
        scopeNotebookIds: {'nb-a', 'nb-c'},
      );
      expect(p.allowsNotebook('nb-a', const {}), isTrue);
      expect(p.allowsNotebook('nb-b', const {}), isFalse);
      expect(p.allowsNotebook('nb-c', const {'nb-c': 'f-1'}), isTrue);
    });

    test('interval seconds are clamped and round-trip through json', () {
      final low = SyncPolicy.defaults.copyWith(
        frequencyMode: SyncFrequencyMode.interval,
        intervalSeconds: 0,
      );
      expect(low.clampedIntervalSeconds, SyncPolicy.minIntervalSeconds);

      final high = SyncPolicy.defaults.copyWith(
        frequencyMode: SyncFrequencyMode.interval,
        intervalSeconds: 99999,
      );
      expect(high.clampedIntervalSeconds, SyncPolicy.maxIntervalSeconds);

      const custom = SyncPolicy(
        enabled: true,
        frequencyMode: SyncFrequencyMode.interval,
        intervalSeconds: 7,
        syncOnOpen: true,
        syncOnClose: false,
        syncOnReconnect: true,
        scopeMode: SyncScopeMode.folders,
        scopeFolderIds: {'f-1', SyncPolicy.unfiledFolderId},
        scopeNotebookIds: {'nb-2'},
      );
      final decoded = SyncPolicy.fromJson(custom.toJson());
      expect(decoded, equals(custom));
      expect(decoded.intervalDuration, const Duration(seconds: 7));
    });

    test('fromJson falls back safely on null or corrupt payload', () {
      expect(SyncPolicy.fromJson(null), equals(SyncPolicy.defaults));
      expect(SyncPolicy.fromJson('bad'), equals(SyncPolicy.defaults));
      final partial = SyncPolicy.fromJson({
        'frequency_mode': 'unknown_mode',
        'scope_mode': 'unknown_scope',
        'interval_seconds': -5,
      });
      expect(partial.frequencyMode, SyncFrequencyMode.realtime);
      expect(partial.scopeMode, SyncScopeMode.all);
      expect(partial.clampedIntervalSeconds, SyncPolicy.minIntervalSeconds);
    });
  });
}
