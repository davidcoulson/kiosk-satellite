import 'package:flutter_test/flutter_test.dart';
import 'package:kiosk_satellite/managers/calendar/calendar_model.dart';
import 'package:kiosk_satellite/ui/native_dashboard/home_cards.dart';

/// The room code a class carries in its title: "RM 00109", "RM CAE 00120",
/// "00170rm".
const roomCode = r'\brm\s+([a-z]{2,4}\s+)?\d{3,5}\b|\b\d{3,5}rm\b';

CalendarEvent event(String summary, List<String> calendars) => CalendarEvent(
  summary: summary,
  start: DateTime(2026, 12, 8, 9),
  end: DateTime(2026, 12, 8, 10),
  allDay: false,
  calendars: calendars,
);

void main() {
  test('a calendar hides the classes its pattern matches', () {
    final hide = {'calendar.jack': RegExp(roomCode, caseSensitive: false)};
    final kept = withoutExcluded([
      for (final s in [
        'Math Lecture RM 00109',
        'Engineering Computing & Problem Solving Lab RM ATB 00114',
        'Global Architectural History I RM CAE 00120',
        'Statics arc 00170rm',
        'KSU Fall Finals',
        'Engineering computing final exam - any 102',
        'Statics final exam',
      ])
        event(s, ['calendar.jack']),
    ], hide);
    expect(kept.map((e) => e.summary), [
      'KSU Fall Finals',
      'Engineering computing final exam - any 102',
      'Statics final exam',
    ]);
  });

  test('an event on another calendar too stays there', () {
    final hide = {'calendar.jack': RegExp(roomCode, caseSensitive: false)};
    final kept = withoutExcluded([
      event('Campus tour RM 00101', ['calendar.jack', 'calendar.david']),
    ], hide);
    expect(kept.single.calendars, ['calendar.david']);
  });
}
