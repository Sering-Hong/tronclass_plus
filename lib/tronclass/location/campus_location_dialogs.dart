import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/common/toast.dart';
import 'package:tronclass/data/backup/storage_access.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/data/org_store.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/campus_location_transfer.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';

/// 解析当前登录账号课表中的所有教室并批量收藏。
///
/// 若未传入 [planner]，会自动从本地读取当前账号的课表数据。
Future<BatchRoomResolveResult?> showBatchResolveTimetableRoomsDialog(
  BuildContext context, {
  required LocationManagerController controller,
  Planner? planner,
  String? orgScope,
}) async {
  final client = ChangkeClient.instance;
  Planner? targetPlanner = planner;
  if (targetPlanner == null) {
    if (!client.isLoggedIn) {
      toastFailure0('请先登录校园账号');
      return null;
    }
    final raw = getStorage.read<String>(
      accountKey(client.orgKey, client.username),
    );
    if (raw == null || raw.isEmpty) {
      toastFailure0('当前账号还没有课表，请先导入课表或添加课程');
      return null;
    }
    try {
      targetPlanner = Planner.read(raw);
    } catch (_) {
      toastFailure0('课表数据读取失败，无法解析教室');
      return null;
    }
  }

  final rooms = extractUniqueTimetableRooms(targetPlanner);
  if (rooms.isEmpty) {
    toast('当前课表中没有可解析的上课教室');
    return null;
  }

  final near = _resolveNearReference(controller);
  final scope = orgScope ?? client.orgKey;
  final roomStore = RoomLocationStore(scope: scope);

  if (!context.mounted) return null;
  return showDialog<BatchRoomResolveResult>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _BatchResolveRoomsDialog(
      rooms: rooms,
      controller: controller,
      roomStore: roomStore,
      nearLat: near?.latitude,
      nearLon: near?.longitude,
    ),
  );
}

({double latitude, double longitude})? _resolveNearReference(
  LocationManagerController controller,
) {
  final active =
      controller.activeLocation ?? controller.config.value.lastRealLocation;
  if (active != null) {
    final wgs = active.wgs84Coords;
    return (latitude: wgs[0], longitude: wgs[1]);
  }
  if (AppOrg.current.orgName.contains('深圳大学')) {
    return (latitude: 22.5359023, longitude: 113.9314749);
  }
  if (controller.favorites.isNotEmpty) {
    final wgs = controller.favorites.first.wgs84Coords;
    return (latitude: wgs[0], longitude: wgs[1]);
  }
  return null;
}

class _BatchResolveRoomsDialog extends StatefulWidget {
  final List<String> rooms;
  final LocationManagerController controller;
  final RoomLocationStore roomStore;
  final double? nearLat;
  final double? nearLon;

  const _BatchResolveRoomsDialog({
    required this.rooms,
    required this.controller,
    required this.roomStore,
    this.nearLat,
    this.nearLon,
  });

  @override
  State<_BatchResolveRoomsDialog> createState() =>
      _BatchResolveRoomsDialogState();
}

class _BatchResolveRoomsDialogState extends State<_BatchResolveRoomsDialog> {
  final CancelToken _cancelToken = CancelToken();
  bool _cancelRequested = false;
  late BatchRoomResolveProgress _progress;
  BatchRoomResolveResult? _result;

  @override
  void initState() {
    super.initState();
    _progress = BatchRoomResolveProgress(
      total: widget.rooms.length,
      processed: 0,
      resolved: 0,
      skippedExisting: 0,
      failed: 0,
      currentRoom: widget.rooms.first,
    );
    unawaited(_run());
  }

  @override
  void dispose() {
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel('dialog_disposed');
    }
    super.dispose();
  }

  Future<void> _run() async {
    try {
      final result = await batchResolveTimetableRooms(
        rooms: widget.rooms,
        controller: widget.controller,
        roomStore: widget.roomStore,
        nearLat: widget.nearLat,
        nearLon: widget.nearLon,
        shouldCancel: () => _cancelRequested || !mounted,
        cancelToken: _cancelToken,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      setState(() => _result = result);
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _result = BatchRoomResolveResult(
          total: widget.rooms.length,
          resolved: _progress.resolved,
          skippedExisting: _progress.skippedExisting,
          unresolvedRooms: widget.rooms
              .skip(_progress.processed)
              .toList(growable: false),
          cancelled: true,
        ),
      );
    }
  }

  void _requestCancel() {
    if (_cancelRequested) return;
    setState(() => _cancelRequested = true);
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel('user_cancelled');
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final double fraction = _progress.total > 0
        ? (_progress.processed / _progress.total).clamp(0.0, 1.0).toDouble()
        : 0.0;

    return PopScope(
      canPop: result != null,
      child: AlertDialog(
        title: Text(result == null ? '正在解析课表教室…' : '课表教室解析完成'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LinearProgressIndicator(value: result != null ? 1.0 : fraction),
              const SizedBox(height: 12),
              if (result == null) ...[
                Text(
                  '进度：${_progress.processed} / ${_progress.total}',
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 4),
                Text(
                  _cancelRequested
                      ? '正在停止…'
                      : '当前教室：${_progress.currentRoom}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '新收藏 ${_progress.resolved} · 已跳过 ${_progress.skippedExisting} · 未解析 ${_progress.failed}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ] else ...[
                Text(result.summary),
                if (result.unresolvedRooms.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '以下教室未能在线匹配（首次点名时可在地图上手动确认一次）：',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    result.unresolvedRooms.take(6).join('、') +
                        (result.unresolvedRooms.length > 6
                            ? ' 等 ${result.unresolvedRooms.length} 间'
                            : ''),
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ],
            ],
          ),
        ),
        actions: [
          if (result == null)
            TextButton(
              onPressed: _cancelRequested ? null : _requestCancel,
              child: const Text('取消'),
            )
          else
            FilledButton(
              onPressed: () => Navigator.of(context).pop(result),
              child: const Text('完成'),
            ),
        ],
      ),
    );
  }
}

/// 导出收藏定位为 `campus_locations_v1` JSON 并复制到剪贴板。
Future<void> exportCampusLocationsToClipboard(
  LocationManagerController controller,
) async {
  final favorites = controller.favorites.toList();
  if (favorites.isEmpty) {
    toastFailure0('当前没有可导出的收藏定位');
    return;
  }
  final jsonText = CampusLocationTransfer.exportJson(favorites);
  await Clipboard.setData(ClipboardData(text: jsonText));
  toastSuccess0('已复制 ${favorites.length} 个收藏定位 JSON（WGS-84）');
}

/// 通过系统文件选择器导出 `campus_locations_v1` JSON 文件。
Future<void> exportCampusLocationsToFile(
  LocationManagerController controller,
) async {
  final favorites = controller.favorites.toList();
  if (favorites.isEmpty) {
    toastFailure0('当前没有可导出的收藏定位');
    return;
  }
  final jsonText = CampusLocationTransfer.exportJson(favorites);
  try {
    final savedName = await StorageAccess.createDocument(
      name: CampusLocationTransfer.suggestedFileName(),
      bytes: Uint8List.fromList(utf8.encode(jsonText)),
    );
    if (savedName == null) return;
    toastSuccess0('已导出到文件：$savedName');
  } on MissingPluginException {
    toastFailure0('当前平台暂不支持文件导出，请使用「复制 JSON」');
  } on PlatformException catch (e) {
    toastFailure0(e.message ?? '导出文件失败');
  } catch (_) {
    toastFailure0('导出文件失败');
  }
}

/// 弹窗粘贴 `campus_locations_v1` JSON 并导入收藏。
Future<CampusLocationImportResult?> showImportCampusLocationsJsonDialog(
  BuildContext context, {
  required LocationManagerController controller,
}) {
  return showDialog<CampusLocationImportResult>(
    context: context,
    builder: (_) => _ImportCampusLocationsJsonDialog(controller: controller),
  );
}

class _ImportCampusLocationsJsonDialog extends StatefulWidget {
  final LocationManagerController controller;

  const _ImportCampusLocationsJsonDialog({required this.controller});

  @override
  State<_ImportCampusLocationsJsonDialog> createState() =>
      _ImportCampusLocationsJsonDialogState();
}

class _ImportCampusLocationsJsonDialogState
    extends State<_ImportCampusLocationsJsonDialog> {
  final TextEditingController _textController = TextEditingController();
  String? _errorText;
  bool _importing = false;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      setState(() => _errorText = '剪贴板里没有文本内容');
      return;
    }
    _textController.text = text;
    setState(() => _errorText = null);
  }

  Future<void> _handleImport() async {
    if (_importing) return;
    setState(() {
      _importing = true;
      _errorText = null;
    });
    try {
      final roomStore = RoomLocationStore(
        scope: ChangkeClient.instance.orgKey,
      );
      final result = await CampusLocationTransfer.importIntoController(
        rawJson: _textController.text,
        controller: widget.controller,
        roomStore: roomStore,
      );
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } on CampusLocationTransferException catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _errorText = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _errorText = '导入失败，请检查 JSON 内容';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('导入共享地点 JSON'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '支持 campus_locations_v1 格式，自动识别 WGS-84 / GCJ-02 / BD-09 坐标并按教室名去重。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _textController,
              maxLines: 8,
              minLines: 4,
              enabled: !_importing,
              decoration: InputDecoration(
                hintText: '{"format":"campus_locations_v1","locations":[...]}',
                errorText: _errorText,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _importing ? null : _pasteFromClipboard,
                icon: const Icon(Icons.content_paste, size: 16),
                label: const Text('从剪贴板粘贴'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _importing ? null : _handleImport,
          child: Text(_importing ? '导入中…' : '导入'),
        ),
      ],
    );
  }
}

/// 通过系统文件选择器读取 `campus_locations_v1` JSON 文件并导入收藏。
Future<CampusLocationImportResult?> importCampusLocationsFromFile(
  LocationManagerController controller,
) async {
  try {
    final picked = await StorageAccess.openDocument();
    if (picked == null) return null;
    final rawJson = utf8.decode(picked.bytes, allowMalformed: false);
    final roomStore = RoomLocationStore(scope: ChangkeClient.instance.orgKey);
    final result = await CampusLocationTransfer.importIntoController(
      rawJson: rawJson,
      controller: controller,
      roomStore: roomStore,
    );
    toastSuccess0(result.summary);
    return result;
  } on CampusLocationTransferException catch (e) {
    toastFailure0(e.message);
    return null;
  } on FormatException {
    toastFailure0('文件不是有效的 UTF-8 JSON 文本');
    return null;
  } on MissingPluginException {
    toastFailure0('当前平台暂不支持文件选择，请使用「粘贴 JSON 导入」');
    return null;
  } on PlatformException catch (e) {
    toastFailure0(e.message ?? '读取文件失败');
    return null;
  } catch (_) {
    toastFailure0('导入文件失败');
    return null;
  }
}
