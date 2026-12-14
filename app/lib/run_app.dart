import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import 'data/backup_service.dart';
import 'data/persistence_store.dart';
import 'domain/kilometer_progress.dart';
import 'domain/models.dart';
import 'domain/repository.dart';
import 'domain/tracking.dart';
import 'platform/gallery.dart';
import 'platform/location_source.dart';
import 'platform/workout_feedback.dart';
import 'theme.dart';
import 'widgets/daily_icon.dart';
import 'widgets/run_share_card.dart';
import 'widgets/runner_glyph.dart';
import 'ui/motion.dart';
import 'widgets/terrain.dart';

Color _c(int v) => Color(v);

const _activityLabel = '运动';
const List<String> _weekCn = ['一', '二', '三', '四', '五', '六', '日'];

String _clock(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String _paceLabel(double secPerKm) {
  if (secPerKm <= 0) return '--\'--"';
  final s = secPerKm.round();
  return '${s ~/ 60}\'${(s % 60).toString().padLeft(2, '0')}"';
}

String _dateCn(DateTime d) => '${d.month}月${d.day}日 周${_weekCn[d.weekday - 1]}';

int _daysInMonth(DateTime d) => DateTime(d.year, d.month + 1, 0).day;

void runAppMain() => runApp(const RunApp());

class RunApp extends StatelessWidget {
  const RunApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '每日跑步',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.light,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: _c(AppPalette.sand2),
        colorScheme: ColorScheme.light(primary: _c(AppPalette.accent)),
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
      ),
      home: const AppShell(),
    );
  }
}

class AppShell extends StatefulWidget {
  final GallerySaver? gallery;

  const AppShell({super.key, this.gallery});

  @override
  State<AppShell> createState() => _AppShellState();
}

enum _RunLocationStatus { acquiring, ready, weak }

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  static const _reminderPreference = 'workout_kilometer_reminder';
  final PersistentRepository _repo =
      PersistentRepository(createPersistenceStore());
  late final GallerySaver _gallery = widget.gallery ?? createGallerySaver();
  late final DataBackupService _backup;
  final LocationSource _location = createLocationSource();
  late final Stream<void>? _bufferedFixes = _location.bufferedFixes;
  StreamSubscription<TrackFix>? _fixSub;
  StreamSubscription<void>? _bufferSub;
  Future<void>? _readingBuffer;
  DateTime? _captureCutoff;
  bool _changingCapture = false;
  WorkoutReminder _reminder = WorkoutReminder.bell;
  KilometerProgress _kilometers = KilometerProgress();
  Future<void> _reminderQueue = Future<void>.value();

  final DateTime _today = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    DateTime.now().day,
  );

  bool _ready = false;
  late Plan _plan;
  TrackingManager? _tracker;
  Timer? _timer;
  Duration _elapsed = Duration.zero;
  double _pace = 0;
  double? _speedKmh;
  int _heartRate = 0;
  DateTime? _lastFixAt;
  _RunLocationStatus _locationStatus = _RunLocationStatus.acquiring;
  bool _checkingLocation = false;
  int _tick = 0;
  DateTime _simulated = DateTime.now().subtract(const Duration(minutes: 31));
  WorkoutSession? _finished;
  bool _paused = false;
  bool _starting = false;
  bool _savingImage = false;
  int _tab = 0;
  String? _deletingId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _backup = DataBackupService(_repo);
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      await _repo.init();
    } catch (_) {
      // 存储不可用时退回内存，界面仍可操作，只是不跨重启。
    }
    // 系统备份先恢复内部库；这里再检查公共目录里的人工保险。
    await _backup.initialize();
    final hadDataAtLaunch = _repo.plans.isNotEmpty ||
        _repo.sessions.isNotEmpty ||
        _repo.checkIns.isNotEmpty;
    await SoundService.instance.init();
    await _migrateOnce();
    try {
      _reminder = WorkoutReminder.fromPreference(
          await _repo.readMeta(_reminderPreference));
    } catch (_) {
      // 缓存不可用时继续使用默认提醒。
    }
    _plan = _repo.planFor(_today) ??
        Plan(
          id: 'p-${_today.year}${_today.month}${_today.day}',
          date: _today,
          startMinutes: 0,
          type: '自由跑',
          targetMeters: 3000,
          reminderOffsetMinutes: 0,
        );
    if (_repo.planFor(_today) == null) await _repo.savePlan(_plan);
    // 冷启动原本就是空库时不写备份：Android 11+ 可能读不到旧文件，
    // 此刻哪怕只创建了默认计划，也不能覆盖掉用户真正需要的那一份。
    if (hadDataAtLaunch) await _persistBackup();
    if (!mounted) return;
    setState(() => _ready = true);
  }

  Future<bool> _persistBackup() async => _backup.save();

  /// 旧版本会写入两条示例跑步、写死 5 公里目标与 19:30 的开跑时间。
  /// 这里只收敛一次：示例数据清掉，计划里的时间字段归零，目标归一。
  Future<void> _migrateOnce() async {
    try {
      if (await _repo.readMeta('data_version') == '3') return;
      await _repo.purgeDemoData();
      for (final plan in List<Plan>.from(_repo.plans)) {
        final target =
            (plan.targetMeters - 5000).abs() < 1 ? 3000.0 : plan.targetMeters;
        await _repo.savePlan(plan.copyWith(
          targetMeters: target,
          startMinutes: 0,
          type: '自由跑',
        ));
      }
      await _repo.writeMeta('data_version', '3');
      await _persistBackup();
    } catch (_) {
      // 迁移失败不影响启动，下次再试。
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 系统开启「减少动态效果」时，所有时长归零、循环动效停掉。
    AppMotion.reduce = MediaQuery.disableAnimationsOf(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _bufferedFixes != null &&
        !_changingCapture) {
      final tracker = _tracker;
      if (tracker?.status == SessionStatus.recording) {
        unawaited(_readBufferedFixes(tracker!));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _fixSub?.cancel();
    _bufferSub?.cancel();
    unawaited(_location.stop().catchError((Object _) {}));
    super.dispose();
  }

  double get _todayKm => _repo.sessions.onDay(_today).distanceMeters / 1000;

  double get _monthKm => _repo.sessions.inMonth(_today).distanceMeters / 1000;

  int get _monthRuns => _repo.sessions.inMonth(_today).length;

  double get _totalKm => _repo.sessions.distanceMeters / 1000;

  void _addSimulatedPoint() {
    _tick++;
    final ts = _simulated.add(const Duration(seconds: 60));
    _applyFix(TrackFix(
      lat: 39.9 + _tick * 0.0018,
      lng: 116.3 + math.sin(_tick * 0.55) * 0.0016,
      ts: ts,
      accuracyMeters: 6,
    ));
    _simulated = ts;
  }

  DateTime get _trackerNow =>
      _location.isSimulated ? _simulated : DateTime.now();

  bool get _hasFreshFix {
    final last = _lastFixAt;
    return last != null && DateTime.now().difference(last).inSeconds < 3;
  }

  void _applyFix(TrackFix fix) {
    if (_tracker?.status != SessionStatus.recording ||
        (_captureCutoff?.isBefore(fix.ts) ?? false)) {
      return;
    }
    final accepted = _tracker!.addPoint(
      lat: fix.lat,
      lng: fix.lng,
      ts: fix.ts,
      accuracyMeters: fix.accuracyMeters,
      speedMps: fix.speedMps,
      speedAccuracyMps: fix.speedAccuracyMps,
      heartRateBpm: fix.heartRateBpm,
    );
    if (!accepted) {
      if (!_hasFreshFix) _locationStatus = _RunLocationStatus.weak;
      return;
    }
    if (_location.isSimulated) _simulated = fix.ts;
    _lastFixAt = DateTime.now();
    _locationStatus = _RunLocationStatus.ready;
    final speed = fix.speedMps;
    final mps = speed != null &&
            speed >= 0 &&
            speed <= TrackingManager.maxPlausibleSpeedMps
        ? speed
        : _tracker!.confirmedSpeedMps;
    _speedKmh = mps == null ? null : mps * 3.6;
    if (fix.heartRateBpm != null) _heartRate = fix.heartRateBpm!;
    _elapsed = _tracker!.elapsed(_trackerNow);
    _pace = _tracker!.currentPaceSecPerKm();
    _checkKilometers(_tracker!);
  }

  void _checkKilometers(TrackingManager tracker) {
    final crossed = _kilometers.advance(tracker.distanceMeters);
    final mode = _reminder;
    if (mode == WorkoutReminder.off || crossed.isEmpty) return;
    final splits =
        mode == WorkoutReminder.voice ? tracker.completedKilometers : null;
    for (final kilometer in crossed) {
      final splitSeconds = splits != null && kilometer <= splits.length
          ? splits[kilometer - 1].seconds
          : null;
      _reminderQueue = _reminderQueue.then((_) async {
        if (mounted && identical(tracker, _tracker)) {
          await WorkoutFeedback.play(mode, kilometer,
              splitSeconds: splitSeconds);
        }
      });
    }
  }

  Future<void> _readBufferedFixes(TrackingManager tracker) =>
      _readingBuffer ??= _applyBufferedFixes(tracker).whenComplete(() {
        _readingBuffer = null;
      });

  Future<void> _applyBufferedFixes(TrackingManager tracker) async {
    try {
      final batch = await _location.drain();
      if (!mounted || !identical(tracker, _tracker) || batch.isEmpty) return;
      setState(() {
        for (final fix in batch) {
          _applyFix(fix);
        }
      });
    } catch (_) {
      if (mounted && identical(tracker, _tracker) && !_hasFreshFix) {
        setState(() => _locationStatus = _RunLocationStatus.weak);
      }
    }
  }

  Future<void> _stopCapture(TrackingManager tracker, DateTime cutoff) async {
    _captureCutoff = cutoff;
    _timer?.cancel();
    await _fixSub?.cancel();
    await _bufferSub?.cancel();
    _fixSub = null;
    _bufferSub = null;
    try {
      await _location.stop();
    } catch (_) {
      // 已到达 Flutter 的点仍可保存，随后尽量收齐原生缓冲。
    }
    await _readingBuffer;
    if (_bufferedFixes != null) await _readBufferedFixes(tracker);
    _captureCutoff = null;
  }

  /// 定位流没有按时给点时，用单次定位兜底，避免真机上只有时间在走。
  Future<void> _probeLocation() async {
    final tracker = _tracker;
    if (tracker == null || _finished != null || _paused || _checkingLocation) {
      return;
    }
    _checkingLocation = true;
    final fix = await _location.current();
    _checkingLocation = false;
    if (!mounted ||
        !identical(_tracker, tracker) ||
        _finished != null ||
        _paused) {
      return;
    }
    if (fix == null) {
      if (!_hasFreshFix) {
        setState(() => _locationStatus = _RunLocationStatus.weak);
      }
      return;
    }
    setState(() => _applyFix(fix));
  }

  void _attachStreams() {
    _timer?.cancel();
    _fixSub?.cancel();
    _bufferSub?.cancel();
    if (_location.isSimulated) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _tracker == null) return;
        setState(() {
          _addSimulatedPoint();
          _elapsed = _tracker!.elapsed(_trackerNow);
          _pace = _tracker!.currentPaceSecPerKm();
        });
      });
    } else {
      final tracker = _tracker!;
      final buffered = _bufferedFixes;
      if (buffered != null) {
        _bufferSub = buffered.listen((_) {
          if (mounted && !_changingCapture && identical(tracker, _tracker)) {
            unawaited(_readBufferedFixes(tracker));
          }
        }, onError: (Object _) {
          if (mounted && identical(tracker, _tracker) && !_hasFreshFix) {
            setState(() => _locationStatus = _RunLocationStatus.weak);
          }
        });
        unawaited(_readBufferedFixes(tracker));
      } else {
        _fixSub = _location.start().listen(
          (fix) {
            if (!mounted || _finished != null) return;
            setState(() => _applyFix(fix));
          },
          onError: (Object error) {
            if (!mounted || _paused || _finished != null || _hasFreshFix) {
              return;
            }
            setState(() => _locationStatus = _RunLocationStatus.weak);
          },
        );
      }
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _tracker == null) return;
        final fresh = _hasFreshFix;
        final last = _lastFixAt;
        final stale =
            last != null && DateTime.now().difference(last).inSeconds >= 8;
        setState(() {
          _elapsed = _tracker!.elapsed(_trackerNow);
          if (stale && _locationStatus == _RunLocationStatus.ready) {
            _locationStatus = _RunLocationStatus.weak;
          }
        });
        if (!fresh) {
          if (buffered != null) {
            unawaited(_readBufferedFixes(tracker));
          } else {
            unawaited(_probeLocation());
          }
        }
      });
    }
  }

  Future<void> _start() async {
    if (_starting || (_tracker != null && _finished == null)) return;
    setState(() => _starting = true);
    Haptics.light();
    final feedback = Future<void>.delayed(AppMotion.startFeedback);

    LocationGate gate;
    try {
      gate = await _location.ensurePermission();
    } catch (_) {
      gate = LocationGate.unknownError;
    }
    if (!mounted) return;

    if (gate == LocationGate.ready || gate == LocationGate.approximate) {
      final started = await _beginTracking(feedback);
      if (!mounted || !started) return;
      if (gate == LocationGate.approximate) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
            '系统只允许了大致位置，这次轨迹会偏粗',
            style: TextStyle(fontSize: 14),
          ),
        ));
      }
      return;
    }

    setState(() => _starting = false);
    await _explainLocation(gate);
  }

  /// 开不了跑时说清到底是哪一环卡住，并给一条能直接走通的路。
  /// 以前四种原因共用一句「需要定位权限」，用户看到权限已授予就无从下手。
  Future<void> _explainLocation(LocationGate gate) async {
    final (String title, String body, String? action) = switch (gate) {
      LocationGate.serviceDisabled => (
          '系统定位开关没打开',
          '每日跑步的定位权限是允许的，但手机的「位置信息」总开关关着，拿不到轨迹。'
              '在下拉控制中心或设置里打开它，回来再点一次开始跑步。',
          '去打开',
        ),
      LocationGate.permissionDeniedForever => (
          '定位权限被拒绝',
          '系统里每日跑步的定位权限是禁止状态，需要手动改成「仅在使用中允许」，'
              '并确认「使用精确位置」是开着的。',
          '去设置',
        ),
      LocationGate.permissionDenied => (
          '需要定位权限',
          '没有定位权限就没法记录轨迹。下次弹窗里请选择允许。',
          null,
        ),
      _ => (
          '暂时读不到定位状态',
          '系统没有返回定位状态。请确认位置信息开关已打开，再点一次开始跑步。',
          '去检查',
        ),
    };

    final go = await showAppDialog<bool>(
          context,
          (_) => _LocationDialog(
            title: title,
            body: body,
            actionLabel: action,
          ),
        ) ??
        false;
    if (!go || !mounted) return;
    Haptics.light();
    if (gate == LocationGate.permissionDeniedForever) {
      await _location.openAppSettings();
    } else {
      await _location.openLocationSettings();
    }
  }

  Future<bool> _activateCapture() async {
    try {
      await _location.activate().timeout(const Duration(seconds: 5));
      if (mounted) return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('定位记录未能启动，请确认定位已开启后重试'),
        ));
      }
    }
    try {
      await _location.stop();
    } catch (_) {}
    return false;
  }

  Future<bool> _beginTracking(Future<void> feedback) async {
    if (_location.isSimulated) {
      _simulated = DateTime.now().subtract(const Duration(minutes: 31));
    }
    final tracker = TrackingManager(
      sessionId: 's-${DateTime.now().millisecondsSinceEpoch}',
      planId: _plan.id,
      maxFixGap: _location.isSimulated
          ? const Duration(minutes: 2)
          : TrackingManager.fixGap,
    );
    tracker.start(_trackerNow);
    if (!await _activateCapture()) {
      if (mounted) setState(() => _starting = false);
      return false;
    }
    await feedback;
    if (!mounted) return false;
    _tracker = tracker;
    _kilometers = KilometerProgress();
    _finished = null;
    _paused = false;
    _heartRate = 0;
    _tick = 0;
    _speedKmh = null;
    _lastFixAt = null;
    _locationStatus = _RunLocationStatus.acquiring;
    if (_location.isSimulated) {
      _addSimulatedPoint();
    }
    _attachStreams();
    if (!_location.isSimulated && _bufferedFixes == null) _probeLocation();
    setState(() {
      _elapsed = Duration.zero;
      _pace = 0;
      _starting = false;
    });
    return true;
  }

  Future<void> _togglePause() async {
    final tracker = _tracker;
    if (tracker == null ||
        tracker.status == SessionStatus.finished ||
        _changingCapture) {
      return;
    }
    _changingCapture = true;
    Haptics.light();
    SoundService.instance.play(AppSound.tap, volume: 0.7);
    final now = _trackerNow;
    if (_paused) {
      final activated = await _activateCapture();
      _changingCapture = false;
      if (!mounted || !activated) return;
      tracker.resume(now);
      setState(() {
        _paused = false;
        _pace = 0;
        _speedKmh = null;
        if (!_location.isSimulated) {
          _locationStatus = _RunLocationStatus.acquiring;
        }
      });
      _attachStreams();
    } else {
      await _stopCapture(tracker, now);
      _changingCapture = false;
      if (!mounted) return;
      tracker.pause(now);
      _checkKilometers(tracker);
      _lastFixAt = null;
      setState(() {
        _paused = true;
        _elapsed = tracker.elapsed(now);
      });
    }
  }

  Future<void> _finish() async {
    final tracker = _tracker;
    if (tracker == null ||
        tracker.status == SessionStatus.finished ||
        _changingCapture) {
      return;
    }
    _changingCapture = true;
    final buttonFeedback = Future<void>.delayed(AppMotion.actionFeedback);
    var end = _trackerNow;
    await _stopCapture(tracker, end);
    if (!mounted) return;
    if (_location.isSimulated) {
      if (_paused) {
        tracker.resume(_trackerNow);
        _paused = false;
      }
      while (tracker.distanceMeters < 5210) {
        _addSimulatedPoint();
      }
      _simulated = _simulated.add(const Duration(seconds: 24));
      end = _trackerNow;
    }
    final session = tracker.finish(end);
    _checkKilometers(tracker);
    _changingCapture = false;
    setState(() => _elapsed = session.elapsed);
    await _repo.saveSession(session);
    await _persistBackup();
    await buttonFeedback;
    if (!mounted) return;
    Haptics.heavy();
    SoundService.instance.play(AppSound.finish);
    setState(() {
      _finished = session;
      _elapsed = session.elapsed;
      _pace = session.averagePaceSecPerKm;
    });
  }

  Future<void> _showWorkoutSettings() async {
    final mode = await showAppDialog<WorkoutReminder>(
        context, (_) => _WorkoutSettings(initial: _reminder),
        fromBottom: true);
    if (mode == null || !mounted || mode == _reminder) return;
    try {
      await _repo.writeMeta(_reminderPreference, mode.name);
      if (mounted) setState(() => _reminder = mode);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('设置保存失败，请重试'),
      ));
    }
  }

  Future<void> _deleteSession(BuildContext context, WorkoutSession s) async {
    final ok = await showAppDialog<bool>(
          context,
          (_) => const _ConfirmDialog(
            title: '删除这条记录',
            body: '这次跑步的轨迹和数据会一起删掉，不能恢复。',
            confirmLabel: '删除',
          ),
        ) ??
        false;
    if (!ok) return;
    Haptics.medium();
    SoundService.instance.play(AppSound.tap, volume: 0.8);
    setState(() => _deletingId = s.id);
    await Future<void>.delayed(AppMotion.base);
    await _repo.deleteSession(s.id);
    await _persistBackup();
    if (!mounted) return;
    setState(() => _deletingId = null);
  }

  Future<void> _editTarget(BuildContext context) async {
    final km = await showAppDialog<double>(
      context,
      (_) => _TargetDialog(initialKm: _plan.targetMeters / 1000),
      fromBottom: true,
    );
    if (km == null) return;
    final updated = _plan.copyWith(targetMeters: km * 1000);
    Haptics.select();
    SoundService.instance.play(AppSound.tap, volume: 0.6);
    await _repo.savePlan(updated);
    await _persistBackup();
    if (!mounted) return;
    setState(() => _plan = updated);
  }

  Future<void> _showBackupMenu(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final action = await showAppDialog<String>(
      context,
      (_) => _BackupMenu(lastSavedAt: _backup.lastSavedAt),
    );
    if (action == null || !mounted) return;
    if (action == 'restore') {
      final ok = await _backup.restorePicked();
      if (!mounted) return;
      if (ok) {
        await _migrateOnce();
        await _persistBackup();
        setState(() {});
      }
      messenger.showSnackBar(SnackBar(
        content: Text(ok ? '已从备份文件恢复数据' : '没有读到可用的备份文件',
            style: const TextStyle(fontSize: 14)),
      ));
    } else if (action == 'save') {
      final ok = await _persistBackup();
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(
        content: Text(ok ? '备份已写入下载目录' : '备份写入失败',
            style: const TextStyle(fontSize: 14)),
      ));
    }
  }

  void _showResult(BuildContext context) {
    final s = _finished;
    if (s == null) return;
    showAppDialog<void>(
      context,
      (dialogContext) => _ResultDialog(
        session: s,
        onSave: () {
          Navigator.pop(dialogContext);
          _saveRecordImage(s);
        },
      ),
    );
  }

  Future<void> _saveRecordImage(WorkoutSession session) async {
    if (_savingImage) return;
    setState(() => _savingImage = true);
    final date = session.startTime;
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    var saved = false;
    String message;
    try {
      final history = _repo.sessions;
      final monthSessions = history.inMonth(date);
      final targetMeters = _repo.planFor(date)?.targetMeters ?? 0;
      final now = DateTime.now();
      final isCurrentMonth = date.year == now.year && date.month == now.month;
      final bytes = await renderShareCardPng(
        session,
        dateLabel: _dateCn(date),
        summary: (
          goalReached: targetMeters > 0 &&
              history.onDay(date).distanceMeters >= targetMeters,
          monthLabel: isCurrentMonth ? '本月累计' : '${date.month} 月累计',
          monthRuns: monthSessions.length,
          monthMeters: monthSessions.distanceMeters,
        ),
      );
      saved =
          await _gallery.savePng(bytes, 'daily-run-${date.year}$month$day.png');
      message = saved
          ? '已保存到手机相册'
          : kIsWeb
              ? '请在手机 App 中保存到相册'
              : '保存失败，请重试';
    } catch (_) {
      message = '保存失败，请重试';
    }
    if (!mounted) return;
    setState(() => _savingImage = false);
    if (saved && _finished?.id == session.id) _returnToRecords();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _showSession(BuildContext context, WorkoutSession s) {
    showAppDialog<void>(
      context,
      (dialogContext) => _SessionDialog(
        session: s,
        onSave: () {
          Navigator.pop(dialogContext);
          _saveRecordImage(s);
        },
        onDelete: () {
          Navigator.pop(dialogContext);
          _deleteSession(context, s);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Scaffold(body: _BootLoader());
    }
    final result = _finished;
    final tracker = _tracker;
    final inWorkout = tracker != null;
    final Widget page;
    if (tracker != null) {
      page = _RunningPage(
        session: result,
        tracker: tracker,
        points: tracker.points,
        elapsed: _elapsed,
        distance: tracker.distanceMeters / 1000,
        pace: _pace.isFinite && _pace > 0 ? _paceLabel(_pace) : null,
        speedKmh: _speedKmh,
        locationStatus: _locationStatus,
        heartRate: _heartRate > 0 ? _heartRate : null,
        paused: _paused,
        onPause: _togglePause,
        onFinish: _finish,
        onResult: () => _showResult(context),
        savingImage: _savingImage,
        onSave: result == null ? null : () => _saveRecordImage(result),
        onDone: _returnToRecords,
      );
    } else if (_tab == 0) {
      page = _WorkoutHome(
        today: _today,
        monthKm: _monthKm,
        monthRuns: _monthRuns,
        totalKm: _totalKm,
        targetKm: _plan.targetMeters / 1000,
        todayKm: _todayKm,
        startStatus: _starting ? '准备开跑' : '',
        onRun: _starting ? null : _start,
        onEditTarget: () => _editTarget(context),
        onSettings: _showWorkoutSettings,
      );
    } else {
      page = _HistoryPage(
        repo: _repo,
        today: _today,
        onSession: (s) => _showSession(context, s),
        onDelete: (s) => _deleteSession(context, s),
        deletingId: _deletingId,
        onBackup: () => _showBackupMenu(context),
      );
    }

    return PopScope(
      key: const ValueKey<String>('app'),
      canPop: !inWorkout,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_finished != null) {
          _returnToRecords();
          return;
        }
        Haptics.light();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('请先结束本次运动', style: TextStyle(fontSize: 14)),
            duration: Duration(seconds: 2),
          ),
        );
      },
      child: Scaffold(
        body: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: TweenAnimationBuilder<double>(
                key: ValueKey<Object>(inWorkout ? 'workout-session' : _tab),
                tween: Tween(begin: inWorkout ? .15 : .65, end: 1),
                duration: inWorkout ? AppMotion.runTransition : AppMotion.tab,
                curve: Curves.easeOut,
                builder: (_, value, child) =>
                    Opacity(opacity: value, child: child),
                child: page,
              ),
            ),
          ),
        ),
        bottomNavigationBar:
            inWorkout ? null : _TabBar(selected: _tab, onChanged: _switchTab),
      ),
    );
  }

  void _switchTab(int index) {
    if (index == _tab) return;
    setState(() => _tab = index);
  }

  void _returnToRecords() {
    if (_finished == null || _savingImage) return;
    setState(() {
      _tracker = null;
      _finished = null;
      _tab = 1;
    });
  }
}

/* ---------------- 共享样式 ---------------- */

/// 全 App 字号在这里统一放大，改一处即可整体调档。
const double _typeScale = 1.08;

TextStyle _txt(double size, int weight, Color color) => TextStyle(
      fontSize: size * _typeScale,
      fontWeight: FontWeight.values[weight ~/ 100],
      color: color,
      height: 1.2,
      decoration: TextDecoration.none,
    );

/// 数字统一等宽，字号大到 28 以上才收紧字距，避免小字挤在一起。
TextStyle _num(double size, int weight, int color) => TextStyle(
      fontSize: size * _typeScale,
      fontWeight: FontWeight.values[weight ~/ 100],
      color: _c(color),
      height: 1.05,
      letterSpacing: size >= 28 ? -size * 0.02 : 0,
      fontFeatures: const [FontFeature.tabularFigures()],
      decoration: TextDecoration.none,
    );

Widget _header(Widget left, Widget right) => SizedBox(
      height: 28,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [left, right],
      ),
    );

Widget _pageTitle(String text) => Text(
      text,
      style: _txt(20, 600, _c(AppPalette.sand12)).copyWith(letterSpacing: -0.2),
    );

Widget _pageMeta(String text) =>
    Text(text, style: _txt(12, 500, _c(AppPalette.sand11)));

Widget _card({
  required Widget child,
  EdgeInsetsGeometry padding = EdgeInsets.zero,
  EdgeInsetsGeometry? margin,
  bool shadow = false,
}) =>
    Container(
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: _c(AppPalette.sand1),
        borderRadius: BorderRadius.circular(AppRules.cardRadius),
        border:
            Border.all(width: AppRules.hairline, color: _c(AppPalette.sand6)),
        boxShadow: shadow
            ? [
                BoxShadow(
                  color: _c(AppPalette.sand12).withValues(alpha: 0.08),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ]
            : null,
      ),
      child: child,
    );

Widget _iconLabel(
  DailyGlyph icon,
  String text, {
  int color = AppPalette.sand11,
  double size = 12,
  int weight = 500,
  double gap = 6,
}) =>
    Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DailyIcon(icon, size: 16, color: _c(color)),
        SizedBox(width: gap),
        Flexible(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _txt(size, weight, _c(color)),
          ),
        ),
      ],
    );

/// 三格数据条：竖分隔线高度由容器固定高度约束，避免用 1px 描边。
class _StatBar extends StatelessWidget {
  final List<Widget> cells;
  final bool card;

  const _StatBar({required this.cells, this.card = true});

  @override
  Widget build(BuildContext context) {
    final row = SizedBox(
      height: 64,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (int i = 0; i < cells.length; i++) ...[
            Expanded(child: cells[i]),
            if (i < cells.length - 1)
              Container(width: AppRules.hairline, color: _c(AppPalette.sand6)),
          ],
        ],
      ),
    );
    if (!card) {
      return Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
                width: AppRules.hairline, color: _c(AppPalette.sand6)),
            bottom: BorderSide(
                width: AppRules.hairline, color: _c(AppPalette.sand6)),
          ),
        ),
        child: row,
      );
    }
    return _card(child: row);
  }
}

class _StatCell extends StatelessWidget {
  final DailyGlyph icon;
  final String label;
  final String value;

  const _StatCell({
    required this.icon,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _iconLabel(icon, label),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value, style: _num(20, 600, AppPalette.sand12)),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final DailyGlyph? icon;
  final bool filled;
  final bool danger;
  final VoidCallback? onTap;

  const _Pill({
    required this.label,
    this.icon,
    required this.filled,
    required this.onTap,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final glyph = icon;
    final int fg;
    final int bg;
    final int edge;
    if (danger && filled) {
      fg = AppPalette.sand1;
      bg = AppPalette.red11;
      edge = AppPalette.red11;
    } else if (danger) {
      fg = AppPalette.red11;
      bg = AppPalette.sand1;
      edge = AppPalette.red6;
    } else {
      fg = filled ? AppPalette.sand1 : AppPalette.sand12;
      bg = filled ? AppPalette.accent : AppPalette.sand1;
      edge = filled ? AppPalette.accent : AppPalette.sand6;
    }
    return Semantics(
      button: true,
      enabled: onTap != null,
      child: Pressable(
        onTap: onTap,
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: _c(bg),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _c(edge)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (glyph != null) ...[
                DailyIcon(glyph, size: 16, color: _c(fg)),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _txt(14, 600, _c(fg)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final Animatable<double> _activityFeedbackScale = TweenSequence<double>([
  TweenSequenceItem(
    tween: Tween(begin: 1.0, end: .88)
        .chain(CurveTween(curve: AppMotion.standard)),
    weight: 24,
  ),
  TweenSequenceItem(
    tween: Tween(begin: .88, end: 1.055)
        .chain(CurveTween(curve: AppMotion.emphasized)),
    weight: 45,
  ),
  TweenSequenceItem(
    tween: Tween(begin: 1.055, end: 1.0)
        .chain(CurveTween(curve: AppMotion.standard)),
    weight: 31,
  ),
]);

class _ActivityPulse extends CustomPainter {
  final double progress;
  final Color color;
  final bool circular;

  const _ActivityPulse(this.progress, this.color, {this.circular = false});

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;

    final expansion = AppMotion.standard.transform(progress);
    final opacity = (1 - progress) * .76;
    final bounds =
        (Offset.zero & size).inflate(expansion * (circular ? 21 : 8));
    final fill = Paint()..color = color.withValues(alpha: opacity * .20);
    final outline = Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = circular ? 2.8 : 2;

    if (circular) {
      canvas.drawOval(bounds, fill);
      canvas.drawOval(bounds, outline);
    } else {
      final ring =
          RRect.fromRectAndRadius(bounds, Radius.circular(16 + expansion * 8));
      canvas.drawRRect(ring, fill);
      canvas.drawRRect(ring, outline);
    }
  }

  @override
  bool shouldRepaint(covariant _ActivityPulse oldDelegate) =>
      progress != oldDelegate.progress ||
      color != oldDelegate.color ||
      circular != oldDelegate.circular;
}

/// 实心圆响应按压，双环保持居中。
class _StartButton extends StatefulWidget {
  final VoidCallback? onTap;
  final double size;
  final String label;

  const _StartButton({
    required this.onTap,
    this.size = 226,
    this.label = '开始跑步',
  });

  @override
  State<_StartButton> createState() => _StartButtonState();
}

class _StartButtonState extends State<_StartButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _feedback = AnimationController(vsync: this);
  bool _down = false;

  void _tap() {
    if (_feedback.isAnimating) return;
    if (!AppMotion.reduce) {
      _feedback.duration = AppMotion.startFeedback;
      _feedback.forward(from: 0);
    }
    widget.onTap?.call();
  }

  @override
  void dispose() {
    _feedback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final diameter = widget.size * 154 / 226;
    final pressed = _down && widget.onTap != null;
    final duration = AppMotion.reduce
        ? Duration.zero
        : Duration(milliseconds: pressed ? 90 : 150);
    return AnimatedBuilder(
      animation: _feedback,
      builder: (context, child) {
        final progress = AppMotion.reduce ? 0.0 : _feedback.value;
        return SizedBox.square(
          dimension: widget.size,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _ActivityPulse(progress, _c(AppPalette.accent),
                        circular: true),
                  ),
                ),
              ),
              Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFC9DFF0)),
                ),
              ),
              Container(
                width: widget.size * 202 / 226,
                height: widget.size * 202 / 226,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(AppPalette.accentSoft),
                ),
              ),
              Semantics(
                button: true,
                enabled: widget.onTap != null,
                label: widget.label,
                child: Transform.scale(
                  transformHitTests: false,
                  scale: _feedback.isAnimating && !AppMotion.reduce
                      ? _activityFeedbackScale.transform(progress)
                      : pressed && !AppMotion.reduce
                          ? .92
                          : 1,
                  child: AnimatedContainer(
                    duration: duration,
                    width: diameter,
                    height: diameter,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          _c(pressed ? 0xFF0964BB : 0xFF0A6DCA),
                          _c(pressed ? 0xFF0C6ABB : AppPalette.accent),
                          const Color(0xFF125EAB),
                        ],
                        stops: const [0, 0.68, 1],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _c(AppPalette.accent)
                              .withValues(alpha: pressed ? 0.10 : 0.14),
                          blurRadius: pressed ? 8 : 18,
                          offset: Offset(0, pressed ? 2 : 6),
                        ),
                      ],
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: widget.onTap == null ? null : _tap,
                        onHighlightChanged: (pressed) {
                          if (_down != pressed) setState(() => _down = pressed);
                        },
                        child: Center(
                          child: SizedBox.square(
                            dimension: diameter * 0.57,
                            child: const CustomPaint(
                              painter: RunnerPainter(color: 0xFFFFFFFF),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

Widget _liveDot(double size, int color) => Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: _c(color)),
    );

/// 启动时的呼吸图标，替代转圈。
class _BootLoader extends StatefulWidget {
  const _BootLoader();

  @override
  State<_BootLoader> createState() => _BootLoaderState();
}

class _BootLoaderState extends State<_BootLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _breathe = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );
  @override
  void initState() {
    super.initState();
    if (AppMotion.decorative) _breathe.repeat(reverse: true);
  }

  @override
  void dispose() {
    _breathe.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedBuilder(
              animation: _breathe,
              builder: (context, _) {
                final t = AppMotion.decorative
                    ? Curves.easeInOut.transform(_breathe.value)
                    : 1.0;
                return Opacity(
                  opacity: 0.35 + 0.65 * t,
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: CustomPaint(
                      painter: const RunnerPainter(color: AppPalette.accent),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Text('每日跑步', style: _txt(12, 500, _c(AppPalette.sand11))),
          ],
        ),
      );
}

/// 跑中的轨迹：每来一个新点，最后一段从 0 长到 1，轨迹是接着长出来的。
class _LiveMap extends StatefulWidget {
  final List<TrackPoint> points;

  const _LiveMap({required this.points});

  @override
  State<_LiveMap> createState() => _LiveMapState();
}

class _LiveMapState extends State<_LiveMap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _grow = AnimationController(
    vsync: this,
    duration: AppMotion.base,
    value: 1,
  );
  late int _count = widget.points.length;

  @override
  void didUpdateWidget(_LiveMap old) {
    super.didUpdateWidget(old);
    final changed = widget.points.length != _count;
    _count = widget.points.length;
    if (changed &&
        widget.points.isNotEmpty &&
        !widget.points.last.startsSegment &&
        !widget.points.last.isPauseBoundary &&
        AppMotion.decorative) {
      _grow.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _grow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _grow,
        builder: (context, child) => TerrainMap(
          points: widget.points,
          live: true,
          tail:
              AppMotion.reduce ? 1 : AppMotion.standard.transform(_grow.value),
        ),
      );
}

class _TabBar extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onChanged;

  const _TabBar({
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          color: Color(AppPalette.sand1),
          border: Border(top: BorderSide(color: Color(AppPalette.sand6))),
        ),
        child: SafeArea(
          top: false,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 11),
                child: Row(
                  children: [
                    _item(0, DailyGlyph.route, _activityLabel),
                    _item(1, DailyGlyph.list, '记录'),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _item(int index, DailyGlyph icon, String label) {
    final on = selected == index;
    final ink = _c(on ? AppPalette.accentText : AppPalette.sand11);
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        label: label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: () {
              if (on) return;
              Haptics.select();
              onChanged(index);
            },
            child: ExcludeSemantics(
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 58),
                child: Center(
                  heightFactor: 1,
                  child: FractionallySizedBox(
                    widthFactor: .70,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: on ? _c(AppPalette.accentSoft) : null,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DailyIcon(icon, size: 18, color: ink),
                          const SizedBox(height: 3),
                          Text(label, style: _txt(12, on ? 600 : 500, ink)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/* ---------------- 运动首页 ---------------- */

class _WorkoutHome extends StatelessWidget {
  final DateTime today;
  final double monthKm;
  final int monthRuns;
  final double totalKm;
  final double targetKm;
  final double todayKm;
  final String startStatus;
  final VoidCallback? onRun;
  final VoidCallback onEditTarget;
  final VoidCallback onSettings;

  const _WorkoutHome({
    required this.today,
    required this.monthKm,
    required this.monthRuns,
    required this.totalKm,
    required this.targetKm,
    required this.todayKm,
    required this.startStatus,
    required this.onRun,
    required this.onEditTarget,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (_, box) {
        final narrow = box.maxWidth <= 325;
        final short = box.maxHeight <= 600;
        final pad = narrow ? 16.0 : 20.0;
        final gap = short ? 12.0 : 16.0;
        final ring = short ? 176.0 : 226.0;
        return ColoredBox(
          color: _c(AppPalette.sand2),
          child: SingleChildScrollView(
            padding: EdgeInsets.all(pad),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: math.max(0.0, box.maxHeight - pad * 2),
              ),
              child: IntrinsicHeight(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(_activityLabel,
                            style: _txt(26, 700, _c(AppPalette.sand12))),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(_dateCn(today),
                              textAlign: TextAlign.end,
                              style: _txt(12, 500, _c(AppPalette.sand11))),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: '设置',
                          onPressed: onSettings,
                          icon: const DailyIcon(DailyGlyph.settings),
                        ),
                      ],
                    ),
                    SizedBox(height: gap),
                    _targetCard(targetKm, onEditTarget, todayKm: todayKm),
                    SizedBox(height: gap),
                    Expanded(
                      child: ConstrainedBox(
                        constraints:
                            BoxConstraints(minHeight: ring + (short ? 36 : 54)),
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            _StartButton(
                              onTap: onRun,
                              size: ring,
                              label: startStatus.isEmpty ? '开始跑步' : startStatus,
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: Center(
                                  child: Transform.translate(
                                    offset: Offset(0, ring / 2 + 11),
                                    child: Semantics(
                                      liveRegion: true,
                                      child: Text(
                                        startStatus,
                                        textAlign: TextAlign.center,
                                        style: _txt(
                                            12, 500, _c(AppPalette.sand11)),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    SizedBox(height: gap),
                    DecoratedBox(
                      decoration: _overviewCardDecoration(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              _overviewMetric('本月里程', _overviewKmLabel(monthKm),
                                  'km', narrow,
                                  emphasis: true),
                              const VerticalDivider(
                                  width: 1,
                                  thickness: 1,
                                  color: Color(AppPalette.sand6)),
                              _overviewMetric(
                                  '本月次数', '$monthRuns', '次', narrow),
                              const VerticalDivider(
                                  width: 1,
                                  thickness: 1,
                                  color: Color(AppPalette.sand6)),
                              _overviewMetric('累计里程', _overviewKmLabel(totalKm),
                                  'km', narrow),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      });
}

class _WorkoutSettings extends StatefulWidget {
  final WorkoutReminder initial;

  const _WorkoutSettings({required this.initial});

  @override
  State<_WorkoutSettings> createState() => _WorkoutSettingsState();
}

class _WorkoutSettingsState extends State<_WorkoutSettings> {
  late WorkoutReminder _selected = widget.initial;

  @override
  Widget build(BuildContext context) => _dialogShell(
        context,
        title: '运动设置',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('每公里提醒', style: _txt(14, 600, _c(AppPalette.sand12))),
            const SizedBox(height: 6),
            Material(
              type: MaterialType.transparency,
              child: RadioGroup<WorkoutReminder>(
                groupValue: _selected,
                onChanged: (value) {
                  if (value != null) setState(() => _selected = value);
                },
                child: Column(
                  children: [
                    for (final option in WorkoutReminder.values)
                      RadioListTile<WorkoutReminder>(
                        contentPadding: EdgeInsets.zero,
                        title: Text(option.label),
                        value: option,
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            _Pill(
              label: '完成',
              filled: true,
              onTap: () => Navigator.pop(context, _selected),
            ),
          ],
        ),
      );
}

String _overviewKmLabel(double value) =>
    value.toStringAsFixed(1).replaceAllMapped(
          RegExp(r'\B(?=(\d{3})+(?!\d))'),
          (_) => ',',
        );

BoxDecoration _overviewCardDecoration() => BoxDecoration(
      color: _c(AppPalette.sand1),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: _c(AppPalette.sand6)),
    );

Widget _overviewMetric(String label, String value, String unit, bool narrow,
        {bool emphasis = false}) =>
    Expanded(
      child: Column(
        children: [
          Text(label,
              textAlign: TextAlign.center,
              style: _txt(12, 500, _c(AppPalette.sand11))),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text.rich(
              TextSpan(
                text: value,
                style: _num(narrow ? 15 : 17, 600,
                    emphasis ? AppPalette.performText : AppPalette.sand12),
                children: [
                  TextSpan(
                      text: ' $unit',
                      style: const TextStyle(fontSize: 12, letterSpacing: 0)),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );

/// 点整张卡修改目标，上下两行里程对齐。
Widget _targetCard(double targetKm, VoidCallback onEdit, {double? todayKm}) {
  final done = todayKm ?? 0;
  final ratio = targetKm <= 0 ? 0.0 : (done / targetKm).clamp(0.0, 1.0);
  final reached = ratio >= 1;
  return DecoratedBox(
    decoration: _overviewCardDecoration(),
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onEdit,
        customBorder:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        highlightColor: _c(AppPalette.sand3),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 14),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                      child: Text('今日目标',
                          style: _txt(15, 600, _c(AppPalette.sand12)))),
                  Flexible(
                      child: Text('${targetKm.toStringAsFixed(2)} km',
                          textAlign: TextAlign.end,
                          style: _num(15, 600, AppPalette.sand12))),
                  const SizedBox(width: 8),
                  const DailyIcon(DailyGlyph.edit,
                      size: 16, color: Color(AppPalette.sand11)),
                ],
              ),
              if (todayKm != null) ...[
                const SizedBox(height: 10),
                Semantics(
                  label: '今日目标进度',
                  value: '${(ratio * 100).round()}%',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: ratio,
                      minHeight: 5,
                      backgroundColor: _c(AppPalette.sand3),
                      color: _c(
                          reached ? AppPalette.performText : AppPalette.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Padding(
                  padding: const EdgeInsets.only(right: 24),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(reached ? '已达目标' : '今日已跑',
                            style: _txt(
                                12,
                                reached ? 600 : 500,
                                _c(reached
                                    ? AppPalette.performText
                                    : AppPalette.sand11))),
                      ),
                      Flexible(
                          child: Text(
                              done == 0
                                  ? '0 km'
                                  : '${done.toStringAsFixed(2)} km',
                              textAlign: TextAlign.end,
                              style: _num(12, 500, AppPalette.sand11))),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    ),
  );
}

/* ---------------- 运动 ---------------- */

class _RunningPage extends StatelessWidget {
  final WorkoutSession? session;
  final TrackingManager tracker;
  final List<TrackPoint> points;
  final Duration elapsed;
  final double distance;
  final String? pace;
  final double? speedKmh;
  final _RunLocationStatus locationStatus;
  final int? heartRate;
  final bool paused;
  final VoidCallback onPause;
  final Future<void> Function() onFinish;
  final VoidCallback onResult;
  final bool savingImage;
  final VoidCallback? onSave;
  final VoidCallback onDone;

  const _RunningPage({
    required this.session,
    required this.tracker,
    required this.points,
    required this.elapsed,
    required this.distance,
    required this.pace,
    required this.speedKmh,
    required this.locationStatus,
    required this.heartRate,
    required this.paused,
    required this.onPause,
    required this.onFinish,
    required this.onResult,
    required this.savingImage,
    required this.onSave,
    required this.onDone,
  });

  bool get finishing =>
      tracker.status == SessionStatus.finished && session == null;

  @override
  Widget build(BuildContext context) {
    final result = session;
    final stage = result == null ? 'live' : 'result';
    final child = result == null ? _live(context) : _result(result);
    return AnimatedSwitcher(
      duration: AppMotion.runTransition,
      switchInCurve: AppMotion.emphasized,
      switchOutCurve: AppMotion.standard,
      transitionBuilder: (child, animation) {
        final curved =
            CurvedAnimation(parent: animation, curve: AppMotion.emphasized);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.015),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
      child: KeyedSubtree(key: ValueKey<String>(stage), child: child),
    );
  }

  Widget _live(BuildContext context) {
    final livePace = tracker.paceBuckets;
    final locationText = paused || finishing
        ? ''
        : switch (locationStatus) {
            _RunLocationStatus.acquiring => '正在定位',
            _RunLocationStatus.ready => '',
            _RunLocationStatus.weak => '定位信号弱',
          };
    final hasLocation = locationStatus == _RunLocationStatus.ready;
    final paceValue = hasLocation ? pace : null;
    final speed = hasLocation ? speedKmh : null;
    final statusInk = finishing
        ? AppPalette.red11
        : paused
            ? AppPalette.sand11
            : AppPalette.performText;

    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth <= 325;
        final compact =
            narrow || MediaQuery.textScalerOf(context).scale(13) >= 17;
        final padding = narrow ? 16.0 : 20.0;
        final gap = compact ? 12.0 : 16.0;
        final mapHeight = (compact ? box.maxHeight * .28 : box.maxHeight - 355)
            .clamp(104.0, compact ? 156.0 : 382.0);

        return ColoredBox(
          color: _c(AppPalette.sand2),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(padding, gap, padding, gap),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Row(
                                children: [
                                  _liveDot(7, statusInk),
                                  const SizedBox(width: 7),
                                  Flexible(
                                    child: Text(
                                      finishing
                                          ? '正在收尾'
                                          : (paused ? '已暂停' : '正在记录'),
                                      maxLines: 1,
                                      style: _txt(12, 600, _c(statusInk)),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Semantics(
                              liveRegion: true,
                              child: Text(
                                locationText,
                                textAlign: TextAlign.end,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _txt(12, 500, _c(AppPalette.sand11)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: gap),
                      Text('已用时间', style: _txt(12, 500, _c(AppPalette.sand11))),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          _clock(elapsed),
                          style: _num(56, 700, AppPalette.sand12)
                              .copyWith(fontSize: 56),
                        ),
                      ),
                      SizedBox(height: gap),
                      Row(
                        children: [
                          Expanded(
                            child: _liveMetric(
                              '距离',
                              distance.toStringAsFixed(2),
                              'km',
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: _liveMetric(
                              '当前配速',
                              paceValue ?? '—',
                              paceValue == null ? '' : '/km',
                            ),
                          ),
                        ],
                      ),
                      SizedBox(height: gap),
                      SizedBox(
                        height: mapHeight,
                        child: Semantics(
                          image: true,
                          label: points.isEmpty ? '跑步轨迹' : '跑步轨迹，标有起点和当前位置',
                          child: _LiveMap(points: points),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 16,
                        runSpacing: 4,
                        children: [
                          Text(
                            speed == null
                                ? '速度 —'
                                : '速度 ${speed.toStringAsFixed(1)} km/h',
                            style: _txt(12, 500, _c(AppPalette.sand11)),
                          ),
                          if (heartRate != null)
                            Text(
                              '心率 $heartRate 次/分',
                              style: _txt(12, 500, _c(AppPalette.sand11)),
                            ),
                        ],
                      ),
                      if (livePace.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _livePaceChart(livePace),
                      ],
                    ],
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(padding, 0, padding, 12),
                child: _liveControls(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _liveMetric(String label, String value, String unit) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: _txt(12, 500, _c(AppPalette.sand11))),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text.rich(
              TextSpan(
                text: value,
                style: _num(28, 600, AppPalette.sand12).copyWith(fontSize: 28),
                children: [
                  if (unit.isNotEmpty)
                    TextSpan(
                      text: ' $unit',
                      style: _txt(12, 500, _c(AppPalette.sand11))
                          .copyWith(letterSpacing: 0),
                    ),
                ],
              ),
            ),
          ),
        ],
      );

  Widget _livePaceChart(List<double> values) {
    final recent =
        values.length > 8 ? values.sublist(values.length - 8) : values;
    final fastest = recent.reduce(math.min);
    final span = math.max(15.0, recent.reduce(math.max) - fastest);
    return Row(
      children: [
        Expanded(
          child: Text('每 500 米配速', style: _txt(12, 600, _c(AppPalette.sand11))),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Semantics(
            image: true,
            label: '最近 ${recent.length} 段配速',
            child: SizedBox(
              height: 28,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final pace in recent)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: Container(
                          height: 8 + (pace - fastest) / span * 20,
                          decoration: BoxDecoration(
                            color: _c(AppPalette.performText)
                                .withValues(alpha: .7),
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(3),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _liveControls() {
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
    final pauseStyle = FilledButton.styleFrom(
      minimumSize: const Size(0, 52),
      visualDensity: VisualDensity.standard,
      backgroundColor: _c(paused ? AppPalette.accent : AppPalette.sand1),
      foregroundColor: _c(paused ? AppPalette.sand1 : AppPalette.sand12),
      side: paused ? null : BorderSide(color: _c(AppPalette.sand6)),
      shape: shape,
    );
    return Row(
      children: [
        Expanded(
          child: _ActivityActionButton(
            style: pauseStyle,
            onPressed: finishing ? null : onPause,
            icon: DailyIcon(paused ? DailyGlyph.route : DailyGlyph.pause,
                size: 18),
            label: paused ? '继续' : '暂停',
            pulse: _c(AppPalette.accent),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: _ActivityActionButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 52),
              visualDensity: VisualDensity.standard,
              backgroundColor: _c(AppPalette.red3),
              foregroundColor: _c(AppPalette.red11),
              disabledForegroundColor: _c(AppPalette.red11),
              disabledBackgroundColor: _c(AppPalette.red3),
              shape: shape,
            ),
            onPressed: finishing ? null : onFinish,
            icon: const DailyIcon(DailyGlyph.finish, size: 18),
            label: finishing ? '收尾中' : '结束',
            pulse: _c(AppPalette.red11),
          ),
        ),
      ],
    );
  }

  Widget _result(WorkoutSession s) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(
                _pageTitle('运动完成'),
                _iconLabel(DailyGlyph.check, '已保存',
                    color: AppPalette.performText, weight: 600),
              ),
              const SizedBox(height: 16),
              Text.rich(
                TextSpan(
                  text: (s.distanceMeters / 1000).toStringAsFixed(2),
                  style: _num(48, 650, AppPalette.sand12),
                  children: [
                    TextSpan(
                      text: ' km',
                      style: _txt(14, 500, _c(AppPalette.sand11)),
                    ),
                  ],
                ),
              ),
              _pageMeta('距离'),
              const SizedBox(height: 16),
              Semantics(
                label: '跑步轨迹',
                image: true,
                child: SizedBox(
                  height: (box.maxHeight - 360).clamp(132.0, 388.0),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: 1),
                    duration: AppMotion.reduce
                        ? Duration.zero
                        : const Duration(milliseconds: 720),
                    curve: AppMotion.emphasized,
                    builder: (context, value, child) =>
                        TerrainMap(points: s.points, progress: value),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _StatBar(
                cells: [
                  _StatCell(
                      icon: DailyGlyph.clock,
                      label: '用时',
                      value: _clock(s.elapsed)),
                  _StatCell(
                      icon: DailyGlyph.pace,
                      label: '平均配速',
                      value: s.averagePaceLabel),
                  _StatCell(
                      icon: DailyGlyph.energy,
                      label: '估算消耗',
                      value: '${s.calories} kcal'),
                ],
              ),
              const SizedBox(height: 16),
              _Pill(
                label: savingImage ? '正在生成图片' : '保存图片到手机',
                icon: DailyGlyph.download,
                filled: true,
                onTap: savingImage ? null : onSave,
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _Pill(
                      label: '查看分段',
                      icon: DailyGlyph.list,
                      filled: false,
                      onTap: onResult,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Pill(
                      label: '返回记录',
                      filled: false,
                      onTap: savingImage ? null : onDone,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}

class _ActivityActionButton extends StatefulWidget {
  final ButtonStyle style;
  final DailyIcon icon;
  final String label;
  final Color pulse;
  final VoidCallback? onPressed;

  const _ActivityActionButton({
    required this.style,
    required this.icon,
    required this.label,
    required this.pulse,
    required this.onPressed,
  });

  @override
  State<_ActivityActionButton> createState() => _ActivityActionButtonState();
}

class _ActivityActionButtonState extends State<_ActivityActionButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _feedback = AnimationController(vsync: this);
  ({ButtonStyle style, DailyIcon icon, String label})? _pressedFace;

  void _tap() {
    if (_feedback.isAnimating) return;
    if (!AppMotion.reduce) {
      _pressedFace =
          (style: widget.style, icon: widget.icon, label: widget.label);
      _feedback.duration = AppMotion.actionFeedback;
      _feedback.forward(from: 0);
    }
    widget.onPressed?.call();
  }

  @override
  void dispose() {
    _feedback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _feedback,
        builder: (context, child) {
          final animating = _feedback.isAnimating && !AppMotion.reduce;
          final progress = animating ? _feedback.value : 0.0;
          final face = animating && progress < .62 ? _pressedFace : null;
          return Stack(
            fit: StackFit.passthrough,
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: CustomPaint(
                    painter: _ActivityPulse(progress, widget.pulse),
                  ),
                ),
              ),
              Transform.scale(
                scale:
                    animating ? _activityFeedbackScale.transform(progress) : 1,
                transformHitTests: false,
                child: FilledButton.icon(
                  style: face?.style ?? widget.style,
                  onPressed: widget.onPressed == null ? null : _tap,
                  icon: face?.icon ?? widget.icon,
                  label: Text(face?.label ?? widget.label),
                ),
              ),
            ],
          );
        },
      );
}

/// 备份入口，明确告诉用户文件放在哪里，以及重装后的两种恢复方式。
class _BackupMenu extends StatelessWidget {
  final DateTime? lastSavedAt;

  const _BackupMenu({required this.lastSavedAt});

  @override
  Widget build(BuildContext context) => _dialogShell(
        context,
        title: '跑步数据备份',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '每次记录变化后，数据会写进 下载 / 每日跑步 / daily-run-backup.json。'
              '卸载 App 不会删除这个文件。重装后自动读取；若系统拒绝读取，'
              '点「从备份文件恢复」手动选中它即可。',
              style: _txt(12, 400, _c(AppPalette.sand11)),
            ),
            const SizedBox(height: 8),
            Text(
              lastSavedAt == null
                  ? '尚未写入备份'
                  : '上次备份 ${_dateCn(lastSavedAt!)} ${_clock(Duration(hours: lastSavedAt!.hour, minutes: lastSavedAt!.minute))}',
              style: _txt(12, 500, _c(AppPalette.perform)),
            ),
            const SizedBox(height: 18),
            _Pill(
                label: '立即备份',
                icon: DailyGlyph.download,
                filled: true,
                onTap: () => Navigator.pop(context, 'save')),
            const SizedBox(height: 8),
            _Pill(
                label: '从备份文件恢复',
                icon: DailyGlyph.restore,
                filled: false,
                onTap: () => Navigator.pop(context, 'restore')),
          ],
        ),
      );
}

/* ---------------- 记录 ---------------- */

class _HistoryPage extends StatefulWidget {
  final Repository repo;
  final DateTime today;
  final ValueChanged<WorkoutSession> onSession;
  final ValueChanged<WorkoutSession> onDelete;
  final String? deletingId;
  final VoidCallback onBackup;

  const _HistoryPage({
    required this.repo,
    required this.today,
    required this.onSession,
    required this.onDelete,
    required this.deletingId,
    required this.onBackup,
  });

  @override
  State<_HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<_HistoryPage> {
  final _calendar = PageController();
  int _monthIndex = 0;

  DateTime _monthAt(int index) =>
      DateTime(widget.today.year, widget.today.month - index);

  int get _monthCount => (widget.today.year - 1) * 12 + widget.today.month;

  void _moveMonth(int step) {
    final target = _monthIndex + step;
    if (target < 0 || target >= _monthCount) return;
    if (AppMotion.reduce) {
      _calendar.jumpToPage(target);
    } else {
      _calendar.animateToPage(target,
          duration: AppMotion.base, curve: AppMotion.standard);
    }
  }

  @override
  void dispose() {
    _calendar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sessions = List<WorkoutSession>.from(widget.repo.sessions)
      ..sort((a, b) => b.startTime.compareTo(a.startTime));
    final daysByMonth = <DateTime, Set<int>>{};
    final metersByMonth = <DateTime, double>{};
    for (final session in sessions) {
      final date = session.startTime;
      final month = DateTime(date.year, date.month);
      (daysByMonth[month] ??= <int>{}).add(date.day);
      metersByMonth.update(month, (total) => total + session.distanceMeters,
          ifAbsent: () => session.distanceMeters);
    }
    final month = _monthAt(_monthIndex);
    final monthKm = (metersByMonth[month] ?? 0) / 1000;
    final runDays = daysByMonth[month] ?? const <int>{};
    final textScaler = MediaQuery.textScalerOf(context);
    final rowHeight = math.max(25.0, textScaler.scale(13) + 10);
    final narrow = MediaQuery.sizeOf(context).width <= 325;
    final inset = narrow ? 16.0 : 20.0;
    const sectionGap = 24.0;
    return ColoredBox(
      color: _c(AppPalette.sand2),
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 14, inset, 12),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('记录', style: _txt(26, 700, _c(AppPalette.sand12))),
                      TextButton(
                        onPressed: widget.onBackup,
                        style: TextButton.styleFrom(
                          foregroundColor: _c(AppPalette.accentText),
                          minimumSize: const Size(48, 48),
                          visualDensity: VisualDensity.standard,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                        ),
                        child: const Text('备份'),
                      ),
                    ],
                  ),
                  const SizedBox(height: sectionGap),
                  DecoratedBox(
                    decoration: _overviewCardDecoration(),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: IntrinsicHeight(
                        child: Row(
                          children: [
                            _overviewMetric(_monthIndex == 0 ? '本月里程' : '当月里程',
                                _overviewKmLabel(monthKm), 'km', narrow,
                                emphasis: true),
                            const VerticalDivider(
                              width: 1,
                              thickness: 1,
                              color: Color(AppPalette.sand6),
                            ),
                            _overviewMetric(
                                '跑步天数', '${runDays.length}', '天', narrow,
                                emphasis: true),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: sectionGap),
                  DecoratedBox(
                    decoration: _overviewCardDecoration(),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(13, 12, 13, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                tooltip: '上个月',
                                onPressed: _monthIndex + 1 < _monthCount
                                    ? () => _moveMonth(1)
                                    : null,
                                icon: const DailyIcon(DailyGlyph.back),
                              ),
                              Expanded(
                                child: Semantics(
                                  liveRegion: true,
                                  header: true,
                                  child: Text(
                                      '${month.year} 年 ${month.month} 月',
                                      textAlign: TextAlign.center,
                                      style:
                                          _txt(14, 600, _c(AppPalette.sand12))),
                                ),
                              ),
                              IconButton(
                                tooltip: '下个月',
                                onPressed: _monthIndex > 0
                                    ? () => _moveMonth(-1)
                                    : null,
                                icon: const RotatedBox(
                                  quarterTurns: 2,
                                  child: DailyIcon(DailyGlyph.back),
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            height: rowHeight * 7,
                            child: PageView.builder(
                              controller: _calendar,
                              allowImplicitScrolling: true,
                              itemCount: _monthCount,
                              onPageChanged: (index) {
                                setState(() => _monthIndex = index);
                              },
                              itemBuilder: (context, index) {
                                final date = _monthAt(index);
                                return _MonthGrid(
                                  month: date,
                                  today: widget.today,
                                  rowHeight: rowHeight,
                                  runDays: daysByMonth[date] ?? const <int>{},
                                );
                              },
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text('圆点标记跑步日',
                              textAlign: TextAlign.center,
                              style: _txt(12, 500, _c(AppPalette.sand11))),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: sectionGap),
                  Text('历史记录', style: _txt(14, 600, _c(AppPalette.sand12))),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
            sliver: sessions.isEmpty
                ? SliverToBoxAdapter(child: _emptyState())
                : SliverList.builder(
                    itemCount: sessions.length,
                    itemBuilder: (_, i) {
                      final session = sessions[i];
                      return RepaintBoundary(
                        key: ValueKey(session.id),
                        child: _HistoryRow(
                          session: session,
                          removing: session.id == widget.deletingId,
                          onTap: () => widget.onSession(session),
                          onDelete: () => widget.onDelete(session),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// 没有记录时给一个安静的空状态，不留一句干巴巴的提示。
Widget _emptyState() => Padding(
      padding: const EdgeInsets.only(top: 44, bottom: 36),
      child: Column(
        children: [
          SizedBox(
            width: 64,
            height: 64,
            child: CustomPaint(
              painter: const RunnerPainter(color: AppPalette.sage8),
            ),
          ),
          const SizedBox(height: 12),
          Text('还没有跑步记录', style: _txt(14, 600, _c(AppPalette.sand11))),
          const SizedBox(height: 4),
          Text('回运动页开跑，第一条记录就会出现在这里',
              textAlign: TextAlign.center,
              style: _txt(12, 400, _c(AppPalette.sand11))),
        ],
      ),
    );

class _HistoryRow extends StatelessWidget {
  final WorkoutSession session;
  final bool removing;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _HistoryRow({
    required this.session,
    required this.removing,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final km = session.distanceMeters / 1000;
    return ClipRect(
      child: AnimatedAlign(
        alignment: Alignment.topCenter,
        heightFactor: removing ? 0 : 1,
        duration: AppMotion.quick,
        curve: AppMotion.standard,
        child: AnimatedOpacity(
          opacity: removing ? 0 : 1,
          duration: AppMotion.quick,
          curve: AppMotion.standard,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: DecoratedBox(
              decoration: _overviewCardDecoration(),
              child: Material(
                type: MaterialType.transparency,
                child: InkWell(
                  onTap: onTap,
                  onLongPress: onDelete,
                  borderRadius: BorderRadius.circular(20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 55),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      child: Row(
                        children: [
                          Container(
                            width: 40,
                            height: 38,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _c(AppPalette.sage3),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: const DailyIcon(DailyGlyph.route,
                                size: 21, color: Color(AppPalette.accent)),
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${session.startTime.month}月${session.startTime.day}日',
                                  style: _txt(13, 500, _c(AppPalette.sand12)),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${_clock(session.elapsed)} / ${session.averagePaceLabel}',
                                  style: _num(12, 500, AppPalette.sand11),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text.rich(
                              TextSpan(
                                text: km.toStringAsFixed(2),
                                style: _num(16, 600, AppPalette.sand12),
                                children: const [
                                  TextSpan(
                                      text: ' km',
                                      style: TextStyle(fontSize: 12)),
                                ],
                              ),
                              textAlign: TextAlign.end,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  final Set<int> runDays;
  final DateTime month;
  final DateTime today;
  final double rowHeight;

  const _MonthGrid({
    required this.runDays,
    required this.month,
    required this.today,
    required this.rowHeight,
  });

  @override
  Widget build(BuildContext context) {
    final lead = month.weekday - 1;
    final total = _daysInMonth(month);
    return Column(
      children: [
        SizedBox(
          height: rowHeight,
          child: Row(
            children: [
              for (final w in _weekCn)
                Expanded(
                  child: Center(
                    child: Text(w, style: _txt(12, 500, _c(AppPalette.sand11))),
                  ),
                ),
            ],
          ),
        ),
        for (var week = 0; week < 6; week++)
          SizedBox(
            height: rowHeight,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var column = 0; column < 7; column++)
                  Expanded(child: _cell(week * 7 + column - lead + 1, total)),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cell(int day, int total) {
    if (day < 1 || day > total) return const SizedBox.shrink();
    final done = runDays.contains(day);
    final isToday = month.year == today.year &&
        month.month == today.month &&
        day == today.day;
    return Semantics(
      container: true,
      label: '${month.month}月$day日${isToday ? '，今天' : ''}${done ? '，有跑步' : ''}',
      excludeSemantics: true,
      child: Container(
        decoration: isToday
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _c(AppPalette.accent)),
              )
            : null,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Text('$day',
                  style: _num(11, done ? 700 : 500,
                      done ? AppPalette.performText : AppPalette.sand12)),
            ),
            if (done)
              Positioned(
                bottom: 2,
                child: _liveDot(3, AppPalette.performText),
              ),
          ],
        ),
      ),
    );
  }
}

/* ---------------- 分段配速柱 ---------------- */

class _SplitBars extends StatelessWidget {
  final List<double> seconds;

  const _SplitBars({required this.seconds});

  @override
  Widget build(BuildContext context) {
    if (seconds.isEmpty) {
      return Text('这次没有分段数据', style: _txt(12, 500, _c(AppPalette.sand11)));
    }
    final shown = seconds.take(6).toList();
    var lo = shown.first;
    var hi = shown.first;
    for (final v in shown) {
      if (v < lo) lo = v;
      if (v > hi) hi = v;
    }
    final span = (hi - lo).abs() < 1 ? 1.0 : hi - lo;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (int i = 0; i < shown.length; i++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_paceLabel(shown[i]),
                      style: _num(12, 500, AppPalette.sand11)),
                  const SizedBox(height: 4),
                  Container(
                    height: 22 + (shown[i] - lo) / span * 24,
                    decoration: BoxDecoration(
                      color: _c(AppPalette.performEdge),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          width: AppRules.hairline,
                          color: _c(AppPalette.performEdge)),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text('${i + 1} km',
                      style: _txt(12, 400, _c(AppPalette.sand11))),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/* ---------------- 弹层 ---------------- */

Widget _dialogShell(BuildContext context,
    {required String title, required Widget child}) {
  final screenH = MediaQuery.sizeOf(context).height;
  final maxH = screenH * 0.92;
  return Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: maxH),
        child: Container(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
          decoration: BoxDecoration(
            color: _c(AppPalette.sand1),
            borderRadius: BorderRadius.circular(AppRules.dialogRadius),
            border: Border.all(
                width: AppRules.hairline, color: _c(AppPalette.sand6)),
            boxShadow: [
              BoxShadow(
                color: _c(AppPalette.sand12).withValues(alpha: 0.22),
                blurRadius: 48,
                offset: const Offset(0, 18),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(title, style: _txt(20, 600, _c(AppPalette.sand12))),
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                              width: AppRules.hairline,
                              color: _c(AppPalette.sand6)),
                        ),
                        child: Text('关闭',
                            style: _txt(12, 500, _c(AppPalette.sand11))),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                child,
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// 通用确认浮卡，破坏性操作统一走它。
/// 定位不可用时的说明卡：说清是哪一环卡住，并给一个能直接跳过去的口子。
class _LocationDialog extends StatelessWidget {
  final String title;
  final String body;
  final String? actionLabel;

  const _LocationDialog({
    required this.title,
    required this.body,
    required this.actionLabel,
  });

  @override
  Widget build(BuildContext context) {
    final action = actionLabel;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: _c(AppPalette.sand1),
              borderRadius: BorderRadius.circular(AppRules.dialogRadius),
              border: Border.all(
                  width: AppRules.hairline, color: _c(AppPalette.sand6)),
              boxShadow: [
                BoxShadow(
                  color: _c(AppPalette.sand12).withValues(alpha: 0.22),
                  blurRadius: 48,
                  offset: const Offset(0, 18),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(title, style: _txt(17, 600, _c(AppPalette.sand12))),
                const SizedBox(height: 8),
                Text(body,
                    style: _txt(13, 400, _c(AppPalette.sand11))
                        .copyWith(height: 1.6)),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _Pill(
                        label: '知道了',
                        filled: false,
                        onTap: () => Navigator.pop(context, false),
                      ),
                    ),
                    if (action != null) ...[
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Pill(
                          label: action,
                          filled: true,
                          onTap: () => Navigator.pop(context, true),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ConfirmDialog extends StatelessWidget {
  final String title;
  final String body;
  final String confirmLabel;

  const _ConfirmDialog({
    required this.title,
    required this.body,
    required this.confirmLabel,
  });

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: _c(AppPalette.sand1),
                borderRadius: BorderRadius.circular(AppRules.dialogRadius),
                border: Border.all(
                    width: AppRules.hairline, color: _c(AppPalette.sand6)),
                boxShadow: [
                  BoxShadow(
                    color: _c(AppPalette.sand12).withValues(alpha: 0.22),
                    blurRadius: 48,
                    offset: const Offset(0, 18),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(title, style: _txt(18, 600, _c(AppPalette.sand12))),
                  const SizedBox(height: 6),
                  Text(body,
                      style: _txt(13, 400, _c(AppPalette.sand11))
                          .copyWith(height: 1.5)),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _Pill(
                          label: '取消',
                          filled: false,
                          onTap: () => Navigator.pop(context, false),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _Pill(
                          label: confirmLabel,
                          filled: true,
                          danger: true,
                          onTap: () => Navigator.pop(context, true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

/// 改每日目标：直接输入公里数，也可以点 3 / 5 / 10 快速填。
class _TargetDialog extends StatefulWidget {
  final double initialKm;

  const _TargetDialog({required this.initialKm});

  @override
  State<_TargetDialog> createState() => _TargetDialogState();
}

class _TargetDialogState extends State<_TargetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialKm == widget.initialKm.roundToDouble()
        ? widget.initialKm.toStringAsFixed(0)
        : widget.initialKm.toStringAsFixed(2),
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double? _value() {
    final v = double.tryParse(_controller.text.trim());
    if (v == null || !v.isFinite || v < 0.5 || v > 100) return null;
    return v;
  }

  void _save() {
    final v = _value();
    if (v == null) {
      setState(() => _error = '请输入 0.5 到 100 之间的公里数');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomCenter,
        child: SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                12, 12, 12, 12 + MediaQuery.viewInsetsOf(context).bottom),
            child: SingleChildScrollView(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 340),
                child: Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: _c(AppPalette.sand1),
                    borderRadius: BorderRadius.circular(AppRules.dialogRadius),
                    border: Border.all(
                        width: AppRules.hairline, color: _c(AppPalette.sand6)),
                    boxShadow: [
                      BoxShadow(
                        color: _c(AppPalette.sand12).withValues(alpha: 0.22),
                        blurRadius: 48,
                        offset: const Offset(0, 18),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('每日目标', style: _txt(18, 600, _c(AppPalette.sand12))),
                      const SizedBox(height: 4),
                      Text('随时可以改，只用来对照今天的进度',
                          style: _txt(12, 500, _c(AppPalette.sand11))),
                      const SizedBox(height: 14),
                      TextField(
                        controller: _controller,
                        autofocus: true,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        textInputAction: TextInputAction.done,
                        onSubmitted: (_) => _save(),
                        onChanged: (_) {
                          if (_error != null) setState(() => _error = null);
                        },
                        style: _num(28, 600, AppPalette.sand12),
                        decoration: InputDecoration(
                          suffixText: 'km',
                          suffixStyle: _txt(14, 500, _c(AppPalette.sand11)),
                          filled: true,
                          fillColor: _c(AppPalette.sand2),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          enabledBorder: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(AppRules.fieldRadius),
                            borderSide: BorderSide(
                                width: AppRules.hairline,
                                color: _c(AppPalette.sand6)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius:
                                BorderRadius.circular(AppRules.fieldRadius),
                            borderSide: BorderSide(
                                width: 1, color: _c(AppPalette.accent)),
                          ),
                        ),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 6),
                        Text(_error!,
                            style: _txt(12, 500, _c(AppPalette.red11))),
                      ],
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          for (final km in const [3.0, 5.0, 10.0])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Pressable(
                                onTap: () {
                                  _controller.text = km.toStringAsFixed(0);
                                  setState(() => _error = null);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: _c(AppPalette.sand2),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        width: AppRules.hairline,
                                        color: _c(AppPalette.sand6)),
                                  ),
                                  child: Text('${km.toStringAsFixed(0)} km',
                                      style: _num(12, 600, AppPalette.sand11)),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: _Pill(
                              label: '取消',
                              filled: false,
                              onTap: () => Navigator.pop(context),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _Pill(
                              label: '保存',
                              filled: true,
                              onTap: _save,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

class _ResultDialog extends StatelessWidget {
  final WorkoutSession session;
  final VoidCallback onSave;

  const _ResultDialog({required this.session, required this.onSave});

  @override
  Widget build(BuildContext context) => _dialogShell(
        context,
        title: '完成数据',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('${(session.distanceMeters / 1000).toStringAsFixed(2)} km',
                    style: _num(28, 600, AppPalette.sand12)),
                const Spacer(),
                Text(_clock(session.elapsed),
                    style: _num(20, 600, AppPalette.sand12)),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: MediaQuery.sizeOf(context).height < 700 ? 112 : 148,
              child: TerrainMap(points: session.points),
            ),
            const SizedBox(height: 18),
            _StatBar(
              card: false,
              cells: [
                _StatCell(
                    icon: DailyGlyph.pace,
                    label: '配速',
                    value: session.averagePaceLabel),
                _StatCell(
                    icon: DailyGlyph.energy,
                    label: '消耗',
                    value: '${session.calories}'),
                _StatCell(
                    icon: DailyGlyph.route,
                    label: '轨迹点',
                    value: '${session.points.length}'),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text('分段配速', style: _txt(14, 600, _c(AppPalette.sand12))),
                const Spacer(),
                Text('每公里', style: _txt(12, 500, _c(AppPalette.sand11))),
              ],
            ),
            const SizedBox(height: 14),
            _SplitBars(seconds: [for (final s in session.splits) s.seconds]),
            const SizedBox(height: 20),
            _Pill(
                label: '保存图片到手机',
                icon: DailyGlyph.download,
                filled: true,
                onTap: onSave),
          ],
        ),
      );
}

class _SessionDialog extends StatelessWidget {
  final WorkoutSession session;
  final VoidCallback onSave;
  final VoidCallback onDelete;

  const _SessionDialog({
    required this.session,
    required this.onSave,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) => _dialogShell(
        context,
        title: '${session.startTime.month}月${session.startTime.day}日 跑步',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: MediaQuery.sizeOf(context).height < 700 ? 112 : 148,
              child: TerrainMap(points: session.points),
            ),
            const SizedBox(height: 18),
            _StatBar(
              cells: [
                _StatCell(
                    icon: DailyGlyph.route,
                    label: '距离',
                    value:
                        '${(session.distanceMeters / 1000).toStringAsFixed(2)} km'),
                _StatCell(
                    icon: DailyGlyph.clock,
                    label: '用时',
                    value: _clock(session.elapsed)),
                _StatCell(
                    icon: DailyGlyph.pace,
                    label: '配速',
                    value: session.averagePaceLabel),
              ],
            ),
            const SizedBox(height: 14),
            _SplitBars(seconds: [for (final s in session.splits) s.seconds]),
            const SizedBox(height: 20),
            _Pill(
                label: '保存图片到手机',
                icon: DailyGlyph.download,
                filled: true,
                onTap: onSave),
            const SizedBox(height: 8),
            _Pill(
                label: '删除这条记录',
                icon: DailyGlyph.trash,
                filled: false,
                danger: true,
                onTap: onDelete),
          ],
        ),
      );
}
