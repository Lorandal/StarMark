/// Wire names and response types for the Android service dispatcher.
/// Arguments are built by the feature adapters. Keep the wire format stable.
final class NativeOperation<T> {
  const NativeOperation._(this.name);
  final String name;

  static const directory = NativeOperation<String>._('directory');
  static const storageAvailableBytes = NativeOperation<int>._(
    'storage.availableBytes',
  );
  static const pickPhotos = NativeOperation<List>._('pickPhotos');
  static const pickRegionImage = NativeOperation<Map>._('pickRegionImage');
  static const pickFont = NativeOperation<Map>._('pickFont');
  static const fonts = NativeOperation<List>._('fonts');
  static const fontStatus = NativeOperation<Map>._('fonts.status');
  static const prepareFont = NativeOperation<Map>._('prepareFont');
  static const pickZip = NativeOperation<String>._('pickZip');
  static const saveZip = NativeOperation<String>._('saveZip');
  static const releasePickedZip = NativeOperation<bool>._('releasePickedZip');
  static const shareNext = NativeOperation<Map>._('share.next');
  static const shareFinish = NativeOperation<void>._('share.finish');
  static const shareRead = NativeOperation<Map>._('share.read');
  static const photoFeatures = NativeOperation<Map>._('photo.features');
  static const photoMetadata = NativeOperation<Map>._('photo.metadata');
  static const photoExportSizeProbe = NativeOperation<Map>._(
    'photo.exportSizeProbe',
  );
  static const saveJpeg = NativeOperation<Map>._('saveJpeg');
  static const dateLunar = NativeOperation<Map>._('date.lunar');
  static const blur = NativeOperation<String>._('blur');
  static const xiaomiBlur = NativeOperation<String>._('xiaomi.blur');
  static const xiaomiGlass = NativeOperation<String>._('xiaomi.glass');
  static const motionOpen = NativeOperation<Map>._('motion.open');
  static const motionControl = NativeOperation<int>._('motion.control');
  static const motionPosition = NativeOperation<int>._('motion.position');
  static const motionClose = NativeOperation<void>._('motion.close');
  static const appUpdateInfo = NativeOperation<Map>._('app.updateInfo');
  static const appOpenUpdate = NativeOperation<void>._('app.openUpdate');
  static const capabilities = NativeOperation<Map>._('capabilities');
  // The attachment shape depends on the requested import target.
  static const shareReadArchive = NativeOperation<String>._('share.read');
}
