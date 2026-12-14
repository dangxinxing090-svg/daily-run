import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart' show EventChannel, MethodChannel;
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import 'location_types.dart';

/// Android 由原生前台服务采集，iOS 继续使用 Core Location 定位流。
class DeviceLocationSource implements LocationSource {
  static const MethodChannel _channel = MethodChannel('daily_run/location');
  static const EventChannel _events = EventChannel('daily_run/workout_fixes');
  bool get _android => defaultTargetPlatform == TargetPlatform.android;

  @override
  bool get isSimulated => false;

  @override
  Stream<void>? get bufferedFixes =>
      _android ? _events.receiveBroadcastStream().map<void>((_) {}) : null;

  @override
  Future<void> activate() async {
    if (_android) await _channel.invokeMethod<void>('startWorkout');
  }

  @override
  Future<List<TrackFix>> drain() async {
    if (!_android) return const [];
    final batch = await _channel.invokeListMethod<Object?>('drainWorkoutFixes');
    return [
      for (final item in batch ?? const <Object?>[])
        if (item is Map)
          TrackFix(
            lat: (item['lat'] as num).toDouble(),
            lng: (item['lng'] as num).toDouble(),
            ts: DateTime.fromMillisecondsSinceEpoch(item['ts'] as int),
            accuracyMeters: (item['accuracy'] as num).toDouble(),
            speedMps: (item['speed'] as num?)?.toDouble(),
            speedAccuracyMps: (item['speedAccuracy'] as num?)?.toDouble(),
          ),
    ]..sort((a, b) => a.ts.compareTo(b.ts));
  }

  @override
  Future<LocationGate> ensurePermission() async {
    // Android 13+ 前台定位服务的常驻通知需要单独授权；
    // 没授权不应阻止开跑，单次定位仍可作为兜底。
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final status = await Permission.notification.status;
        if (status.isDenied) await Permission.notification.request();
      } catch (_) {}
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    switch (permission) {
      case LocationPermission.denied:
        return LocationGate.permissionDenied;
      case LocationPermission.deniedForever:
        return LocationGate.permissionDeniedForever;
      case LocationPermission.unableToDetermine:
        return LocationGate.unknownError;
      case LocationPermission.whileInUse:
      case LocationPermission.always:
        break;
    }

    // 权限给到了，还要看系统「位置信息」总开关。
    // 这里不能只用 geolocator 的判定：它在 Android 上固定走 Google Play 服务，
    // 国产机型没有 GMS、或 Play 服务被冻结时会误报成「定位已关闭」。
    if (!await _serviceEnabled()) return LocationGate.serviceDisabled;

    // Android 12+ 用户可以只给「大致位置」，此时轨迹会明显漂移，需要单独提示。
    try {
      if (await Geolocator.getLocationAccuracy() ==
          LocationAccuracyStatus.reduced) {
        return LocationGate.approximate;
      }
    } catch (_) {
      // 低版本系统没有这个接口，按精确定位处理。
    }
    return LocationGate.ready;
  }

  /// 系统定位服务是否开启：优先问原生 LocationManager，
  /// 拿不到结果再退回 geolocator，两者都失败时按「未知但不拦截」处理。
  Future<bool> _serviceEnabled() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final native = await _channel.invokeMethod<bool>('isLocationEnabled');
        if (native != null) return native;
      } catch (_) {
        // 通道不可用（未注册、非 Android 或原生报错）时继续走下面的兜底。
      }
    }
    try {
      return await Geolocator.isLocationServiceEnabled();
    } catch (_) {
      // 检查本身失败说明不了服务状态，不能据此拦下用户。
      return true;
    }
  }

  @override
  Future<void> openLocationSettings() async {
    try {
      await Geolocator.openLocationSettings();
    } catch (_) {}
  }

  @override
  Future<void> openAppSettings() async {
    try {
      await Geolocator.openAppSettings();
    } catch (_) {}
  }

  @override
  Stream<TrackFix> start() => Geolocator.getPositionStream(
        locationSettings: AppleSettings(
          accuracy: LocationAccuracy.high,
          activityType: ActivityType.fitness,
          distanceFilter: 3,
          allowBackgroundLocationUpdates: false,
        ),
      ).map(
        (p) => TrackFix(
          lat: p.latitude,
          lng: p.longitude,
          ts: p.timestamp,
          accuracyMeters: p.accuracy,
          speedMps: p.hasSpeed && p.speed >= 0 ? p.speed : null,
          speedAccuracyMps: p.hasSpeedAccuracy ? p.speedAccuracy : null,
        ),
      );

  @override
  Future<void> stop() async {
    if (_android) await _channel.invokeMethod<void>('stopWorkout');
  }

  @override
  Future<TrackFix?> current() async {
    try {
      final p = await Geolocator.getCurrentPosition();
      return TrackFix(
        lat: p.latitude,
        lng: p.longitude,
        ts: p.timestamp,
        accuracyMeters: p.accuracy,
        speedMps: p.hasSpeed && p.speed >= 0 ? p.speed : null,
        speedAccuracyMps: p.hasSpeedAccuracy ? p.speedAccuracy : null,
      );
    } catch (_) {
      return null;
    }
  }
}

LocationSource createLocationSource() => DeviceLocationSource();
