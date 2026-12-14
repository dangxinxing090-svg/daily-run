import 'dart:async';

/// 一次定位结果，坐标保持平台原样，落地到国内地图时再转 GCJ-02。
class TrackFix {
  final double lat;
  final double lng;
  final DateTime ts;
  final double accuracyMeters;
  final double? speedMps;
  final double? speedAccuracyMps;

  /// 只有接入真实心率设备或健康平台时才有值，当前定位源不提供心率。
  final int? heartRateBpm;

  const TrackFix({
    required this.lat,
    required this.lng,
    required this.ts,
    required this.accuracyMeters,
    this.speedMps,
    this.speedAccuracyMps,
    this.heartRateBpm,
  });
}

/// 开跑前的定位检查结果。
/// 以前只有一个布尔值，四种完全不同的原因都被报成「需要定位权限」，
/// 用户看到权限已授予时就无从下手，所以拆开。
enum LocationGate {
  /// 权限与系统定位开关都正常，可以记录轨迹。
  ready,

  /// 能用，但系统只给了「大致位置」（Android 12+），轨迹会明显漂移。
  approximate,

  /// 本次拒绝，还能再次弹窗申请。
  permissionDenied,

  /// 被永久拒绝，只能去系统设置里手动打开。
  permissionDeniedForever,

  /// 系统「位置信息」总开关关着，或者机型把定位能力关掉了。
  serviceDisabled,

  /// 检查过程本身出错，原因未知。
  unknownError,
}

abstract class LocationSource {
  /// 预览与 Web 用模拟数据，真机用设备定位。
  bool get isSimulated;

  Future<LocationGate> ensurePermission();

  /// 跳到系统「位置信息」设置，用于总开关关着的情况。
  Future<void> openLocationSettings();

  /// 跳到本应用的系统设置页，用于权限被永久拒绝的情况。
  Future<void> openAppSettings();

  /// Android buffers fixes in its foreground service. The stream signals a
  /// buffer change, while the caller drains and processes batches in order.
  Stream<void>? get bufferedFixes;

  Future<void> activate();
  Future<List<TrackFix>> drain();

  Stream<TrackFix> start();

  Future<void> stop();

  Future<TrackFix?> current();
}

/// Web 预览与桌面预览用的模拟源。点由 AppShell 的定时器生成，
/// 保持原有闭环演示的行为不变。
class SimulatedLocationSource implements LocationSource {
  @override
  bool get isSimulated => true;

  @override
  Future<LocationGate> ensurePermission() async => LocationGate.ready;

  @override
  Future<void> openLocationSettings() async {}

  @override
  Future<void> openAppSettings() async {}

  @override
  Stream<void>? get bufferedFixes => null;

  @override
  Future<void> activate() async {}

  @override
  Future<List<TrackFix>> drain() async => const [];

  @override
  Stream<TrackFix> start() => Stream<TrackFix>.empty();

  @override
  Future<void> stop() async {}

  @override
  Future<TrackFix?> current() async => null;
}
