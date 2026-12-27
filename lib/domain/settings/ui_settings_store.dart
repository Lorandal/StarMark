/// Ordered recovery sources, including the last known good configuration.
typedef StoredUiSettings = ({Map<String, dynamic> values, bool fromBackup});

abstract interface class UiSettingsStore {
  Stream<StoredUiSettings> candidates();
  Future<void> save(
    Map<String, dynamic> values, {
    required bool preserveBackup,
  });
}
