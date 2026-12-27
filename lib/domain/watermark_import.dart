class WatermarkImportItem {
  final String path, status;
  final String? id, message;
  const WatermarkImportItem(this.path, this.status, {this.id, this.message});
  Map<String, dynamic> toJson() => {
    'path': path,
    'status': status,
    'id': id,
    'message': message,
  };
}

class WatermarkImportProgress {
  final int completed, total;
  final String path;
  const WatermarkImportProgress(this.completed, this.total, this.path);
  Map<String, dynamic> toJson() => {
    'completed': completed,
    'total': total,
    'path': path,
  };
}

class WatermarkImportResult {
  final List<WatermarkImportItem> items;
  final bool cancelled;
  final String? error;
  final List<String> ignored;
  const WatermarkImportResult(
    this.items, {
    this.cancelled = false,
    this.error,
    this.ignored = const [],
  });
  bool get aborted => error != null;
  int get total => items.length;
  List<String> get remaining => [
    for (final item in items)
      if (['cancelled', 'unprocessed'].contains(item.status)) item.path,
  ];
  int get completed => total - remaining.length;
  int _count(String status) => items.where((i) => i.status == status).length;
  int get installed => _count('installed');
  int get skipped => _count('skipped');
  int get failed => _count('failed');
  int get conflicts => _count('conflict');
  Map<String, dynamic> toJson() => {
    'installed': installed,
    'skipped': skipped,
    'failed': failed,
    'conflicts': conflicts,
    'cancelled': cancelled,
    'aborted': aborted,
    'error': error,
    'ignored': ignored,
    'total': total,
    'completed': completed,
    'remaining': remaining,
    'items': [for (final i in items) i.toJson()],
  };
}
