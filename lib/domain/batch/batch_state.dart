import 'package:watermark_engine/watermark_engine.dart';

import '../editing/photo_asset.dart';

/// One resumable task, separate from the ordinary photo drafts.
class BatchState {
  BatchState();
  final photos = <PhotoAsset>[];
  final selected = <String>{};
  final histories = <String, EditHistory>{};
  final results = <String, String>{};
  final failureReasons = <String, String>{};
  final pendingContent = <String, Map<String, dynamic>>{};
  String? lastPhoto;
  bool expanded = true;
  EditDocument? defaultDesign;

  void removeSelected() => removePhotos(Set.of(selected));

  void removePhotos(Set<String> ids) {
    photos.removeWhere((p) => ids.contains(p.id));
    for (final id in ids) {
      histories.remove(id);
      pendingContent.remove(id);
      results.remove(id);
      failureReasons.remove(id);
    }
    if (ids.contains(lastPhoto)) lastPhoto = photos.firstOrNull?.id;
    selected.removeAll(ids);
    if (photos.isEmpty) {
      defaultDesign = null;
      expanded = true;
    }
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'items': [
      for (final p in photos)
        {
          'photo': p.toJson(),
          'selected': selected.contains(p.id),
          'history': ?histories[p.id]?.toJson(),
          'content': ?pendingContent[p.id],
          'result': ?results[p.id],
          if (results[p.id] == '失败') 'reason': ?failureReasons[p.id],
        },
    ],
    'lastPhoto': lastPhoto,
    'expanded': expanded,
    'defaultDesign': ?defaultDesign?.toJson(),
  };

  factory BatchState.fromJson(Map data) {
    if (data['version'] != 1) throw const FormatException('未知批量任务版本');
    final loaded = BatchState();
    loaded.lastPhoto = data['lastPhoto'] as String?;
    loaded.expanded = data['expanded'] != false;
    loaded.defaultDesign = data['defaultDesign'] == null
        ? null
        : EditDocument.fromJson(data['defaultDesign']);
    for (final item in data['items'] as List) {
      final photo = PhotoAsset.fromJson(item['photo'] as Map<String, dynamic>);
      if (photo.id.isEmpty || loaded.histories.containsKey(photo.id)) {
        throw const FormatException('无效或重复的批量照片 ID');
      }
      loaded.photos.add(photo);
      if (item['selected'] == true) loaded.selected.add(photo.id);
      loaded.histories[photo.id] = item['history'] == null
          ? EditHistory(
              loaded.defaultDesign ?? const EditDocument(enabled: false),
            )
          : EditHistory.fromJson(item['history']);
      if (item['content'] != null) {
        loaded.pendingContent[photo.id] =
            item['content'] as Map<String, dynamic>;
      }
      if (item['result'] case final String status) {
        loaded.results[photo.id] = status == 'saving' ? '待核对' : status;
        if (status == '失败' && item['reason'] is String) {
          loaded.failureReasons[photo.id] = item['reason'] as String;
        }
      }
    }
    return loaded;
  }

  void restore(BatchState loaded) {
    photos
      ..clear()
      ..addAll(loaded.photos);
    selected
      ..clear()
      ..addAll(loaded.selected);
    histories
      ..clear()
      ..addAll(loaded.histories);
    pendingContent
      ..clear()
      ..addAll(loaded.pendingContent);
    results
      ..clear()
      ..addAll(loaded.results);
    failureReasons
      ..clear()
      ..addAll(loaded.failureReasons);
    expanded = loaded.expanded;
    lastPhoto = loaded.lastPhoto;
    defaultDesign = loaded.defaultDesign;
  }

  void setResult(String id, String status, {String? reason}) {
    results[id] = status;
    if (reason == null) {
      failureReasons.remove(id);
    } else {
      failureReasons[id] = reason;
    }
  }
}

/// Design travels between photos. Manually entered camera data belongs to its original photo.
EditDocument batchDesignForPhoto(
  EditDocument design, [
  EditDocument target = const EditDocument(),
]) {
  const photoOptions = {'exifOverrides', 'locationAddress', 'filterName'};
  return design.copyWith(
    modelOverride: target.modelOverride,
    parametersOverride: target.parametersOverride,
    xiaomiOptions: {
      for (final e in design.xiaomiOptions.entries)
        if (!photoOptions.contains(e.key)) e.key: e.value,
      for (final key in photoOptions)
        if (target.xiaomiOptions.containsKey(key))
          key: target.xiaomiOptions[key],
    },
    staruwPhotoValues:
        design.isStaruw &&
            design.packageId == target.packageId &&
            design.staruwReport['payloadDigest'] ==
                target.staruwReport['payloadDigest']
        ? target.staruwPhotoValues
        : {},
  );
}
