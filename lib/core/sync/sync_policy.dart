import 'package:flutter/foundation.dart';

/// How often an open notebook synchronizes with the remote server.
enum SyncFrequencyMode {
  /// Default legacy behavior: push ~1.2s after edits and poll every 2s
  /// (with idle backoff).
  realtime,

  /// Batch edits locally and sync with the server on a fixed user-configured
  /// interval ([SyncPolicy.intervalSeconds]).
  interval,

  /// Never run periodic sync timers; sync only on enabled lifecycle triggers
  /// or explicit user actions.
  manual,
}

/// Which notebooks participate in remote sync on this device.
enum SyncScopeMode {
  /// Sync all notebooks (except those individually marked local-only).
  all,

  /// Sync only notebooks belonging to [SyncPolicy.scopeFolderIds].
  folders,

  /// Sync only notebooks explicitly listed in [SyncPolicy.scopeNotebookIds].
  notebooks,
}

/// Per-device sync controls: global toggle, cadence, lifecycle triggers and
/// notebook scope. Defaults match the historical real-time all-notebooks
/// behavior so existing installations behave identically until changed.
@immutable
class SyncPolicy {
  /// Sentinel folder id representing notebooks that are not assigned to any
  /// folder when [scopeMode] is [SyncScopeMode.folders].
  static const String unfiledFolderId = '__unfiled__';

  static const int minIntervalSeconds = 1;
  static const int maxIntervalSeconds = 3600;
  static const int defaultIntervalSeconds = 8;

  final bool enabled;
  final SyncFrequencyMode frequencyMode;
  final int intervalSeconds;
  final bool syncOnOpen;
  final bool syncOnClose;
  final bool syncOnReconnect;
  final SyncScopeMode scopeMode;
  final Set<String> scopeFolderIds;
  final Set<String> scopeNotebookIds;

  const SyncPolicy({
    this.enabled = true,
    this.frequencyMode = SyncFrequencyMode.realtime,
    this.intervalSeconds = defaultIntervalSeconds,
    this.syncOnOpen = true,
    this.syncOnClose = true,
    this.syncOnReconnect = true,
    this.scopeMode = SyncScopeMode.all,
    this.scopeFolderIds = const {},
    this.scopeNotebookIds = const {},
  });

  static const SyncPolicy defaults = SyncPolicy();

  bool get isRealtime =>
      enabled && frequencyMode == SyncFrequencyMode.realtime;

  bool get isInterval =>
      enabled && frequencyMode == SyncFrequencyMode.interval;

  bool get isManualOnly =>
      enabled && frequencyMode == SyncFrequencyMode.manual;

  int get clampedIntervalSeconds =>
      intervalSeconds.clamp(minIntervalSeconds, maxIntervalSeconds);

  Duration get intervalDuration => Duration(seconds: clampedIntervalSeconds);

  /// Whether [notebookId] is allowed to sync under the current global toggle
  /// and scope rules. Independent from the per-notebook `local_only` DB flag.
  bool allowsNotebook(
    String notebookId,
    Map<String, String> notebookFolderId,
  ) {
    if (!enabled) return false;
    switch (scopeMode) {
      case SyncScopeMode.all:
        return true;
      case SyncScopeMode.folders:
        final folderId = notebookFolderId[notebookId] ?? unfiledFolderId;
        return scopeFolderIds.contains(folderId);
      case SyncScopeMode.notebooks:
        return scopeNotebookIds.contains(notebookId);
    }
  }

  SyncPolicy copyWith({
    bool? enabled,
    SyncFrequencyMode? frequencyMode,
    int? intervalSeconds,
    bool? syncOnOpen,
    bool? syncOnClose,
    bool? syncOnReconnect,
    SyncScopeMode? scopeMode,
    Set<String>? scopeFolderIds,
    Set<String>? scopeNotebookIds,
  }) =>
      SyncPolicy(
        enabled: enabled ?? this.enabled,
        frequencyMode: frequencyMode ?? this.frequencyMode,
        intervalSeconds: intervalSeconds == null
            ? this.intervalSeconds
            : intervalSeconds.clamp(minIntervalSeconds, maxIntervalSeconds),
        syncOnOpen: syncOnOpen ?? this.syncOnOpen,
        syncOnClose: syncOnClose ?? this.syncOnClose,
        syncOnReconnect: syncOnReconnect ?? this.syncOnReconnect,
        scopeMode: scopeMode ?? this.scopeMode,
        scopeFolderIds: scopeFolderIds ?? this.scopeFolderIds,
        scopeNotebookIds: scopeNotebookIds ?? this.scopeNotebookIds,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'frequency_mode': frequencyMode.name,
        'interval_seconds': clampedIntervalSeconds,
        'sync_on_open': syncOnOpen,
        'sync_on_close': syncOnClose,
        'sync_on_reconnect': syncOnReconnect,
        'scope_mode': scopeMode.name,
        'scope_folder_ids': scopeFolderIds.toList(),
        'scope_notebook_ids': scopeNotebookIds.toList(),
      };

  static SyncPolicy fromJson(Object? raw) {
    if (raw is! Map) return SyncPolicy.defaults;
    final map = raw.cast<String, dynamic>();
    final freq = SyncFrequencyMode.values.asNameMap()[map['frequency_mode']] ??
        SyncFrequencyMode.realtime;
    final scope = SyncScopeMode.values.asNameMap()[map['scope_mode']] ??
        SyncScopeMode.all;
    final interval = ((map['interval_seconds'] as num?)?.toInt() ??
            defaultIntervalSeconds)
        .clamp(minIntervalSeconds, maxIntervalSeconds);
    return SyncPolicy(
      enabled: map['enabled'] as bool? ?? true,
      frequencyMode: freq,
      intervalSeconds: interval,
      syncOnOpen: map['sync_on_open'] as bool? ?? true,
      syncOnClose: map['sync_on_close'] as bool? ?? true,
      syncOnReconnect: map['sync_on_reconnect'] as bool? ?? true,
      scopeMode: scope,
      scopeFolderIds: {
        for (final id in map['scope_folder_ids'] as List? ?? const [])
          if (id is String) id,
      },
      scopeNotebookIds: {
        for (final id in map['scope_notebook_ids'] as List? ?? const [])
          if (id is String) id,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncPolicy &&
          enabled == other.enabled &&
          frequencyMode == other.frequencyMode &&
          clampedIntervalSeconds == other.clampedIntervalSeconds &&
          syncOnOpen == other.syncOnOpen &&
          syncOnClose == other.syncOnClose &&
          syncOnReconnect == other.syncOnReconnect &&
          scopeMode == other.scopeMode &&
          setEquals(scopeFolderIds, other.scopeFolderIds) &&
          setEquals(scopeNotebookIds, other.scopeNotebookIds);

  @override
  int get hashCode => Object.hash(
        enabled,
        frequencyMode,
        clampedIntervalSeconds,
        syncOnOpen,
        syncOnClose,
        syncOnReconnect,
        scopeMode,
        Object.hashAllUnordered(scopeFolderIds),
        Object.hashAllUnordered(scopeNotebookIds),
      );
}
