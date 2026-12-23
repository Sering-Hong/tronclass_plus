import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/common/toast.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/data/org_store.dart';
import 'package:tronclass/data/service/tronclass.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/tronclass/radar_rollcalls/radar_rollcalls_page.dart';

/// 首页“签到定位”中的自动点名按钮。
///
/// 先找当前进行中的雷达点名，再按当前课表找到对应教室：
/// - 若已开启「已收藏教室一键直达」且教室已在本地收藏/记忆库中，跳过地图确认，
///   自动收藏并切换首页当前定位，直接进入雷达点名页提交；
/// - 首次在线检索、未解析到位置、关闭直达或长按按钮时，打开地图选点页由用户
///   确认一次，确认后自动保存记忆、加入收藏、切换当前定位并进入点名。
class AutoRollcallButton extends StatefulWidget {
  final LocationManagerController controller;
  const AutoRollcallButton({super.key, required this.controller});

  @override
  State<AutoRollcallButton> createState() => _AutoRollcallButtonState();
}

class _AutoRollcallButtonState extends State<AutoRollcallButton> {
  bool _busy = false;

  Future<void> _start({required bool forcePicker}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final client = ChangkeClient.instance;
      if (!client.isLoggedIn) {
        toastFailure0('请先登录校园账号');
        return;
      }

      final rawPlanner = getStorage.read<String>(
        accountKey(client.orgKey, client.username),
      );
      if (rawPlanner == null || rawPlanner.isEmpty) {
        toastFailure0('当前账号还没有课表，请先导入课表或添加课程');
        return;
      }
      Planner planner;
      try {
        planner = Planner.read(rawPlanner);
      } catch (_) {
        toastFailure0('课表数据读取失败，无法自动选址');
        return;
      }

      final response = await TronClassService.getRollcalls(
        client.dio,
      ).timeout(const Duration(seconds: 20));
      if (!mounted || client != ChangkeClient.instance || !client.isLoggedIn) {
        return;
      }
      final active = activeRadarTasks(response.rollcalls);
      if (active.isEmpty) {
        toastFailure0('当前没有进行中的雷达点名');
        return;
      }

      final target = matchAutoRollcallTarget(
        tasks: active,
        planner: planner,
        now: DateTime.now(),
      );
      if (target == null) {
        toastFailure0('没有找到当前课程对应的课表，请先关联课程或手动签到');
        return;
      }

      final room = target.lesson.room.trim();
      if (room.isEmpty) {
        toastFailure0('当前课程没有上课地点，无法自动选址');
        return;
      }

      final store = RoomLocationStore(scope: client.orgKey);
      final near = _nearReference();
      final resolved = await resolveRoomLocationDetailed(
        room: room,
        favorites: widget.controller.favorites.toList(),
        store: store,
        nearLat: near?.latitude,
        nearLon: near?.longitude,
      );
      if (!mounted || client != ChangkeClient.instance || !client.isLoggedIn) {
        return;
      }

      final skipPicker = shouldSkipLocationPickerForAutoRollcall(
        quickAutoRollcallEnabled: widget.controller.quickAutoRollcall,
        forcePicker: forcePicker,
        resolved: resolved,
      );

      if (skipPicker && resolved != null) {
        var quickSelection = resolved.selection;
        try {
          final saved = await syncConfirmedRoomLocation(
            room: room,
            selection: resolved.selection,
            store: store,
            controller: widget.controller,
            selectAsActive: true,
          );
          quickSelection = saved.toSelectionResult();
        } catch (_) {
          // 收藏/位置记忆写入失败不阻断本次点名。
        }
        if (!mounted ||
            client != ChangkeClient.instance ||
            !client.isLoggedIn) {
          return;
        }
        toastSuccess0('已自动切换至「$room」并开始点名');
        await Get.toNamed(
          AppRoute.radarRollcallsPage,
          arguments: RadarRollcallsPageArgs(
            rollcallId: target.task.rollcallId,
            initialSelection: quickSelection,
            locationLabel: room,
          ),
        );
        return;
      }

      if (resolved == null) {
        toast('未找到教室坐标，请在地图上手动确认位置');
      }

      final initial = resolved?.selection;
      final pickedRaw = await Get.toNamed<dynamic>(
        AppRoute.mapLocationPickerPage,
        arguments: LocationPickerPageArgs(
          rollcallId: target.task.rollcallId,
          mode: LocationPickerMode.signIn,
          initialLatitude: initial?.latitude,
          initialLongitude: initial?.longitude,
          initialCrs: initial?.crs ?? CoordinateSystem.wgs84,
          initialName: room,
          initialAddress: initial?.address,
          initialQuery: initial == null ? room : null,
          title: '自动点名 · ${target.lesson.name}',
          confirmLabel: '确认并点名',
        ),
      );
      if (!mounted || client != ChangkeClient.instance || !client.isLoggedIn) {
        return;
      }
      final selection = _parseSelection(pickedRaw);
      if (selection == null) {
        toast('已取消自动点名');
        return;
      }

      var finalSelection = selection;
      try {
        final saved = await syncConfirmedRoomLocation(
          room: room,
          selection: selection,
          store: store,
          controller: widget.controller,
          selectAsActive: true,
        );
        finalSelection = saved.toSelectionResult();
      } catch (_) {
        // 收藏/位置记忆写入失败不阻断本次点名。
      }
      if (!mounted || client != ChangkeClient.instance || !client.isLoggedIn) {
        return;
      }

      await Get.toNamed(
        AppRoute.radarRollcallsPage,
        arguments: RadarRollcallsPageArgs(
          rollcallId: target.task.rollcallId,
          initialSelection: finalSelection,
          locationLabel: room,
        ),
      );
    } catch (_) {
      if (mounted) toastFailure0('自动点名失败，请检查网络后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  ({double latitude, double longitude})? _nearReference() {
    final active =
        widget.controller.activeLocation ??
        widget.controller.config.value.lastRealLocation;
    if (active != null) {
      final wgs = active.wgs84Coords;
      return (latitude: wgs[0], longitude: wgs[1]);
    }
    if (AppOrg.current.orgName.contains('深圳大学')) {
      return (latitude: 22.5359023, longitude: 113.9314749);
    }
    if (widget.controller.favorites.isNotEmpty) {
      final wgs = widget.controller.favorites.first.wgs84Coords;
      return (latitude: wgs[0], longitude: wgs[1]);
    }
    return null;
  }

  LocationSelectionResult? _parseSelection(dynamic result) {
    if (result is LocationSelectionResult) return result;
    if (result is Map<String, dynamic>) {
      return LocationSelectionResult.fromMap(result);
    }
    if (result is Map) {
      return LocationSelectionResult.fromMap(Map<String, dynamic>.from(result));
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_busy)
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          else
            const Icon(Icons.radar, size: 16),
          const SizedBox(width: 4),
          const Text('自动点名', maxLines: 1),
        ],
      ),
    );

    return FilledButton.tonal(
      onPressed: _busy ? null : () => _start(forcePicker: false),
      onLongPress: _busy ? null : () => _start(forcePicker: true),
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        minimumSize: const Size(0, 38),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: content,
    );
  }
}
