import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:tronclass/campus/planner.dart';
import 'package:tronclass/common/toast.dart';
import 'package:tronclass/data/backup/storage_access.dart';
import 'package:tronclass/data/changke_client.dart';
import 'package:tronclass/data/get_storage.dart';
import 'package:tronclass/data/org_store.dart';
import 'package:tronclass/tronclass/location/auto_rollcall.dart';
import 'package:tronclass/tronclass/location/campus_bundle_export.dart';
import 'package:tronclass/tronclass/location/campus_location_transfer.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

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

/// 打开「导出课表给 ClassPulse」联包导出对话框（支持一键直传、复制 JSON、保存文件）。
Future<void> showExportCampusBundleDialog(
  BuildContext context, {
  required LocationManagerController controller,
  Planner? planner,
  String? orgScope,
}) async {
  final client = ChangkeClient.instance;
  final Planner resolvedPlanner;
  if (planner != null) {
    resolvedPlanner = planner;
  } else if (client.isLoggedIn) {
    final raw = getStorage.read<String>(
      accountKey(client.orgKey, client.username),
    );
    if (raw != null && raw.isNotEmpty) {
      Planner loaded;
      try {
        loaded = Planner.read(raw);
      } catch (_) {
        loaded = Planner();
      }
      resolvedPlanner = loaded;
    } else {
      resolvedPlanner = Planner();
    }
  } else {
    resolvedPlanner = Planner();
  }

  final scope = orgScope ?? client.orgKey;
  final rememberedRooms = RoomLocationStore(scope: scope).loadAll();
  final favorites = controller.favorites.toList(growable: false);

  if (resolvedPlanner.lessons.isEmpty &&
      favorites.isEmpty &&
      rememberedRooms.isEmpty) {
    toastFailure0('当前没有可导出的课表或收藏教室坐标');
    return;
  }

  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _ExportCampusBundleDialog(
      planner: resolvedPlanner,
      favorites: favorites,
      rememberedRooms: rememberedRooms,
    ),
  );
}

class _ExportCampusBundleDialog extends StatefulWidget {
  final Planner planner;
  final List<SavedLocation> favorites;
  final Map<String, LocationSelectionResult> rememberedRooms;

  const _ExportCampusBundleDialog({
    required this.planner,
    required this.favorites,
    required this.rememberedRooms,
  });

  @override
  State<_ExportCampusBundleDialog> createState() =>
      _ExportCampusBundleDialogState();
}

class _ExportCampusBundleDialogState extends State<_ExportCampusBundleDialog> {
  bool _includeLocations = true;
  bool _busy = false;
  late final CampusBundleExportData _withLocations;
  late final CampusBundleExportData _lessonsOnly;

  @override
  void initState() {
    super.initState();
    final exportedAt = DateTime.now();
    _withLocations = buildCampusBundleExport(
      widget.planner,
      widget.favorites,
      rememberedRooms: widget.rememberedRooms,
      includeLocations: true,
      exportedAt: exportedAt,
    );
    _lessonsOnly = buildCampusBundleExport(
      widget.planner,
      widget.favorites,
      rememberedRooms: widget.rememberedRooms,
      includeLocations: false,
      exportedAt: exportedAt,
    );
  }

  CampusBundleExportData get _currentBundle =>
      _includeLocations ? _withLocations : _lessonsOnly;

  Rect? _shareOrigin() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<bool> _shareOrCopyFallback(String jsonText, Rect? origin) async {
    try {
      await SharePlus.instance.share(
        ShareParams(
          text: jsonText,
          subject: suggestedCampusBundleFileName(),
          sharePositionOrigin: origin,
        ),
      );
      return true;
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: jsonText));
      return false;
    }
  }

  Future<void> _handleDirectSend() async {
    if (_busy) return;
    final bundle = _currentBundle;
    final summary = bundle.summary;
    if (summary.foldedLessonCount == 0 && summary.locationCount == 0) {
      toastFailure0('当前没有可导出的课表或教室坐标');
      return;
    }
    final origin = _shareOrigin();
    setState(() => _busy = true);
    try {
      final compactPayload = prepareCompactHandoffJson(bundle.json);
      final status = await CampusHandoffBridge.sendToClassPulse(compactPayload);
      if (!mounted) return;
      switch (status) {
        case CampusHandoffStatus.sent:
          toastSuccess0('已调起 ClassPulse 导入联包');
          Navigator.of(context).pop();
        case CampusHandoffStatus.notInstalled:
          await Clipboard.setData(ClipboardData(text: bundle.json));
          toast('未检测到 ClassPulse，已将联包 JSON 复制到剪贴板');
        case CampusHandoffStatus.tooLarge:
          final shared = await _shareOrCopyFallback(bundle.json, origin);
          toast(
            shared
                ? '联包体积较大，已打开系统分享（也可保存为 .json 文件）'
                : '联包体积较大，已将联包 JSON 复制到剪贴板',
          );
        case CampusHandoffStatus.unsupportedPlatform:
        case CampusHandoffStatus.error:
          await Clipboard.setData(ClipboardData(text: bundle.json));
          toast('当前无法直传到 ClassPulse，已将联包 JSON 复制到剪贴板');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _handleCopyJson() async {
    if (_busy) return;
    final bundle = _currentBundle;
    final summary = bundle.summary;
    if (summary.foldedLessonCount == 0 && summary.locationCount == 0) {
      toastFailure0('当前没有可导出的课表或教室坐标');
      return;
    }
    await Clipboard.setData(ClipboardData(text: bundle.json));
    toastSuccess0(
      '已复制联包 JSON（${summary.foldedLessonCount} 门周期课 + ${summary.locationCount} 个教室坐标）',
    );
  }

  Future<void> _handleSaveFile() async {
    if (_busy) return;
    final bundle = _currentBundle;
    final summary = bundle.summary;
    if (summary.foldedLessonCount == 0 && summary.locationCount == 0) {
      toastFailure0('当前没有可导出的课表或教室坐标');
      return;
    }
    final origin = _shareOrigin();
    setState(() => _busy = true);
    try {
      final savedName = await StorageAccess.createDocument(
        name: suggestedCampusBundleFileName(),
        bytes: Uint8List.fromList(utf8.encode(bundle.json)),
      );
      if (savedName == null) return;
      toastSuccess0('已导出到文件：$savedName');
    } on MissingPluginException {
      final shared = await _shareOrCopyFallback(bundle.json, origin);
      toast(
        shared
            ? '当前平台暂不支持文件保存，已打开系统分享'
            : '当前平台暂不支持文件保存，已复制联包 JSON 到剪贴板',
      );
    } on PlatformException {
      final shared = await _shareOrCopyFallback(bundle.json, origin);
      toast(shared ? '保存文件失败，已改用系统分享' : '保存文件失败，已复制联包 JSON 到剪贴板');
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: bundle.json));
      toastFailure0('保存文件失败，已将联包 JSON 复制到剪贴板');
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final summary = _currentBundle.summary;

    return AlertDialog(
      title: const Text('导出课表给 ClassPulse'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '共 ${summary.foldedLessonCount} 门周期课'
                '（来自 ${summary.rawOccurrenceCount} 节课次）'
                '+ ${summary.locationCount} 个收藏教室坐标',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('同时打包收藏教室坐标'),
              subtitle: Text(
                '统一转换为 WGS-84，便于 ClassPulse 直接复用教室坐标',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              value: _includeLocations,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _includeLocations = value),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _busy ? null : _handleDirectSend,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.send_rounded, size: 18),
              label: const Text('一键直传到 ClassPulse'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _handleCopyJson,
              icon: const Icon(Icons.copy_all_outlined, size: 18),
              label: const Text('复制联包 JSON'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _handleSaveFile,
              icon: const Icon(Icons.save_alt_outlined, size: 18),
              label: const Text('保存 .json 文件'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
