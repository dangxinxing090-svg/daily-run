/// Reports each completed kilometer of the current workout once, using the
/// confirmed distance even when multiple location fixes arrive together.
class KilometerProgress {
  int _last = 0;

  List<int> advance(double confirmedMeters) {
    final completed = (confirmedMeters / 1000).floor();
    if (completed <= _last) return const [];
    final crossed = [for (var km = _last + 1; km <= completed; km++) km];
    _last = completed;
    return crossed;
  }
}
