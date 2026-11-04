/// Indian Standard Time helpers.
///
/// All timestamps are stored as UTC epoch milliseconds; this class turns
/// them into IST (UTC+05:30, no daylight saving) for display, for "today"
/// boundaries and for the date/time the assistant is told about. It does
/// not depend on the phone's time-zone setting, so memory behaves the
/// same on devices or emulators left on UTC.
class IstTime {
  IstTime._();

  static const offset = Duration(hours: 5, minutes: 30);
  static const label = 'IST';

  static const _weekdays = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday',
    'Sunday',
  ];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// IST wall-clock fields for [epochMs], packed into a UTC [DateTime] so
  /// `.year/.month/.day/.hour/.minute` read as IST.
  static DateTime wall(int epochMs) =>
      DateTime.fromMillisecondsSinceEpoch(epochMs, isUtc: true).add(offset);

  static int get nowMs => DateTime.now().millisecondsSinceEpoch;

  /// Current IST wall-clock time.
  static DateTime now() => wall(nowMs);

  /// Epoch ms of 00:00 IST on the day containing [epochMs], shifted by
  /// [dayOffset] days (-1 = yesterday).
  static int startOfDay(int epochMs, {int dayOffset = 0}) {
    final w = wall(epochMs);
    return DateTime.utc(w.year, w.month, w.day + dayOffset)
        .subtract(offset)
        .millisecondsSinceEpoch;
  }

  /// Epoch ms of today's 00:00 IST.
  static int get startOfToday => startOfDay(nowMs);

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// "4:05 PM"
  static String time(int epochMs) {
    final w = wall(epochMs);
    final h = w.hour % 12 == 0 ? 12 : w.hour % 12;
    return '$h:${_two(w.minute)} ${w.hour < 12 ? 'AM' : 'PM'}';
  }

  /// "4 Nov 2026"
  static String date(int epochMs) {
    final w = wall(epochMs);
    return '${w.day} ${_months[w.month - 1]} ${w.year}';
  }

  /// "Wednesday, 4 Nov 2026, 4:05 PM IST"
  static String full(int epochMs) =>
      '${_weekdays[wall(epochMs).weekday - 1]}, ${date(epochMs)}, '
      '${time(epochMs)} $label';

  /// Compact stamp for lists: "4:05 PM" today, "Yesterday 4:05 PM",
  /// otherwise "4 Nov, 4:05 PM".
  static String short(int epochMs) {
    final today = startOfToday;
    if (epochMs >= today) return time(epochMs);
    if (epochMs >= startOfDay(nowMs, dayOffset: -1)) {
      return 'Yesterday ${time(epochMs)}';
    }
    final w = wall(epochMs);
    return '${w.day} ${_months[w.month - 1]}, ${time(epochMs)}';
  }

  /// "HH:mm:ss" (24 h) — debug log lines.
  static String clock(int epochMs) {
    final w = wall(epochMs);
    return '${_two(w.hour)}:${_two(w.minute)}:${_two(w.second)}';
  }
}
