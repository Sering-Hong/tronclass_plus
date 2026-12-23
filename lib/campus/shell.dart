import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:uuid/uuid.dart';
import '../auth/auth_controller.dart';
import '../data/changke_client.dart';
import '../data/get_storage.dart';
import '../data/model/tron_class/rollcalls_response/rollcalls_response.dart';
import '../data/service/tronclass.dart';
import '../routes.dart';
import '../tronclass/location/campus_location_dialogs.dart';
import '../tronclass/location/location_manager_controller.dart';
import '../tronclass/tronclass.dart';
import 'check_in.dart';
import '../tronclass/radar_rollcalls/radar_rollcalls_page.dart';
import 'planner.dart';
import 'editor.dart';
import 'week_grid.dart';
import 'timetable_import.dart';
import 'timetable_import_page.dart';
import 'reminder_card.dart';

class CampusShell extends StatelessWidget {
  const CampusShell({super.key});
  @override
  Widget build(BuildContext context) {
    final auth = Get.put(AuthController());
    return Obx(() {
      final loggedIn = auth.isLoggedIn.value;
      final orgName = auth.orgName.value;
      final accountLabel = auth.accountLabel.value;
      final client = ChangkeClient.instance;
      return _Dashboard(
        client,
        key: ValueKey((client, loggedIn, orgName, accountLabel)),
      );
    });
  }
}

class _Dashboard extends StatefulWidget {
  final ChangkeClient client;
  const _Dashboard(this.client, {super.key});
  @override
  State<_Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<_Dashboard> with WidgetsBindingObserver {
  static const channel = MethodChannel('campus/reminders');
  static _DashboardState? _channelOwner;
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  Future<void> openReminders({int? targetRollcallId}) async {
    if (!current) return;
    if (mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
    if (editing) {
      await Future<void>.delayed(Duration.zero);
    }
    if (!current || editing) return;
    setState(() => page = 2);
    await refresh();
    if (!current || editing || page != 2 || targetRollcallId == null) return;
    if (failure != null) return;
    Rollcalls? target;
    for (final row in tasks ?? const <Rollcalls>[]) {
      if (row.rollcallId == targetRollcallId && !finished(row)) {
        target = row;
        break;
      }
    }
    if (target != null && canAnswer(target, requireActive: false)) {
      await openTask(target, requireActive: false);
    } else if (target == null && mounted) {
      message('该签到任务已结束或已完成');
    }
  }

  Future<void> register() async {
    if (!android || !current) return;
    _channelOwner = this;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'open') {
        final parsed = parseReminderOpenPayload(call.arguments ?? true);
        if (parsed.shouldOpen) {
          unawaited(openReminders(targetRollcallId: parsed.rollcallId));
        }
      }
    });
    try {
      final initial = await channel.invokeMethod<dynamic>('initial');
      final parsed = parseReminderOpenPayload(initial);
      if (parsed.shouldOpen) {
        unawaited(openReminders(targetRollcallId: parsed.rollcallId));
      }
    } on PlatformException {
      message('无法读取提醒入口');
    } on MissingPluginException {
      message('当前安装包不支持系统提醒');
    }
  }

  Future<void> _cancelNativeReminders() async {
    if (!android) return;
    try {
      await channel.invokeMethod<bool>('cancelAll');
    } on PlatformException {
      // 忽略通知清理失败
    } on MissingPluginException {
      // 旧构建或测试环境未注册 cancelAll
    }
  }

  Future<void> enable(bool value) async {
    if (!current) return;
    var notificationGranted = false;
    if (value && android) {
      try {
        var grant = await Permission.notification.status;
        if (!grant.isGranted) {
          grant = await Permission.notification.request();
        }
        notificationGranted = grant.isGranted;
        if (!grant.isGranted && mounted) {
          final needsSettings = grant.isPermanentlyDenied;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                needsSettings ? '通知权限已关闭，请在系统设置中开启' : '通知权限未开启，签到提醒将只显示应用内提示',
              ),
              action: needsSettings
                  ? SnackBarAction(
                      label: '去设置',
                      onPressed: () {
                        unawaited(openAppSettings());
                      },
                    )
                  : null,
            ),
          );
        }
      } on PlatformException {
        message('系统通知不可用，将使用应用内提示');
      }
    }
    if (!current) return;
    plan.alerts = value;
    await commit(plan);
    if (!current) return;
    if (value && android && notificationGranted) {
      message('签到提醒已开启，有任务时会发送到系统通知栏');
    }
    if (value) await refresh();
  }

  late final client = widget.client;
  late final keyName = accountKey(client.orgKey, client.username);
  late Planner plan;
  int page = 0;
  bool busy = false,
      broken = false,
      editing = false,
      active = true,
      weekly = true;
  bool weekends = false;
  DateTime day = DateUtils.dateOnly(DateTime.now());
  String? failure;
  List<Rollcalls>? tasks;
  Timer? _pollTimer;
  Future<void>? _refreshFuture;
  bool get current =>
      mounted && client == ChangkeClient.instance && client.isLoggedIn;
  @override
  void initState() {
    super.initState();
    try {
      plan = Planner.read(getStorage.read<String>(keyName));
    } catch (_) {
      broken = true;
      plan = Planner();
    }
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) register();
    });
    _scheduleNextPoll();
  }

  void _scheduleNextPoll() {
    _pollTimer?.cancel();
    if (!mounted) return;
    final delay = ReminderPollingPolicy.nextInterval(plan, DateTime.now());
    _pollTimer = Timer(delay, _onPollTick);
  }

  void _onPollTick() {
    if (!mounted) return;
    _scheduleNextPoll();
    // 后台进程存活且开启签到提醒时按自适应间隔检查并推送通知；
    // 未开启提醒且处于后台时不触发无意义刷新；前台位于子页面时暂不打扰。
    if (!current || broken || editing) return;
    if (!active && !plan.alerts) return;
    if (active && ModalRoute.of(context)?.isCurrent != true) return;
    if (active) setState(() {});
    if (plan.alerts) {
      unawaited(refresh());
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (android) {
      if (identical(_channelOwner, this)) {
        _channelOwner = null;
        channel.setMethodCallHandler(null);
      }
      if (!client.isLoggedIn || client != ChangkeClient.instance) {
        unawaited(_cancelNativeReminders());
      }
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active && current) {
      _scheduleNextPoll();
      if (page == 2) unawaited(refresh());
    }
  }

  void message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> commit(Planner next) async {
    if (!current || broken) return;
    setState(() => plan = next);
    _scheduleNextPoll();
    try {
      await getStorage.write(keyName, next.encode());
    } catch (_) {
      message('写入失败，修改可能无法保留');
    }
  }

  Future<void> edit(Lesson l, [int tab = 0]) async {
    if (editing || !current) return;
    editing = true;
    try {
      final draft = Planner.read(plan.encode());
      final result = await Navigator.of(context).push<Planner>(
        MaterialPageRoute(builder: (_) => CourseEditor(draft, l, tab: tab)),
      );
      if (result != null && current) await commit(result);
    } finally {
      editing = false;
    }
    if (page == 2 && current) await refresh();
  }

  void add({Lesson? copy, Rollcalls? remote, Lesson? sample}) {
    final id = const Uuid().v4();
    final timing = sample ?? copy;
    final when = remote == null ? day : DateTime.now();
    final start = DateTime(
      when.year,
      when.month,
      when.day,
      timing?.start.hour ?? 8,
      timing?.start.minute ?? 0,
    );
    edit(
      Lesson(
        id,
        copy?.course ?? (remote == null ? id : 'tc:${remote.courseId}'),
        copy?.name ??
            (remote?.courseTitle.trim().isNotEmpty == true
                ? remote!.courseTitle
                : '新课程'),
        copy?.room ?? '',
        timing?.period ?? '1–2 节',
        start,
        start.add(
          timing == null
              ? const Duration(minutes: 100)
              : timing.end.difference(timing.start),
        ),
      ),
    );
  }

  String? method(Rollcalls t) =>
      kind(t.isRadar, t.isNumber, t.type == 'qr_rollcall' ? 'qr' : t.source);
  Future<void> refresh() {
    final inflight = _refreshFuture;
    if (inflight != null) return inflight;
    if (!current || busy || broken || editing) return Future<void>.value();
    final future = _runRefresh();
    _refreshFuture = future;
    future.whenComplete(() {
      if (identical(_refreshFuture, future)) {
        _refreshFuture = null;
      }
    });
    return future;
  }

  Future<void> _runRefresh() async {
    if (!current || busy || broken || editing) return;
    setState(() {
      busy = true;
      failure = null;
    });
    try {
      final result = await TronClassService.getRollcalls(
        client.dio,
      ).timeout(const Duration(seconds: 20));
      if (!current || editing) return;
      final rows = {
        for (final t in result.rollcalls)
          if (t.rollcallId > 0 &&
              !t.isExpired &&
              t.rollcallStatus == 'in_progress')
            t.rollcallId: t,
      }.values.toList();
      rows.sort(
        (a, b) => (a.status == 'pending' ? 0 : 1).compareTo(
          b.status == 'pending' ? 0 : 1,
        ),
      );
      final next = Planner.read(plan.encode());
      final notices = <Rollcalls>[];
      var captured = false;
      for (final t in rows) {
        if (next.capture(
          t.rollcallId,
          t.courseId,
          method(t),
          DateTime.tryParse(t.rollcallTime)?.toLocal(),
        )) {
          captured = true;
        }
        if (next.shouldNotify(t.rollcallId, t.status)) notices.add(t);
      }
      setState(() => tasks = rows);
      if (captured || notices.isNotEmpty) {
        await commit(next);
      }
      for (final t in notices) {
        if (!mounted || !current || !plan.alerts) return;
        final reminder = RollcallReminderCard.fromTask(t, method: method(t));
        if (android) {
          try {
            if (await channel.invokeMethod<bool>(
                  'post',
                  reminder.toChannelArgs(),
                ) ==
                true) {
              continue;
            }
          } on PlatformException {
            // Use the visible in-app fallback below.
          } on MissingPluginException {
            // Older builds have no native channel.
          }
        }
        if (!mounted || !current) return;
        if (!active) continue;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${reminder.title}\n${reminder.body}'),
            action: SnackBarAction(
              label: '查看',
              onPressed: () {
                unawaited(openReminders(targetRollcallId: t.rollcallId));
              },
            ),
          ),
        );
      }
    } catch (_) {
      if (current) setState(() => failure = '无法获取签到，请检查网络或重新登录');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool canAnswer(Rollcalls t, {bool requireActive = true}) =>
      current &&
      (!requireActive || active) &&
      page == 2 &&
      failure == null &&
      tasks?.any(
            (row) =>
                row.rollcallId == t.rollcallId &&
                row.courseId == t.courseId &&
                method(row) == method(t) &&
                !finished(row),
          ) ==
          true;
  bool finished(Rollcalls t) => const {
    'on_call',
    'on_call_fine',
    'present',
    'excused',
    'late',
  }.contains(t.status);
  Future<void> scan([int? expected]) async {
    if (!current) return;
    await Get.toNamed(AppRoute.qrRollcallsPage, arguments: expected);
    if (current) await refresh();
  }

  Future<void> openTask(Rollcalls t, {bool requireActive = true}) async {
    if (!canAnswer(t, requireActive: requireActive)) return;
    switch (method(t)) {
      case '雷达点名':
        await Get.toNamed(
          AppRoute.radarRollcallsPage,
          arguments: RadarRollcallsPageArgs(rollcallId: t.rollcallId),
        );
      case '数字点名':
        final ok = await showModalBottomSheet<bool>(
          context: context,
          isScrollControlled: true,
          isDismissible: false,
          enableDrag: false,
          builder: (_) => NumberEntry(
            course: t.courseTitle,
            send: (code) async {
              if (!canAnswer(t) || !validCode(code)) return false;
              final result = await TronClassService.signNumber(
                client.dio,
                rollcallId: t.rollcallId.toString(),
                numberCode: code,
                deviceId: client.deviceId,
              );
              return current &&
                  result.statusCode == 200 &&
                  result.data?['status'] == 'on_call';
            },
          ),
        );
        if (ok == true && current) message('数字签到成功');
      case '二维码':
        return scan(t.rollcallId);
      default:
        return;
    }
    if (current) await refresh();
  }

  List<Lesson> get ordered =>
      plan.lessons.values.toList()..sort((a, b) => a.start.compareTo(b.start));
  Widget tile(Lesson l) => Card(
    elevation: 0,
    margin: const EdgeInsets.symmetric(vertical: 4),
    color: Color.alphaBlend(
      Colors.primaries[l.course.hashCode % Colors.primaries.length].withValues(
        alpha: .14,
      ),
      Theme.of(context).colorScheme.surface,
    ),
    child: ListTile(
      title: Text(l.name),
      subtitle: Text('${hhmm(l.start)}–${hhmm(l.end)} · ${l.period}　${l.room}'),
      onTap: () => edit(l),
      trailing: IconButton(
        tooltip: '点名记录',
        icon: const Icon(Icons.fact_check_outlined),
        onPressed: () => edit(l, 2),
      ),
    ),
  );
  Widget home() {
    final now = DateTime.now(),
        today = ordered
            .where((l) => DateUtils.isSameDay(l.start, now))
            .toList();
    final next = today.where((l) => l.end.isAfter(now)).firstOrNull;
    final pending = plan.homework.where((h) => !h.done).toList()
      ..sort(
        (a, b) => (a.due ?? DateTime(2200)).compareTo(b.due ?? DateTime(2200)),
      );
    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        Text(
          '${now.month}月${now.day}日　周${"一二三四五六日"[now.weekday - 1]}',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        if (next != null)
          Container(
            margin: const EdgeInsets.only(top: 14, bottom: 6),
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: const LinearGradient(
                colors: [Color(0xff344fb8), Color(0xff5477d9)],
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${next.start.isAfter(now) ? "下一节课" : "上课中"}　·　${hhmm(next.start)}',
                        style: const TextStyle(color: Colors.white),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        next.name,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${next.period}　|　${next.room}',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ],
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () => edit(next, 2),
                  child: const Text('记点名'),
                ),
              ],
            ),
          ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            '今日课程',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          trailing: TextButton(
            onPressed: () => setState(() {
              page = 1;
              weekly = true;
              day = DateUtils.dateOnly(now);
            }),
            child: const Text('整周课表 ›'),
          ),
        ),

        if (today.isEmpty)
          TextButton(
            onPressed: () => setState(() => page = 1),
            child: const Text('今天没有课程 · 查看课表'),
          ),
        ...today.map(tile),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '待交作业 · ${pending.length}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        for (final h in pending)
          Builder(
            builder: (_) {
              final lesson = ordered
                  .where((l) => l.course == h.course)
                  .firstOrNull;
              return ListTile(
                title: Text(h.text),
                subtitle: Text(
                  '${lesson?.name ?? "已移除课程"} · ${h.due == null ? "无截止日期" : dayKey(h.due!)}',
                ),
                onTap: lesson == null ? null : () => edit(lesson, 1),
                leading: Checkbox(
                  value: false,
                  onChanged: (_) {
                    h.done = true;
                    commit(plan);
                  },
                ),
              );
            },
          ),
      ],
    );
  }

  Future<void> createOn(DateTime d, Lesson? sample) async {
    setState(() => day = d);
    final courses = {for (final l in ordered) l.course: l};
    if (courses.isEmpty) {
      add(sample: sample);
      return;
    }
    final id = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('新课程'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
            for (final l in courses.values)
              ListTile(
                title: Text(l.name),
                subtitle: Text('${l.room} · 共享作业和点名统计'),
                onTap: () => Navigator.pop(ctx, l.course),
              ),
          ],
        ),
      ),
    );
    if (id != null && mounted) add(copy: courses[id], sample: sample);
  }

  Future<void> importTimetable() async {
    if (editing || !current) return;
    editing = true;
    try {
      final draft = Planner.read(plan.encode());
      final result = await Navigator.of(context).push<TimetableMergeResult>(
        MaterialPageRoute(
          builder: (_) => TimetableImportPage(
            plan: draft,
            load: () => TimetableImporter.fetch(client.dio),
          ),
        ),
      );
      if (result != null && current) {
        await commit(result.planner);
        if (!current) return;
        setState(() {
          page = 1;
          weekly = true;
          day = DateUtils.dateOnly(DateTime.now());
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(result.summary),
              action: SnackBarAction(
                label: '解析教室',
                onPressed: () {
                  unawaited(_resolveTimetableRooms());
                },
              ),
            ),
          );
        }
      }
    } finally {
      editing = false;
    }
  }

  Future<void> _resolveTimetableRooms() async {
    if (!current) return;
    final locationController = LocationManagerController.ensure();
    final result = await showBatchResolveTimetableRoomsDialog(
      context,
      controller: locationController,
      planner: plan,
      orgScope: client.orgKey,
    );
    if (!mounted || result == null) return;
    message(result.summary);
  }

  Future<void> _exportToClassPulse() async {
    if (!current) return;
    final locationController = LocationManagerController.ensure();
    await showExportCampusBundleDialog(
      context,
      controller: locationController,
      planner: plan,
      orgScope: client.orgKey,
    );
  }

  Widget week() {
    final monday = day.subtract(Duration(days: day.weekday - 1));
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            IconButton(
              onPressed: () => setState(
                () => day = day.subtract(Duration(days: weekly ? 7 : 1)),
              ),
              icon: const Icon(Icons.chevron_left),
            ),
            TextButton(
              onPressed: () async {
                final d = await pickDate(context, day);
                if (mounted && d != null) setState(() => day = d);
              },
              child: Text(dayKey(day)),
            ),
            IconButton(
              onPressed: () =>
                  setState(() => day = day.add(Duration(days: weekly ? 7 : 1))),
              icon: const Icon(Icons.chevron_right),
            ),
          ],
        ),
        Wrap(
          alignment: WrapAlignment.spaceEvenly,
          children: [
            TextButton(
              onPressed: () => setState(() => weekly = !weekly),
              child: Text(weekly ? '切换单日' : '查看整周'),
            ),
            TextButton(
              onPressed: () =>
                  setState(() => day = DateUtils.dateOnly(DateTime.now())),
              child: const Text('今天'),
            ),
            OutlinedButton.icon(
              onPressed: importTimetable,
              icon: const Icon(Icons.download_for_offline_outlined, size: 18),
              label: const Text('导入课表'),
            ),
            OutlinedButton.icon(
              onPressed: _resolveTimetableRooms,
              icon: const Icon(Icons.auto_awesome_outlined, size: 18),
              label: const Text('解析教室'),
            ),
            OutlinedButton.icon(
              onPressed: _exportToClassPulse,
              icon: const Icon(Icons.send_outlined, size: 18),
              label: const Text('传给 ClassPulse'),
            ),
            FilledButton(onPressed: () => add(), child: const Text('＋ 新课')),
          ],
        ),
        if (weekly) ...[
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => setState(() => weekends = !weekends),
              child: Text(weekends ? '隐藏周末' : '显示周末'),
            ),
          ),
          WeekGrid(
            lessons: ordered,
            monday: monday,
            weekends: weekends,
            open: (l) => edit(l),
            select: (d) => setState(() {
              day = d;
              weekly = false;
            }),
            create: createOn,
          ),
        ] else
          for (final d in [day]) ...[
            ListTile(
              title: Text('周${"一二三四五六日"[d.weekday - 1]} · ${d.month}/${d.day}'),
              trailing: IconButton(
                icon: const Icon(Icons.add),
                tooltip: '添加课次',
                onPressed: () async {
                  await createOn(d, null);
                },
              ),
            ),
            ...ordered.where((l) => DateUtils.isSameDay(d, l.start)).map(tile),
          ],
      ],
    );
  }

  Future<void> associate(Rollcalls t) async {
    final candidates = {
      for (final l in ordered)
        if (!l.course.startsWith('tc:')) l.course: l,
    };
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: Text('关联畅课 · ${t.courseTitle}'),
              subtitle: const Text('选中后，同一课程的所有课次和作业都会关联。'),
            ),
            for (final l in candidates.values)
              ListTile(
                title: Text(l.name),
                subtitle: Text('${l.room} · ${l.period}'),
                onTap: () => Navigator.pop(ctx, l.course),
              ),
            ListTile(
              title: const Text('＋ 新建关联课程'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
          ],
        ),
      ),
    );
    if (choice == null || !current) return;
    if (choice.isEmpty) {
      add(remote: t);
      return;
    }
    final next = Planner.read(plan.encode())..linkCourse(choice, t.courseId);
    await commit(next);
    if (current) await refresh();
  }

  Widget task(Rollcalls t) {
    final time = DateTime.tryParse(t.rollcallTime)?.toLocal();
    final matches = ordered
        .where(
          (l) =>
              l.course == 'tc:${t.courseId}' &&
              time != null &&
              l.phase(time) != null,
        )
        .toList();
    return Card(
      key: ValueKey(t.rollcallId),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t.courseTitle,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Chip(
                  side: BorderSide.none,
                  backgroundColor: t.status == 'pending'
                      ? const Color(0xffffebd9)
                      : Theme.of(context).colorScheme.secondaryContainer,
                  label: Text(
                    statusLabel(t.status),
                    style: TextStyle(
                      color: t.status == 'pending'
                          ? const Color(0xff994211)
                          : null,
                    ),
                  ),
                ),
              ],
            ),
            Text('发起老师　${t.createdByName.isEmpty ? "未知" : t.createdByName}'),
            Text(
              '发起时间　${time == null ? "未知" : "${dayKey(time)} ${hhmm(time)}"}',
            ),
            Text('点名类型　${method(t) ?? "未知"}'),
            if (method(t) == '雷达点名' && !finished(t))
              RadarSwitch(
                key: ValueKey(t.rollcallId),
                task: t.rollcallId,
                room: matches.length == 1 ? matches.single.room : '',
                available: () => canAnswer(t),
                refresh: refresh,
              ),
            Wrap(
              children: [
                if (method(t) != null && !finished(t))
                  TextButton(
                    onPressed: () => openTask(t),
                    child: Text(switch (method(t)) {
                      '数字点名' => '输入数字签到',
                      '二维码' => '扫码签到',
                      _ => '打开雷达签到',
                    }),
                  ),
                if (!plan.seen.contains(t.rollcallId) && t.courseId > 0)
                  TextButton(
                    onPressed: () => associate(t),
                    child: const Text('关联课表'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget attendance() => RefreshIndicator(
    onRefresh: refresh,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(12),
      children: [
        SwitchListTile(
          title: const Text('签到提醒'),
          subtitle: const Text(
            '应用运行期间自适应检查（上课前后 15 分钟内每 25 秒，非上课时间约 105 秒以省电）；点击通知可直接打开对应签到。',
          ),
          value: plan.alerts,
          onChanged: enable,
        ),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => scan(),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('扫码签到'),
            ),
            OutlinedButton.icon(
              onPressed: busy ? null : refresh,
              icon: const Icon(Icons.refresh),
              label: const Text('刷新任务'),
            ),
          ],
        ),
        const ListTile(title: Text('进行中的签到')),
        if (busy) const LinearProgressIndicator(),
        if (failure != null)
          ListTile(
            title: Text(failure!),
            trailing: TextButton(onPressed: refresh, child: const Text('重试')),
          )
        else if (tasks?.isEmpty == true)
          const Center(child: Text('暂无进行中的签到'))
        else if (tasks != null)
          ...tasks!.map(task),
        const ListTile(title: Text('今日点名记录')),
        ...ordered
            .where((l) => DateUtils.isSameDay(l.start, DateTime.now()))
            .map(tile),
      ],
    ),
  );
  Future<void> _resetBrokenData() async {
    if (!current || !broken) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置损坏的本地数据'),
        content: const Text(
          '当前账号的本地课表与记录数据已损坏，重置后将清空该账号本地课表并恢复正常使用，确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('重置'),
          ),
        ],
      ),
    );
    if (confirmed != true || !current) return;
    final fresh = Planner();
    try {
      await getStorage.write(keyName, fresh.encode());
    } catch (_) {
      message('重置写入失败，请稍后重试');
      return;
    }
    if (!current) return;
    setState(() {
      plan = fresh;
      broken = false;
    });
    _scheduleNextPoll();
    message('已重置损坏的本地数据');
  }

  @override
  Widget build(BuildContext context) {
    const labels = ['首页', '课表', '签到', '我的'];
    return Scaffold(
      appBar: page == 3 ? null : AppBar(title: Text(labels[page])),
      body: page == 3
          ? const TronClassPage()
          : !current
          ? Center(
              child: FilledButton(
                onPressed: () async {
                  await Get.toNamed(AppRoute.loginPage);
                  if (mounted) Get.find<AuthController>().refreshState();
                },
                child: const Text('登录校园账号'),
              ),
            )
          : broken
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('本地数据读取失败，已停止写入'),
                    const SizedBox(height: 12),
                    FilledButton.tonal(
                      onPressed: _resetBrokenData,
                      child: const Text('重置损坏数据'),
                    ),
                  ],
                ),
              ),
            )
          : switch (page) {
              0 => home(),
              1 => week(),
              _ => attendance(),
            },
      bottomNavigationBar: NavigationBar(
        selectedIndex: page,
        onDestinationSelected: (index) {
          setState(() => page = index);
          if (index == 2) refresh();
        },
        destinations: [
          for (final (i, icon) in [
            Icons.home_outlined,
            Icons.calendar_month,
            Icons.fact_check_outlined,
            Icons.person_outline,
          ].indexed)
            NavigationDestination(icon: Icon(icon), label: labels[i]),
        ],
      ),
    );
  }
}
