import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:daily_run/domain/models.dart';
import 'package:daily_run/widgets/run_share_card.dart';
import 'package:daily_run/widgets/terrain.dart';
import 'package:daily_run/widgets/track_path.dart';
import 'package:flutter_test/flutter_test.dart';

const track = [
  (28, 76),
  (25, 70),
  (24, 63),
  (27, 58),
  (35, 55),
  (37, 51),
  (36, 45),
  (32, 40),
  (33, 34),
  (38, 30),
  (46, 28),
  (51, 23),
  (60, 22),
  (67, 25),
  (72, 30),
  (74, 36),
  (71, 44),
  (66, 51),
  (65, 58),
  (59, 64),
  (57, 70),
  (51, 75),
  (45, 74),
  (40, 70),
  (37, 68),
  (34, 67)
];
final start = DateTime(2026, 12, 11, 8, 20);
final points = [
  for (final (i, (east, south)) in track.indexed)
    TrackPoint(
        seq: i,
        lat: 31.2 - south * .00048,
        lng: 120.7 + east * .00061,
        ts: start.add(Duration(seconds: i * 70)),
        accuracyMeters: 5)
];

int pixel(ByteData data, int width, int x, int y) =>
    data.getUint32((y * width + x) * 4);

Future<ui.Image> renderMap(List<TrackPoint> points, {bool live = true}) async {
  const size = ui.Size(360, 228);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.scale(2);
  canvas.clipRRect(ui.RRect.fromRectAndRadius(
      ui.Offset.zero & size, const ui.Radius.circular(18)));
  TerrainPainter(points: points, track: true, live: live).paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(720, 456);
  picture.dispose();
  return image;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('正式导出跨过地图边缘的烟花，并且仅在达标时显示', () async {
    const elapsed = Duration(minutes: 31, seconds: 26);
    final session = WorkoutSession(
        id: 'sample',
        startTime: start,
        endTime: start.add(elapsed),
        elapsed: elapsed,
        distanceMeters: 5240,
        points: points);
    for (final goalReached in [true, false]) {
      final png = await renderShareCardPng(session,
          dateLabel: '12月11日 周五',
          summary: (
            goalReached: goalReached,
            monthLabel: '本月累计',
            monthRuns: 6,
            monthMeters: 27680.0
          ));
      final codec = await ui.instantiateImageCodec(png);
      final image = (await codec.getNextFrame()).image;
      expect((image.width, image.height), (1500, 2880));
      final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      expect(pixel(raw, image.width, 616 * 2, 384 * 2),
          goalReached ? 0xECAA43FF : isNot(0xECAA43FF));
      expect(pixel(raw, image.width, 639 * 2, 502 * 2),
          goalReached ? 0x429F92FF : isNot(0x429F92FF));
      expect(pixel(raw, image.width, 55 * 2, 440 * 2),
          goalReached ? 0xFFE5B7FF : isNot(0xFFE5B7FF));
      image.dispose();
      codec.dispose();
    }
  });

  test('保存图等比投影让垂直或重合的定位点居中', () {
    final north = TrackPoint(
        seq: 99,
        lat: points.first.lat + .001,
        lng: points.first.lng,
        ts: start,
        accuracyMeters: 5);
    final vertical = projectTrack(
        [points.first, north], const ui.Size(400, 300),
        preserveAspectRatio: true);
    expect(vertical.points.map((p) => p.dx), everyElement(200.0));
    expect(vertical.start!.dy, greaterThan(vertical.end!.dy));
    final stationary = projectTrack(
        [points.first, points.first], const ui.Size(400, 300),
        preserveAspectRatio: true);
    expect(stationary.points, everyElement(const ui.Offset(200, 150)));
  });

  test('跑中地图显示实际轨迹，单点和空图也能绘制', () async {
    for (final livePoints in [
      points.take(15).toList(),
      points.take(1).toList(),
      <TrackPoint>[]
    ]) {
      final image = await renderMap(livePoints);
      expect((image.width, image.height), (720, 456));
      final data =
          (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      var runnerAndRoutePixels = 0;
      var startLabelPixels = 0;
      for (var i = 0; i < data.lengthInBytes; i += 4) {
        final rgba = data.getUint32(i);
        if (rgba == 0x0D74CEFF) runnerAndRoutePixels++;
        if (rgba == 0xFEFFFCFF) startLabelPixels++;
      }
      expect(runnerAndRoutePixels, livePoints.isEmpty ? 0 : greaterThan(40));
      expect(startLabelPixels, livePoints.isEmpty ? 0 : greaterThan(80));
      image.dispose();
    }
    final staticMap = await renderMap(points, live: false);
    final staticBytes =
        (await staticMap.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    expect(
        List.generate(staticBytes.lengthInBytes ~/ 4,
                (i) => staticBytes.getUint32(i * 4))
            .where((pixel) => pixel == 0xFEFFFCFF),
        isEmpty);
    staticMap.dispose();
  });
}
