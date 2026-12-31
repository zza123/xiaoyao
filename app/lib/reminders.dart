import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as zones;
import 'package:timezone/timezone.dart' as tz;
import 'domain.dart';
import 'store.dart';
import 'forecast.dart';

class QuietHours {
  final int start, end;
  const QuietHours(this.start, this.end);
  bool includes(int minute) => start < end
      ? minute >= start && minute < end
      : minute >= start || minute < end;
  static QuietHours? parse(String? text) {
    final parts = text?.split('-');
    if (parts == null || parts.length != 2) return null;
    final a = int.tryParse(parts.first), b = int.tryParse(parts.last);
    if (a == null ||
        b == null ||
        a == b ||
        a < 0 ||
        a >= 1440 ||
        b < 0 ||
        b >= 1440) {
      return null;
    }
    return QuietHours(a, b);
  }
}

class ReminderService {
  final plugin = FlutterLocalNotificationsPlugin();
  bool ready = false;
  Future<void> init() async {
    zones.initializeTimeZones();
    final zone = await FlutterTimezone.getLocalTimezone();
    tz.setLocalLocation(tz.getLocation(zone.identifier));
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('@drawable/ic_reminder'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    ready = true;
  }

  AndroidFlutterLocalNotificationsPlugin? get android => plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  Future<void> request() async {
    if (!ready) await init();
    if (Platform.isAndroid) {
      await android?.requestNotificationsPermission();
      if (!(await android?.canScheduleExactNotifications() ?? false)) {
        await android?.requestExactAlarmsPermission();
      }
    } else {
      await plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
  }

  static const details = NotificationDetails(
    android: AndroidNotificationDetails(
      'medication_v1',
      '用药提醒',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(presentAlert: true, presentSound: true),
  );
  Future<void> test() async {
    if (!ready) await init();
    await plugin.show(0, '小药助手', '这是一条测试通知，请核对声音和锁屏显示。', details);
  }

  static const silent = NotificationDetails(
    android: AndroidNotificationDetails(
      'medication_quiet_v1',
      '安静时段提醒',
      importance: Importance.low,
      priority: Priority.low,
      playSound: false,
      enableVibration: false,
    ),
    iOS: DarwinNotificationDetails(presentAlert: true, presentSound: false),
  );
  static const quietOffset = 200000000;
  static const testId = 1;
  Future<DateTime> lockTest() async {
    if (!ready) await init();
    if (Platform.isAndroid &&
        await android?.areNotificationsEnabled() == false) {
      throw const FormatException('请先开启通知权限');
    }
    final exact =
        !Platform.isAndroid ||
        await android?.canScheduleExactNotifications() == true;
    final when = tz.TZDateTime.now(tz.local).add(const Duration(minutes: 1));
    await plugin.zonedSchedule(
      testId,
      '小药助手',
      '锁屏测试通知，请返回应用记录是否收到。',
      when,
      details,
      androidScheduleMode: exact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle,
    );
    return when;
  }

  Future<String> schedule(MedicineStore store) async {
    if (!ready) await init();
    final zone = await FlutterTimezone.getLocalTimezone();
    if (zone.identifier != tz.local.name) {
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    }
    final exact =
        !Platform.isAndroid ||
        (await android?.canScheduleExactNotifications() ?? false);
    final enabled = Platform.isAndroid
        ? await android?.areNotificationsEnabled()
        : null;
    final plans = (await store.db.rawQuery(
      'SELECT p.*,m.repeats,m.interval FROM plan p JOIN medicine m ON m.id=p.medicine LEFT JOIN stopped s ON p.id=s.plan WHERE s.plan IS NULL',
    )).map(Plan.from).toList();
    final now = tz.TZDateTime.now(tz.local);
    final snoozes = await store.db.query(
      'snooze',
      where: 'day=?',
      whereArgs: [dateKey(now)],
    );
    final deferred = {
      for (final item in snoozes)
        item['plan']: tz.TZDateTime.from(
          DateTime.parse(item['until'] as String),
          tz.local,
        ),
    };
    final recorded = (await store.db.query(
      'intake',
      where: 'revoked IS NULL AND day>=?',
      whereArgs: [dateKey(now)],
    )).map((r) => "${r['plan']}/${r['day']}").toSet();
    final pauses = await store.db.query(
      'pause',
      where: 'finish>=?',
      whereArgs: [dateKey(now)],
    );
    final rules = await store.db.query(
      'preference',
      where: "name LIKE 'quiet:%'",
    );
    final quiet = <int, QuietHours>{};
    for (final rule in rules) {
      final hours = QuietHours.parse(rule['value'] as String);
      final id = int.tryParse((rule['name'] as String).substring(6));
      if (id != null && hours != null) quiet[id] = hours;
    }
    final times = buildSlots(
      now,
      plans,
      recorded,
      deferred,
      pauses: pauses,
      quiet: quiet,
    );
    final stockTimes = stockAlerts(now, (await supplies(store, now)).values);
    final reserved = (stockTimes.keys.toList()..sort()).take(4).toList();
    final keys = [
      ...(times.keys.toList()..sort((a, b) => times[a]!.compareTo(times[b]!)))
          .take(60 - reserved.length),
      ...reserved,
    ];
    times.addAll(stockTimes);
    final previous = await store.get('exact');
    final pending = (await plugin.pendingNotificationRequests())
        .map((r) => r.id)
        .toSet();
    for (final id in pending.difference(keys.toSet())) {
      if (id == testId) continue;
      await plugin.cancel(id);
    }
    for (final id in keys) {
      if (pending.contains(id) && previous == exact.toString()) continue;
      await plugin.zonedSchedule(
        id,
        '小药助手',
        stockTimes.containsKey(id)
            ? '请查看药箱中的补药清单与有效期。'
            : '请核对今日用药记录，确认后可停止该项后续提醒。',
        times[id]!,
        id >= quietOffset ? silent : details,
        androidScheduleMode: exact
            ? AndroidScheduleMode.exactAllowWhileIdle
            : AndroidScheduleMode.inexactAllowWhileIdle,
      );
    }
    await store.set('exact', exact.toString());
    if (enabled == false) return '通知权限未开启，请前往设置';
    if (keys.isEmpty) return '当前没有待排程的提醒';
    final last =
        times[keys.where((id) => !stockTimes.containsKey(id)).lastOrNull ??
            keys.last]!;
    return '${exact ? "" : "未获精确权限，时间可能延迟。"}提醒排至 ${dateKey(last)} ${clockText(last)}，请在此前打开应用续排。';
  }

  static Map<int, tz.TZDateTime> stockAlerts(
    tz.TZDateTime now,
    Iterable<Supply> summaries,
  ) {
    final result = <int, tz.TZDateTime>{};
    void add(DateTime day) {
      var at = tz.TZDateTime(now.location, day.year, day.month, day.day, 9);
      if (!at.isAfter(now)) {
        at = tz.TZDateTime(now.location, now.year, now.month, now.day + 1, 9);
      }
      if (days(at, now) <= 62) {
        result[100000000 + at.millisecondsSinceEpoch ~/ 60000] = at;
      }
    }

    for (final summary in summaries) {
      final need = summary.alert(now);
      if (need != null) add(need);
      if (summary.expiry != null) {
        final end = DateTime.parse(summary.expiry!);
        for (final n in [90, 30, 7, 0]) {
          final d = nextDay(end, -n);
          if (days(d, now) >= 0) add(d);
        }
      }
    }
    return result;
  }

  static Map<int, tz.TZDateTime> buildSlots(
    tz.TZDateTime now,
    List<Plan> plans,
    Set<String> recorded,
    Map<Object?, tz.TZDateTime> deferred, {
    List<Row> pauses = const [],
    Map<int, QuietHours> quiet = const {},
  }) {
    final times = <int, tz.TZDateTime>{};
    for (var n = 0; n < 62 && times.length < 80; n++) {
      final day = nextDay(now, n);
      for (final p in plans) {
        if (!p.applies(day) ||
            recorded.contains(p.key(day)) ||
            onPause(pauses, p.id, day)) {
          continue;
        }
        for (var i = 0; i <= p.repeats; i++) {
          final delayed = n == 0 ? deferred[p.id] : null;
          final t =
              (delayed ??
                      tz.TZDateTime(
                        now.location,
                        day.year,
                        day.month,
                        day.day,
                        p.minute ~/ 60,
                        p.minute % 60,
                      ))
                  .add(Duration(minutes: i * p.interval));
          if (!t.isAfter(now) || dateKey(t) != dateKey(day)) continue;
          final id = t.millisecondsSinceEpoch ~/ 60000;
          if (quiet[p.medicine]?.includes(t.hour * 60 + t.minute) == true) {
            if (!times.containsKey(id)) times[id + quietOffset] = t;
          } else {
            times.remove(id + quietOffset);
            times[id] = t;
          }
        }
      }
    }
    return times;
  }
}
