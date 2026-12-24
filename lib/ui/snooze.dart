import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/strings.dart';

DateTime _day(DateTime now, int days, [int hour = 0]) => DateTime(now.year, now.month, now.day + days, hour);

/// 现在可选的提醒时间，已经过去的“今晚”不列。
List<(String, DateTime)> snoozeChoices(Strings strings, DateTime now) => [
  (strings.snoozeHour, now.add(const Duration(hours: 1))),
  if (_day(now, 0, 20) case final tonight when tonight.isAfter(now)) (strings.snoozeTonight, tonight),
  (strings.snoozeTomorrow, _day(now, 1, 9)),
  (strings.snoozeMonday, _day(now, 8 - now.weekday, 9)),
];

/// 提醒时间，例如“20:00”“明天 09:00”“周一 09:00”，一周以后写日期。
String snoozeText(Strings strings, DateTime at, DateTime now) {
  final time = DateFormat('HH:mm').format(at);
  if (at.isBefore(_day(now, 1))) return time;
  if (at.isBefore(_day(now, 2))) return strings.tomorrowAt(time);
  final day = at.isBefore(_day(now, 7)) ? DateFormat.E(strings.localeName) : DateFormat.MMMd(strings.localeName);
  return '${day.format(at)} $time';
}

/// 依次选日期和时间，中途取消时返回 null。
Future<DateTime?> pickSnoozeTime(BuildContext context) async {
  final start = DateTime.now().add(const Duration(hours: 1));
  final date = await showDatePicker(
    context: context,
    initialDate: start,
    firstDate: DateTime.now(),
    lastDate: start.add(const Duration(days: 365)),
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(start));
  return time == null ? null : DateTime(date.year, date.month, date.day, time.hour, time.minute);
}
