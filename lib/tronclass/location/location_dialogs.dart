import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'package:tronclass/common/toast.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/location/device_location_service.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

/// 收藏位置新建 / 编辑弹窗的返回结果。
class FavoriteEditResult {
  final String name;
  final String address;
  final double latitude;
  final double longitude;
  final double accuracy;
  final CoordinateSystem crs;
  final bool isPinned;
  final bool selectAfterSave;

  const FavoriteEditResult({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    required this.accuracy,
    required this.crs,
    required this.isPinned,
    required this.selectAfterSave,
  });
}

/// 打开「保存 / 编辑收藏位置」弹窗。
Future<FavoriteEditResult?> showSaveFavoriteDialog(
  BuildContext context, {
  SavedLocation? editing,
  double? initialLat,
  double? initialLon,
  double initialAccuracy = 30.0,
  CoordinateSystem initialCrs = CoordinateSystem.wgs84,
  String? initialName,
  String? initialAddress,
  bool showCoordinates = false,
  bool showSelectAfterSave = true,
  bool defaultSelectAfterSave = true,
}) {
  return showDialog<FavoriteEditResult>(
    context: context,
    builder: (dialogContext) {
      return _SaveFavoriteDialog(
        editing: editing,
        initialLat: initialLat,
        initialLon: initialLon,
        initialAccuracy: initialAccuracy,
        initialCrs: initialCrs,
        initialName: initialName,
        initialAddress: initialAddress,
        showCoordinates: showCoordinates,
        showSelectAfterSave: showSelectAfterSave,
        defaultSelectAfterSave: defaultSelectAfterSave,
      );
    },
  );
}

/// 打开「手动输入坐标」弹窗。
Future<LocationSelectionResult?> showManualCoordDialog(
  BuildContext context, {
  double? initialLat,
  double? initialLon,
  CoordinateSystem initialCrs = CoordinateSystem.wgs84,
  double initialAccuracy = 30.0,
  String title = '手动输入坐标',
  String confirmLabel = '确定',
}) {
  return showDialog<LocationSelectionResult>(
    context: context,
    builder: (dialogContext) {
      return _ManualCoordDialog(
        initialLat: initialLat,
        initialLon: initialLon,
        initialCrs: initialCrs,
        initialAccuracy: initialAccuracy,
        title: title,
        confirmLabel: confirmLabel,
      );
    },
  );
}

/// 打开「选择收藏位置」底部弹出面板。
Future<SavedLocation?> showFavoritePickerSheet(
  BuildContext context, {
  required LocationManagerController controller,
  String title = '选择收藏位置',
  String? selectedId,
  VoidCallback? onAddTap,
  VoidCallback? onManageTap,
}) {
  return showModalBottomSheet<SavedLocation>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) {
      return _FavoritePickerSheet(
        controller: controller,
        title: title,
        selectedId: selectedId,
        onAddTap: onAddTap,
        onManageTap: onManageTap,
      );
    },
  );
}

/// 打开「删除收藏位置」确认弹窗。
Future<bool> showDeleteFavoriteConfirmDialog(
  BuildContext context,
  SavedLocation item,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      final scheme = Theme.of(dialogContext).colorScheme;
      return AlertDialog(
        title: const Text('删除收藏位置'),
        content: Text('确定要删除「${item.name}」吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

/// 根据设备定位结果弹出成功 / 失败提示；若在移动端遇到权限永久拒绝或定位服务未开启，
/// 提供简洁的跳转系统设置弹窗。
Future<void> handleLocationOutcomeToast(
  BuildContext context,
  DeviceLocationOutcome outcome,
) async {
  if (outcome.isSuccess) {
    toastSuccess0(
      outcome.message.isNotEmpty ? outcome.message : '已获取当前位置',
    );
    return;
  }

  toastFailure0(
    outcome.message.isNotEmpty ? outcome.message : '获取当前位置失败',
  );

  final errorType = outcome.errorType;
  final isMobile = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  if (!isMobile || !context.mounted) return;

  if (errorType != DeviceLocationErrorType.permissionDeniedForever &&
      errorType != DeviceLocationErrorType.serviceDisabled) {
    return;
  }

  final isServiceDisabled =
      errorType == DeviceLocationErrorType.serviceDisabled;

  final openSettings = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return AlertDialog(
        title: Text(isServiceDisabled ? '未开启系统定位服务' : '需要定位权限'),
        content: Text(
          isServiceDisabled
              ? '系统定位服务尚未开启，请前往系统设置打开定位开关后再试。'
              : '定位权限已被永久拒绝，请前往系统应用设置中开启位置权限。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('暂不'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(isServiceDisabled ? '开启定位' : '去设置'),
          ),
        ],
      );
    },
  );

  if (openSettings == true) {
    if (isServiceDisabled) {
      await DeviceLocationService.openLocationSettings();
    } else {
      await DeviceLocationService.openSystemAppSettings();
    }
  }
}

/// 尝试将类似 `"25.2854, 110.3290"` 或 `"25.2854，110.3290"` 的粘贴文本拆分为 (lat, lon)。
(String, String)? _trySplitCoordinatePair(String raw) {
  var trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  if ((trimmed.startsWith('(') && trimmed.endsWith(')')) ||
      (trimmed.startsWith('（') && trimmed.endsWith('）'))) {
    trimmed = trimmed.substring(1, trimmed.length - 1).trim();
  }
  if (trimmed.isEmpty) return null;

  final parts = trimmed
      .split(RegExp(r'[,，;；\s]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length != 2) return null;

  final first = double.tryParse(parts[0]);
  final second = double.tryParse(parts[1]);
  if (first == null || second == null || !first.isFinite || !second.isFinite) {
    return null;
  }

  if (first.abs() <= 90 && second.abs() <= 180) {
    return (parts[0], parts[1]);
  }
  // 兼容少数「经度, 纬度」粘贴格式（第一项超出纬度范围但在经度范围内）
  if (first.abs() > 90 && first.abs() <= 180 && second.abs() <= 90) {
    return (parts[1], parts[0]);
  }
  return null;
}

String _formatCoordInput(double? value) {
  if (value == null || !value.isFinite) return '';
  return value.toStringAsFixed(6);
}

String _formatAccuracyInput(double value) {
  if (!value.isFinite) return '30';
  final clamped = value.clamp(1.0, 500.0).toDouble();
  final rounded = clamped.roundToDouble();
  if ((clamped - rounded).abs() < 0.05) {
    return rounded.toInt().toString();
  }
  return clamped.toStringAsFixed(1);
}

({double lat, double lon, double accuracy, String? error}) _validateCoordinates({
  required String latRaw,
  required String lonRaw,
  required String accuracyRaw,
}) {
  final lat = double.tryParse(latRaw.trim());
  if (lat == null || !lat.isFinite || lat < -90 || lat > 90) {
    return (
      lat: 0,
      lon: 0,
      accuracy: 30,
      error: '请输入有效的纬度（范围 -90 ~ 90）',
    );
  }

  final lon = double.tryParse(lonRaw.trim());
  if (lon == null || !lon.isFinite || lon < -180 || lon > 180) {
    return (
      lat: 0,
      lon: 0,
      accuracy: 30,
      error: '请输入有效的经度（范围 -180 ~ 180）',
    );
  }

  final accText = accuracyRaw.trim();
  final accuracy = accText.isEmpty ? 30.0 : double.tryParse(accText);
  if (accuracy == null || !accuracy.isFinite || accuracy < 1 || accuracy > 500) {
    return (
      lat: 0,
      lon: 0,
      accuracy: 30,
      error: '请输入有效的定位精度（范围 1 ~ 500 米）',
    );
  }

  return (lat: lat, lon: lon, accuracy: accuracy, error: null);
}

class _SaveFavoriteDialog extends StatefulWidget {
  const _SaveFavoriteDialog({
    required this.editing,
    required this.initialLat,
    required this.initialLon,
    required this.initialAccuracy,
    required this.initialCrs,
    required this.initialName,
    required this.initialAddress,
    required this.showCoordinates,
    required this.showSelectAfterSave,
    required this.defaultSelectAfterSave,
  });

  final SavedLocation? editing;
  final double? initialLat;
  final double? initialLon;
  final double initialAccuracy;
  final CoordinateSystem initialCrs;
  final String? initialName;
  final String? initialAddress;
  final bool showCoordinates;
  final bool showSelectAfterSave;
  final bool defaultSelectAfterSave;

  @override
  State<_SaveFavoriteDialog> createState() => _SaveFavoriteDialogState();
}

class _SaveFavoriteDialogState extends State<_SaveFavoriteDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _addressController;
  late final TextEditingController _latController;
  late final TextEditingController _lonController;
  late final TextEditingController _accuracyController;

  late CoordinateSystem _crs;
  late bool _isPinned;
  late bool _selectAfterSave;
  late bool _expandCoordinates;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final editing = widget.editing;
    final lat = editing?.latitude ?? widget.initialLat;
    final lon = editing?.longitude ?? widget.initialLon;
    final accuracy = editing?.accuracy ?? widget.initialAccuracy;

    _nameController = TextEditingController(
      text: editing?.name ?? widget.initialName ?? '',
    );
    _addressController = TextEditingController(
      text: editing?.address ?? widget.initialAddress ?? '',
    );
    _latController = TextEditingController(text: _formatCoordInput(lat));
    _lonController = TextEditingController(text: _formatCoordInput(lon));
    _accuracyController = TextEditingController(
      text: _formatAccuracyInput(accuracy),
    );

    _crs = editing?.crs ?? widget.initialCrs;
    _isPinned = editing?.isPinned ?? false;
    _selectAfterSave = widget.defaultSelectAfterSave;
    // 如果没有预填坐标，必须展开坐标输入区让用户填写
    _expandCoordinates =
        widget.showCoordinates || lat == null || lon == null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    _latController.dispose();
    _lonController.dispose();
    _accuracyController.dispose();
    super.dispose();
  }

  void _onLatChanged(String value) {
    final pair = _trySplitCoordinatePair(value);
    if (pair == null) {
      if (_errorText != null) setState(() => _errorText = null);
      return;
    }
    _latController.value = TextEditingValue(
      text: pair.$1,
      selection: TextSelection.collapsed(offset: pair.$1.length),
    );
    _lonController.value = TextEditingValue(
      text: pair.$2,
      selection: TextSelection.collapsed(offset: pair.$2.length),
    );
    if (_errorText != null) setState(() => _errorText = null);
  }

  void _submit() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _errorText = '请输入位置名称');
      return;
    }

    final validation = _validateCoordinates(
      latRaw: _latController.text,
      lonRaw: _lonController.text,
      accuracyRaw: _accuracyController.text,
    );
    if (validation.error != null) {
      setState(() {
        _expandCoordinates = true;
        _errorText = validation.error;
      });
      return;
    }

    Navigator.of(context).pop(
      FavoriteEditResult(
        name: name,
        address: _addressController.text.trim(),
        latitude: validation.lat,
        longitude: validation.lon,
        accuracy: validation.accuracy,
        crs: _crs,
        isPinned: _isPinned,
        selectAfterSave: widget.showSelectAfterSave && _selectAfterSave,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isEditing = widget.editing != null;

    return AlertDialog(
      title: Text(isEditing ? '编辑收藏位置' : '收藏位置'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _nameController,
                autofocus: !isEditing,
                textInputAction: TextInputAction.next,
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
                decoration: const InputDecoration(
                  labelText: '位置名称 *',
                  hintText: '如：第一教学楼 302、图书馆',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _addressController,
                textInputAction: _expandCoordinates
                    ? TextInputAction.next
                    : TextInputAction.done,
                decoration: const InputDecoration(
                  labelText: '备注 / 地址（选填）',
                  hintText: '如：花江校区、南门入口',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              if (!_expandCoordinates)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.explore_outlined,
                        size: 16,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${_latController.text}, ${_lonController.text} · '
                          '${_crs == CoordinateSystem.gcj02 ? 'GCJ-02' : 'WGS-84'}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _expandCoordinates = true),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('调整'),
                      ),
                    ],
                  ),
                )
              else ...[
                Text(
                  '坐标信息（支持在纬度框直接粘贴 "纬度, 经度" 自动拆分）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _latController,
                        keyboardType: TextInputType.text,
                        textInputAction: TextInputAction.next,
                        onChanged: _onLatChanged,
                        decoration: const InputDecoration(
                          labelText: '纬度 (Lat)',
                          hintText: '25.2854',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _lonController,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                        textInputAction: TextInputAction.next,
                        onChanged: (_) {
                          if (_errorText != null) {
                            setState(() => _errorText = null);
                          }
                        },
                        decoration: const InputDecoration(
                          labelText: '经度 (Lng)',
                          hintText: '110.3290',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '坐标系',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('WGS-84'),
                      selected: _crs == CoordinateSystem.wgs84,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _crs = CoordinateSystem.wgs84),
                    ),
                    ChoiceChip(
                      label: const Text('GCJ-02'),
                      selected: _crs == CoordinateSystem.gcj02,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) =>
                          setState(() => _crs = CoordinateSystem.gcj02),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _accuracyController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  onChanged: (_) {
                    if (_errorText != null) setState(() => _errorText = null);
                  },
                  decoration: const InputDecoration(
                    labelText: '定位精度（米）',
                    hintText: '默认 30，范围 1~500',
                    suffixText: 'm',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile(
                value: _isPinned,
                onChanged: (value) => setState(() => _isPinned = value),
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('置顶收藏'),
                subtitle: const Text('优先展示在首页快捷切换栏'),
              ),
              if (widget.showSelectAfterSave)
                CheckboxListTile(
                  value: _selectAfterSave,
                  onChanged: (value) =>
                      setState(() => _selectAfterSave = value ?? false),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('收藏后设为当前签到定位'),
                ),
              if (_errorText != null) ...[
                const SizedBox(height: 6),
                Text(
                  _errorText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _ManualCoordDialog extends StatefulWidget {
  const _ManualCoordDialog({
    required this.initialLat,
    required this.initialLon,
    required this.initialCrs,
    required this.initialAccuracy,
    required this.title,
    required this.confirmLabel,
  });

  final double? initialLat;
  final double? initialLon;
  final CoordinateSystem initialCrs;
  final double initialAccuracy;
  final String title;
  final String confirmLabel;

  @override
  State<_ManualCoordDialog> createState() => _ManualCoordDialogState();
}

class _ManualCoordDialogState extends State<_ManualCoordDialog> {
  late final TextEditingController _latController;
  late final TextEditingController _lonController;
  late final TextEditingController _accuracyController;
  late CoordinateSystem _crs;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _latController = TextEditingController(
      text: _formatCoordInput(widget.initialLat),
    );
    _lonController = TextEditingController(
      text: _formatCoordInput(widget.initialLon),
    );
    _accuracyController = TextEditingController(
      text: _formatAccuracyInput(widget.initialAccuracy),
    );
    _crs = widget.initialCrs;
  }

  @override
  void dispose() {
    _latController.dispose();
    _lonController.dispose();
    _accuracyController.dispose();
    super.dispose();
  }

  void _onLatChanged(String value) {
    final pair = _trySplitCoordinatePair(value);
    if (pair == null) {
      if (_errorText != null) setState(() => _errorText = null);
      return;
    }
    _latController.value = TextEditingValue(
      text: pair.$1,
      selection: TextSelection.collapsed(offset: pair.$1.length),
    );
    _lonController.value = TextEditingValue(
      text: pair.$2,
      selection: TextSelection.collapsed(offset: pair.$2.length),
    );
    if (_errorText != null) setState(() => _errorText = null);
  }

  void _submit() {
    final validation = _validateCoordinates(
      latRaw: _latController.text,
      lonRaw: _lonController.text,
      accuracyRaw: _accuracyController.text,
    );
    if (validation.error != null) {
      setState(() => _errorText = validation.error);
      return;
    }

    Navigator.of(context).pop(
      LocationSelectionResult(
        latitude: validation.lat,
        longitude: validation.lon,
        accuracy: validation.accuracy,
        crs: _crs,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '支持在纬度框直接粘贴 "纬度, 经度" 或 "纬度，经度" 自动拆分',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _latController,
                autofocus: true,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.next,
                onChanged: _onLatChanged,
                decoration: const InputDecoration(
                  labelText: '纬度 (Latitude)',
                  hintText: '如 25.285400',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _lonController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                textInputAction: TextInputAction.next,
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
                decoration: const InputDecoration(
                  labelText: '经度 (Longitude)',
                  hintText: '如 110.329000',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '坐标系',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    label: const Text('WGS-84 (GPS/OSM)'),
                    selected: _crs == CoordinateSystem.wgs84,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) =>
                        setState(() => _crs = CoordinateSystem.wgs84),
                  ),
                  ChoiceChip(
                    label: const Text('GCJ-02 (高德/腾讯)'),
                    selected: _crs == CoordinateSystem.gcj02,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) =>
                        setState(() => _crs = CoordinateSystem.gcj02),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _accuracyController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                onChanged: (_) {
                  if (_errorText != null) setState(() => _errorText = null);
                },
                decoration: const InputDecoration(
                  labelText: '定位精度（米）',
                  hintText: '默认 30，范围 1~500',
                  suffixText: 'm',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirmLabel),
        ),
      ],
    );
  }
}

class _FavoritePickerSheet extends StatefulWidget {
  const _FavoritePickerSheet({
    required this.controller,
    required this.title,
    required this.selectedId,
    required this.onAddTap,
    required this.onManageTap,
  });

  final LocationManagerController controller;
  final String title;
  final String? selectedId;
  final VoidCallback? onAddTap;
  final VoidCallback? onManageTap;

  @override
  State<_FavoritePickerSheet> createState() => _FavoritePickerSheetState();
}

class _FavoritePickerSheetState extends State<_FavoritePickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Obx(() {
          final allFavorites = widget.controller.favorites.toList();

          final normalizedQuery = _query.trim().toLowerCase();
          final filtered = normalizedQuery.isEmpty
              ? allFavorites
              : allFavorites.where((item) {
                  return item.name.toLowerCase().contains(normalizedQuery) ||
                      item.address.toLowerCase().contains(normalizedQuery);
                }).toList();

          final activeId = widget.selectedId ??
              (widget.controller.mode == LocationMode.preset
                  ? widget.controller.selectedFavorite?.id
                  : null);

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (widget.onAddTap != null)
                      TextButton.icon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onAddTap!();
                        },
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('新增'),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    if (widget.onManageTap != null)
                      TextButton(
                        onPressed: () {
                          Navigator.of(context).pop();
                          widget.onManageTap!();
                        },
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          visualDensity: VisualDensity.compact,
                        ),
                        child: const Text('管理'),
                      ),
                  ],
                ),
              ),
              if (allFavorites.length >= 5 || _query.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      hintText: '搜索收藏名称或备注...',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _query.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchController.clear();
                                setState(() => _query = '');
                              },
                            )
                          : null,
                      isDense: true,
                      filled: true,
                      fillColor: scheme.surfaceContainerLow,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              const Divider(height: 1),
              if (allFavorites.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 32,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.bookmarks_outlined,
                        size: 40,
                        color: scheme.outline,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        '还没有收藏位置',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '添加常用教学楼或教室后，可在这里一键切换签到定位',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.of(context).pop();
                          if (widget.onAddTap != null) {
                            widget.onAddTap!();
                          } else if (widget.onManageTap != null) {
                            widget.onManageTap!();
                          } else {
                            Get.toNamed(AppRoute.locationManagerPage);
                          }
                        },
                        icon: const Icon(Icons.add_location_alt_outlined, size: 18),
                        label: const Text('去添加收藏'),
                      ),
                    ],
                  ),
                )
              else if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 32,
                  ),
                  child: Text(
                    '没有找到匹配的收藏位置',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const Divider(
                      height: 1,
                      indent: 56,
                    ),
                    itemBuilder: (itemContext, index) {
                      final item = filtered[index];
                      final isSelected = item.id == activeId;
                      return ListTile(
                        selected: isSelected,
                        selectedTileColor: scheme.primaryContainer.withValues(
                          alpha: 0.25,
                        ),
                        leading: Icon(
                          item.isPinned
                              ? Icons.push_pin
                              : Icons.place_outlined,
                          color: item.isPinned || isSelected
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        title: Row(
                          children: [
                            Expanded(
                              child: Text(
                                item.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.normal,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                item.crsLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (item.address.isNotEmpty)
                              Text(
                                item.address,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            Text(
                              item.formattedCoords,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        trailing: isSelected
                            ? Icon(
                                Icons.check_circle,
                                color: scheme.primary,
                              )
                            : null,
                        onTap: () => Navigator.of(context).pop(item),
                      );
                    },
                  ),
                ),
            ],
          );
        }),
      ),
    );
  }
}
