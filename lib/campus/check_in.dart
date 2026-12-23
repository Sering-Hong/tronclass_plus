import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import '../data/changke_client.dart';
import '../data/service/tronclass.dart';
import '../utils/coord_transform.dart';

bool validCode(String code) => RegExp(r'^[0-9]{4}$').hasMatch(code);
bool validScan(String? id, Object? payload, int? expected) {
  final value = int.tryParse(id ?? '');
  return value != null &&
      value > 0 &&
      value.toString() == id &&
      (expected == null || value == expected) &&
      payload is String &&
      payload.trim().isNotEmpty;
}

bool usableFix(Position fix, DateTime now) {
  final age = now.difference(fix.timestamp);
  return !fix.isMocked &&
      age >= const Duration(seconds: -5) &&
      age <= const Duration(seconds: 20) &&
      CoordTransform.isValidCoordinate(
        fix.latitude,
        fix.longitude,
        rejectNullIsland: true,
      ) &&
      fix.accuracy.isFinite &&
      fix.accuracy > 0;
}

Future<Position> currentFix() async {
  if (!await Geolocator.isLocationServiceEnabled()) {
    throw const FormatException('请打开手机定位服务');
  }
  var permission = await Geolocator.checkPermission();
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission();
  }
  if (permission != LocationPermission.whileInUse &&
      permission != LocationPermission.always) {
    throw const FormatException('需要定位权限，请在系统设置中允许使用期间访问');
  }
  final fix = await Geolocator.getCurrentPosition(
    desiredAccuracy: LocationAccuracy.high,
  ).timeout(const Duration(seconds: 15));
  if (!usableFix(fix, DateTime.now())) {
    throw const FormatException('未获取有效的实时定位，请稍后重试');
  }
  return fix;
}

class RadarSwitch extends StatefulWidget {
  final int task;
  final String room;
  final bool Function() available;
  final VoidCallback refresh;
  final Future<Position> Function() locate;
  const RadarSwitch({
    super.key,
    required this.task,
    required this.room,
    required this.available,
    required this.refresh,
    this.locate = currentFix,
  });
  @override
  State<RadarSwitch> createState() => _RadarSwitchState();
}

class _RadarSwitchState extends State<RadarSwitch> {
  bool locating = false, sending = false, done = false;
  int generation = 0;
  String? feedback;
  Future<void> change(bool on) async {
    if (sending || done || on == locating) return;
    final token = ++generation;
    setState(() {
      locating = on;
      feedback = on ? '正在获取实时定位，可关闭取消' : '已取消，未提交';
    });
    if (!on) return;
    final client = ChangkeClient.instance;
    try {
      final fix = await widget.locate();
      if (!mounted || token != generation) return;
      if (!widget.available() ||
          !client.isLoggedIn ||
          client != ChangkeClient.instance ||
          ModalRoute.of(context)?.isCurrent != true ||
          !usableFix(fix, DateTime.now())) {
        throw const FormatException('任务、账号或定位已变化，未提交');
      }
      final point = CoordTransform.wgs84ToGcj02(fix.latitude, fix.longitude);
      setState(() {
        sending = true;
        feedback = '正在提交本次签到';
      });
      final result = await TronClassService.signRadar(
        client.dio,
        rollcallId: widget.task.toString(),
        deviceId: client.deviceId,
        latitude: point[0],
        longitude: point[1],
        accuracy: fix.accuracy,
      ).timeout(const Duration(seconds: 20));
      done = result.statusCode == 200 && result.data?['status'] == 'on_call';
      feedback = done ? '本次签到成功' : '未确认签到成功，请检查任务状态及蓝牙要求';
    } on FormatException catch (e) {
      if (!mounted || token != generation) return;
      feedback = e.message;
    } catch (_) {
      if (!mounted || token != generation) return;
      feedback = sending ? '提交结果未知，请刷新核实' : '定位失败，请确认权限或稍后再试';
    } finally {
      if (mounted && generation == token) {
        final sent = sending;
        setState(() {
          locating = false;
          sending = false;
        });
        if (sent) widget.refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: const Text('本次自动雷达签到'),
    subtitle: Text(
      [
        if (widget.room.isNotEmpty) '上课地点　${widget.room}',
        feedback ?? '开启后用手机实时定位提交一次，不使用课表地址',
      ].join('\n'),
    ),
    value: locating,
    onChanged: sending || done ? null : change,
  );
}

class NumberEntry extends StatefulWidget {
  final String course;
  final Future<bool> Function(String) send;
  const NumberEntry({super.key, required this.course, required this.send});
  @override
  State<NumberEntry> createState() => _NumberEntryState();
}

class _NumberEntryState extends State<NumberEntry> {
  String code = '';
  String? error;
  bool submitting = false;
  Future<void> submit() async {
    if (submitting || !validCode(code)) return;
    setState(() {
      submitting = true;
      error = null;
    });
    try {
      final ok = await widget.send(code).timeout(const Duration(seconds: 20));
      if (!mounted) return;
      if (ok) {
        Navigator.pop(context, true);
        return;
      }
      error = '未签到成功，请核对数字或刷新任务';
    } catch (_) {
      error = '结果未知，请返回签到列表刷新核实';
    }
    if (mounted) setState(() => submitting = false);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !submitting,
    child: SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          22,
          22,
          MediaQuery.viewInsetsOf(context).bottom + 22,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.course, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              autofocus: true,
              enabled: !submitting,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(4),
              ],
              decoration: InputDecoration(
                labelText: '老师公布的四位数字',
                errorText: error,
                border: const OutlineInputBorder(),
              ),
              onChanged: (s) => setState(() {
                code = s;
                error = null;
              }),
              onSubmitted: (_) => submit(),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: submitting || !validCode(code) ? null : submit,
              child: Text(submitting ? '正在提交…' : '提交签到'),
            ),
            TextButton(
              onPressed: submitting ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    ),
  );
}
