import 'dart:async';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart' show MethodChannel;
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import 'location_types.dart';

/// Android / iOS 真机定位。
/// 运动时启动前台服务并常驻通知，暂停或结束取消订阅后立即停止定位。
/// 不申请 ACCESS_BACKGROUND_LOCATION：前台服务已经能覆盖锁屏记录，
/// 也避免应用市场对后台定位的额外审查。
class DeviceLocationSource implements LocationSource {
  static const MethodChannel _channel = MethodChannel('daily_run/location');

  @override
  bool get isSimulated => false;

  LocationSettings get _settings {
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return AppleSettings(
        accuracy: LocationAccuracy.high,
        activityType: ActivityType.fitness,
        distanceFilter: 3,
        allowBackgroundLocationUpdates: false,
      );
    }
    return AndroidSettings(
      // 国内机型常没有可用的 Google Play 服务，直接走系统 LocationManager 更稳。
      forceLocationManager: true,
      accuracy: LocationAccuracy.high,
      distanceFilter: 3,
      intervalDuration: Duration(seconds: 2),
      foregroundNotificationConfig: ForegroundNotificationConfig(
        notificationTitle: '正在记录运动',
        notificationText: '每日跑步正在记录轨迹，暂停或结束后立即停止',
        enableWakeLock: false,
        setOngoing: true,
      ),
    );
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
  Stream<TrackFix> start() =>
      Geolocator.getPositionStream(locationSettings: _settings).map(
        (p) => TrackFix(
          lat: p.latitude,
          lng: p.longitude,
          ts: p.timestamp,
          accuracyMeters: p.accuracy,
          speedMps: p.hasSpeed && p.speed >= 0 ? p.speed : null,
          speedAccuracyMps: p.hasSpeedAccuracy ? p.speedAccuracy : null,
        ),
      );

  /// geolocator 没有单独的停止接口，取消订阅即停止前台服务。
  @override
  Future<void> stop() async {}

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
