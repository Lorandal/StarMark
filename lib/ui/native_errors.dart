import 'dart:io';

import 'package:flutter/services.dart';

String nativeErrorText(Object error) => error is PlatformException
    ? error.message ?? '系统操作失败'
    : error is FormatException
    ? error.message
    : error.toString();

String batchFailureReason(Object error) {
  final detail = nativeErrorText(error).toLowerCase();
  if (detail.contains('动态水印')) return '动态水印导出失败，请选择静态照片导出后重试';
  final code = error is PlatformException ? error.code : '';
  if (detail.contains('enospc') ||
      detail.contains('no space left') ||
      detail.contains('空间不足') ||
      error is FileSystemException && error.osError?.errorCode == 28) {
    return '存储空间不足，请释放空间后重试';
  }
  if (code == 'permission' ||
      detail.contains('permission denied') ||
      detail.contains('permission denial') ||
      detail.contains('eacces')) {
    return '无法访问照片，请检查照片访问权限后重试';
  }
  if (code == 'memory' || detail.contains('内存不足')) {
    return '可用内存不足，请关闭其他应用后重试';
  }
  if (detail.contains('原始照片不存在') ||
      detail.contains('no such file') ||
      error is FileSystemException && error.osError?.errorCode == 2) {
    return '缺少照片或水印文件，请重新导入后重试';
  }
  if (detail.contains('写入相册') ||
      detail.contains('创建相册文件') ||
      detail.contains('相册保存未完成')) {
    return '相册写入失败，请检查存储空间和相册权限后重试';
  }
  if (detail.contains('hdr')) return '无法完整保留 HDR 数据，请检查原照片';
  if (detail.contains('不支持') || detail.contains('unsupported')) {
    return '当前照片或水印格式不受支持，请检查原照片和水印';
  }
  if (detail.contains('解码失败') ||
      detail.contains('无法读取') ||
      detail.contains('invalid image data')) {
    return '照片或水印文件读取失败，请检查文件能否打开';
  }
  return '导出未完成，请检查照片后重试';
}
