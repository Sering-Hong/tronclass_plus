import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'package:tronclass/common/toast.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/location/campus_location_dialogs.dart';
import 'package:tronclass/tronclass/location/location_dialogs.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';

/// 定位模式设置与常用收藏定位管理页（Material 3 卡片风格，对齐 AccountManagerPage）。
class LocationManagerPage extends StatefulWidget {
  const LocationManagerPage({super.key});

  @override
  State<LocationManagerPage> createState() => _LocationManagerPageState();
}

class _LocationManagerPageState extends State<LocationManagerPage> {
  late final LocationManagerController _controller;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _controller = LocationManagerController.ensure();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('定位与收藏管理'),
        actions: [
          IconButton(
            tooltip: '手动输入坐标',
            icon: const Icon(Icons.edit_location_alt_outlined),
            onPressed: _handleManualCoordConfig,
          ),
          PopupMenuButton<String>(
            tooltip: '更多工具',
            onSelected: _handleMenuAction,
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'batch_resolve',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.auto_awesome_outlined),
                  title: Text('一键解析课表教室并收藏'),
                ),
              ),
              PopupMenuItem(
                value: 'export_classpulse',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.send_outlined),
                  title: Text('导出课表+坐标给 ClassPulse'),
                ),
              ),
              PopupMenuDivider(),
              PopupMenuItem(
                value: 'export_clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.copy_all_outlined),
                  title: Text('导出收藏 JSON（复制）'),
                ),
              ),
              PopupMenuItem(
                value: 'export_file',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.upload_file_outlined),
                  title: Text('导出收藏 JSON 文件'),
                ),
              ),
              PopupMenuItem(
                value: 'import_clipboard',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.content_paste_go_outlined),
                  title: Text('导入收藏 JSON（粘贴）'),
                ),
              ),
              PopupMenuItem(
                value: 'import_file',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.file_open_outlined),
                  title: Text('从文件导入收藏 JSON'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: Obx(() {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final mode = _controller.mode;
        final active = _controller.activeLocation;
        final selectedFav = _controller.selectedFavorite;
        final lastReal = _controller.config.value.lastRealLocation;
        final isLocating = _controller.isLocating.value;

        final allFavorites = _controller.favorites.toList();

        final normalizedQuery = _searchQuery.trim().toLowerCase();
        final filteredFavorites = normalizedQuery.isEmpty
            ? allFavorites
            : allFavorites.where((item) {
                return item.name.toLowerCase().contains(normalizedQuery) ||
                    item.address.toLowerCase().contains(normalizedQuery);
              }).toList();

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            // Section 1: 签到定位模式 Card
            Card(
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.tune_outlined,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '签到定位模式',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _ModeOptionTile(
                      selected: mode == LocationMode.preset,
                      title: '使用指定/收藏定位',
                      subtitle: '点名时直接提交已选定的定位（支持下方选点或收藏）',
                      onTap: _selectPresetMode,
                    ),
                    const SizedBox(height: 6),
                    _ModeOptionTile(
                      selected: mode == LocationMode.currentGps,
                      title: '使用本机当前位置',
                      subtitle: '点名时自动获取设备实时定位',
                      onTap: _selectCurrentGpsMode,
                      extra: mode == LocationMode.currentGps
                          ? _buildCurrentGpsExtra(
                              context,
                              lastReal: lastReal,
                              isLocating: isLocating,
                            )
                          : null,
                    ),
                    const SizedBox(height: 6),
                    _ModeOptionTile(
                      selected: mode == LocationMode.pickOnRollcall,
                      title: '每次点名时地图选点',
                      subtitle: '保持原版方式，点名时打开地图选点',
                      onTap: () {
                        _controller.usePickOnRollcall();
                        toastSuccess0('已切换为每次点名时地图选点');
                      },
                    ),
                    if (mode == LocationMode.preset && active != null) ...[
                      const SizedBox(height: 12),
                      _buildActivePresetStrip(context, active),
                    ],
                    const Divider(height: 22),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      secondary: Icon(
                        Icons.bolt_outlined,
                        color: scheme.primary,
                      ),
                      title: const Text('已收藏教室一键直达'),
                      subtitle: const Text(
                        '自动点名匹配到已收藏或已确认教室时跳过地图确认，直接切换定位并开始点名（长按「自动点名」可随时重选位置）',
                      ),
                      value: _controller.quickAutoRollcall,
                      onChanged: (enabled) {
                        _controller.setQuickAutoRollcall(enabled);
                        toastSuccess0(
                          enabled ? '已开启已收藏教室一键直达' : '已关闭一键直达，点名时将先地图确认',
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 12),

            // 课表教室批量解析与共享坐标快捷条
            Card(
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.school_outlined,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '课表教室与共享坐标',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          onPressed: _handleBatchResolveRooms,
                          icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                          label: const Text('一键解析课表教室并收藏'),
                        ),
                        FilledButton.tonalIcon(
                          onPressed: _handleExportToClassPulse,
                          icon: const Icon(Icons.send_outlined, size: 18),
                          label: const Text('导出课表+坐标给 ClassPulse'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () =>
                              exportCampusLocationsToClipboard(_controller),
                          icon: const Icon(Icons.copy_all_outlined, size: 18),
                          label: const Text('导出 JSON'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _handleImportJsonFromDialog,
                          icon: const Icon(
                            Icons.content_paste_go_outlined,
                            size: 18,
                          ),
                          label: const Text('导入 JSON'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),

            // Section 2: 我的收藏定位 Header + Search
            Row(
              children: [
                Expanded(
                  child: Text(
                    '常用收藏定位 (${allFavorites.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: _handleAddFavoriteManual,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('手动添加'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ],
            ),

            if (allFavorites.length >= 4 || _searchQuery.isNotEmpty) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _searchQuery = value),
                decoration: InputDecoration(
                  hintText: '搜索收藏名称或备注地址...',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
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
            ],

            const SizedBox(height: 10),

            // Section 3: Favorites List or Empty State
            if (allFavorites.isEmpty)
              _buildEmptyFavoritesCard(context, isLocating: isLocating)
            else if (filteredFavorites.isEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 28,
                  ),
                  child: Text(
                    '没有找到与 "$_searchQuery" 匹配的收藏定位',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              for (int i = 0; i < filteredFavorites.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _buildFavoriteCard(
                  context,
                  item: filteredFavorites[i],
                  isActive: mode == LocationMode.preset &&
                      selectedFav?.id == filteredFavorites[i].id,
                ),
              ],
          ],
        );
      }),
      bottomNavigationBar: Obx(
        () => _controller.isLocating.value
            ? const LinearProgressIndicator()
            : const SizedBox.shrink(),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddFavoriteMethodSheet,
        icon: const Icon(Icons.add_location_alt_outlined),
        label: const Text('添加收藏'),
      ),
    );
  }

  Widget _buildCurrentGpsExtra(
    BuildContext context, {
    required SavedLocation? lastReal,
    required bool isLocating,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (lastReal != null)
            Text(
              '最近定位：${lastReal.address.isNotEmpty ? lastReal.address : lastReal.formattedCoords} '
              '(${lastReal.crsLabel} · ±${lastReal.accuracy.round()}m)',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          else
            Text(
              '尚未缓存本机位置，点击下方刷新获取',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: isLocating ? null : _refreshCurrentGps,
                icon: isLocating
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 16),
                label: const Text('刷新'),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              TextButton.icon(
                onPressed: isLocating
                    ? null
                    : () => _handleFavoriteFromRealLocation(lastReal),
                icon: const Icon(Icons.star_border, size: 16),
                label: const Text('收藏当前位置'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActivePresetStrip(BuildContext context, SavedLocation active) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isFavorited = _controller.isCurrentCustomFavorited;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.place, size: 18, color: scheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  active.name.isNotEmpty ? active.name : '自定义定位',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const _ActiveBadge(label: '当前生效'),
            ],
          ),
          if (active.address.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              active.address,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            '${active.formattedCoords} · ${active.crsLabel} · ±${active.accuracy.round()}m',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              FilledButton.tonalIcon(
                onPressed: () => _pickCustomLocationOnMap(active),
                icon: const Icon(Icons.map_outlined, size: 16),
                label: const Text('地图重选'),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
              ),
              if (!isFavorited)
                OutlinedButton.icon(
                  onPressed: () => _favoriteLocation(active),
                  icon: const Icon(Icons.star_border, size: 16),
                  label: const Text('加入收藏'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyFavoritesCard(
    BuildContext context, {
    required bool isLocating,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          children: [
            Icon(
              Icons.bookmarks_outlined,
              size: 42,
              color: scheme.outline,
            ),
            const SizedBox(height: 12),
            Text(
              '还没有收藏定位',
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              '将常用教室、教学楼或图书馆加入收藏后，在首页或签到页即可一键切换',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _handleAddFavoriteFromMap,
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: const Text('从地图选点收藏'),
                ),
                OutlinedButton.icon(
                  onPressed: isLocating ? null : _handleAddFavoriteFromCurrentGps,
                  icon: const Icon(Icons.my_location, size: 18),
                  label: const Text('收藏当前真实位置'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFavoriteCard(
    BuildContext context, {
    required SavedLocation item,
    required bool isActive,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  item.isPinned ? Icons.push_pin : Icons.place_outlined,
                  size: 20,
                  color: item.isPinned ? scheme.primary : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                if (isActive) ...[
                  const SizedBox(width: 8),
                  const _ActiveBadge(label: '使用中'),
                ],
              ],
            ),
            const SizedBox(height: 8),
            if (item.address.isNotEmpty) ...[
              _InfoLine(
                icon: Icons.location_on_outlined,
                text: item.address,
              ),
              const SizedBox(height: 4),
            ],
            _InfoLine(
              icon: Icons.explore_outlined,
              text:
                  '${item.formattedCoords} · ${item.crsLabel} · ±${item.accuracy.round()}m',
            ),
            const Divider(height: 20),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 4,
                runSpacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: () {
                      _controller.togglePin(item.id);
                      toastSuccess0(
                        item.isPinned ? '已取消置顶' : '已置顶「${item.name}」',
                      );
                    },
                    icon: Icon(
                      item.isPinned
                          ? Icons.push_pin
                          : Icons.push_pin_outlined,
                      size: 18,
                    ),
                    label: Text(item.isPinned ? '取消置顶' : '置顶'),
                  ),
                  TextButton.icon(
                    onPressed: () => _handleEditFavorite(item),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('编辑'),
                  ),
                  TextButton.icon(
                    onPressed: () => _handleDeleteFavorite(item),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('删除'),
                    style: TextButton.styleFrom(
                      foregroundColor: scheme.error,
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: isActive
                        ? null
                        : () {
                            _controller.selectFavorite(item.id);
                            toastSuccess0('已切换定位：${item.name}');
                          },
                    icon: Icon(
                      isActive ? Icons.check : Icons.check_circle_outline,
                      size: 18,
                    ),
                    label: Text(isActive ? '使用中' : '设为当前'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _selectPresetMode() async {
    if (_controller.mode == LocationMode.preset &&
        _controller.activeLocation != null) {
      return;
    }

    final existingFav = _controller.selectedFavorite;
    if (existingFav != null) {
      await _controller.selectFavorite(existingFav.id);
      toastSuccess0('已切换为收藏定位：${existingFav.name}');
      return;
    }

    final preset = _controller.presetLocation;
    if (preset != null) {
      await _controller.setCustomLocation(
        preset.toSelectionResult(),
        name: preset.name,
        address: preset.address,
      );
      toastSuccess0('已切换为指定定位');
      return;
    }

    if (_controller.favorites.isNotEmpty) {
      final first = _controller.favorites.first;
      await _controller.selectFavorite(first.id);
      toastSuccess0('已切换为收藏定位：${first.name}');
      return;
    }

    await _pickCustomLocationOnMap(_controller.activeLocation);
  }

  Future<void> _selectCurrentGpsMode() async {
    final outcome = await _controller.useCurrentGps(fetchNow: true);
    if (!mounted) return;
    await handleLocationOutcomeToast(context, outcome);
  }

  Future<void> _refreshCurrentGps() async {
    final outcome = await _controller.refreshCurrentGps();
    if (!mounted) return;
    await handleLocationOutcomeToast(context, outcome);
  }

  Future<void> _pickCustomLocationOnMap(SavedLocation? initial) async {
    final picked = await Get.toNamed(
      AppRoute.mapLocationPickerPage,
      arguments: LocationPickerPageArgs(
        mode: LocationPickerMode.pickConfig,
        initialLatitude: initial?.latitude,
        initialLongitude: initial?.longitude,
        initialCrs: initial?.crs ?? CoordinateSystem.wgs84,
        title: '设置签到位置',
        confirmLabel: '设为当前定位',
      ),
    );
    if (picked is LocationSelectionResult) {
      await _controller.setCustomLocation(
        picked,
        name: picked.name,
        address: picked.address,
      );
      toastSuccess0('已更新签到定位');
    }
  }

  Future<void> _handleManualCoordConfig() async {
    final active = _controller.activeLocation;
    final result = await showManualCoordDialog(
      context,
      initialLat: active?.latitude,
      initialLon: active?.longitude,
      initialCrs: active?.crs ?? CoordinateSystem.wgs84,
      initialAccuracy: active?.accuracy ?? 30.0,
      title: '手动输入签到坐标',
      confirmLabel: '设为当前定位',
    );
    if (result == null) return;

    await _controller.setCustomLocation(result);
    toastSuccess0('已设置为当前签到定位');
  }

  Future<void> _favoriteLocation(SavedLocation loc) async {
    final defaultName =
        (loc.name == '自定义位置' || loc.name == '当前位置') ? null : loc.name;
    final edit = await showSaveFavoriteDialog(
      context,
      initialLat: loc.latitude,
      initialLon: loc.longitude,
      initialAccuracy: loc.accuracy,
      initialCrs: loc.crs,
      initialName: defaultName,
      initialAddress: loc.address,
      showSelectAfterSave: true,
      defaultSelectAfterSave: true,
    );
    if (edit == null) return;

    await _controller.addFavorite(
      name: edit.name,
      address: edit.address,
      latitude: edit.latitude,
      longitude: edit.longitude,
      accuracy: edit.accuracy,
      crs: edit.crs,
      isPinned: edit.isPinned,
      selectAfterSave: edit.selectAfterSave,
    );
    toastSuccess0('已收藏「${edit.name}」');
  }

  Future<void> _handleFavoriteFromRealLocation(SavedLocation? cached) async {
    if (cached != null) {
      await _favoriteLocation(cached);
      return;
    }
    await _handleAddFavoriteFromCurrentGps();
  }

  Future<void> _showAddFavoriteMethodSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (sheetContext) {
        final theme = Theme.of(sheetContext);
        final scheme = theme.colorScheme;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  '添加收藏定位',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              ListTile(
                leading: Icon(Icons.map_outlined, color: scheme.primary),
                title: const Text('从地图选点收藏'),
                subtitle: const Text('在地图上精确标注位置并命名保存'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _handleAddFavoriteFromMap();
                },
              ),
              ListTile(
                leading: Icon(Icons.my_location, color: scheme.primary),
                title: const Text('收藏当前真实位置'),
                subtitle: const Text('获取本机实时 GPS 坐标并保存为收藏'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _handleAddFavoriteFromCurrentGps();
                },
              ),
              ListTile(
                leading: Icon(
                  Icons.edit_location_alt_outlined,
                  color: scheme.primary,
                ),
                title: const Text('手动输入经纬度收藏'),
                subtitle: const Text('输入或粘贴经纬度并选择坐标系'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _handleAddFavoriteManual();
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Future<void> _handleAddFavoriteFromMap() async {
    final active = _controller.activeLocation;
    final picked = await Get.toNamed(
      AppRoute.mapLocationPickerPage,
      arguments: LocationPickerPageArgs(
        mode: LocationPickerMode.pickFavorite,
        initialLatitude: active?.latitude,
        initialLongitude: active?.longitude,
        initialCrs: active?.crs ?? CoordinateSystem.wgs84,
        title: '选择收藏位置',
        confirmLabel: '下一步',
      ),
    );
    if (picked is! LocationSelectionResult || !mounted) return;

    final edit = await showSaveFavoriteDialog(
      context,
      initialLat: picked.latitude,
      initialLon: picked.longitude,
      initialAccuracy: picked.accuracy,
      initialCrs: picked.crs,
      initialName: picked.name,
      initialAddress: picked.address,
      showSelectAfterSave: true,
      defaultSelectAfterSave: true,
    );
    if (edit == null) return;

    await _controller.addFavorite(
      name: edit.name,
      address: edit.address,
      latitude: edit.latitude,
      longitude: edit.longitude,
      accuracy: edit.accuracy,
      crs: edit.crs,
      isPinned: edit.isPinned,
      selectAfterSave: edit.selectAfterSave,
    );
    toastSuccess0('已收藏「${edit.name}」');
  }

  Future<void> _handleAddFavoriteFromCurrentGps() async {
    final outcome = await _controller.refreshCurrentGps();
    if (!mounted) return;

    final loc = outcome.location;
    if (!outcome.isSuccess || loc == null) {
      await handleLocationOutcomeToast(context, outcome);
      return;
    }

    final defaultName =
        (loc.name.isEmpty || loc.name == '当前位置' || loc.name == '自定义位置')
            ? null
            : loc.name;
    final edit = await showSaveFavoriteDialog(
      context,
      initialLat: loc.latitude,
      initialLon: loc.longitude,
      initialAccuracy: loc.accuracy,
      initialCrs: loc.crs,
      initialName: defaultName,
      initialAddress: loc.address,
      showSelectAfterSave: true,
      defaultSelectAfterSave: true,
    );
    if (edit == null) return;

    await _controller.addFavorite(
      name: edit.name,
      address: edit.address,
      latitude: edit.latitude,
      longitude: edit.longitude,
      accuracy: edit.accuracy,
      crs: edit.crs,
      isPinned: edit.isPinned,
      selectAfterSave: edit.selectAfterSave,
    );
    toastSuccess0('已收藏「${edit.name}」');
  }

  Future<void> _handleAddFavoriteManual() async {
    final active = _controller.activeLocation;
    final edit = await showSaveFavoriteDialog(
      context,
      initialLat: active?.latitude,
      initialLon: active?.longitude,
      initialAccuracy: active?.accuracy ?? 30.0,
      initialCrs: active?.crs ?? CoordinateSystem.wgs84,
      showCoordinates: true,
      showSelectAfterSave: true,
      defaultSelectAfterSave: true,
    );
    if (edit == null) return;

    await _controller.addFavorite(
      name: edit.name,
      address: edit.address,
      latitude: edit.latitude,
      longitude: edit.longitude,
      accuracy: edit.accuracy,
      crs: edit.crs,
      isPinned: edit.isPinned,
      selectAfterSave: edit.selectAfterSave,
    );
    toastSuccess0('已收藏「${edit.name}」');
  }

  Future<void> _handleEditFavorite(SavedLocation item) async {
    final edit = await showSaveFavoriteDialog(
      context,
      editing: item,
      showCoordinates: true,
      showSelectAfterSave: false,
    );
    if (edit == null) return;

    await _controller.updateFavorite(
      item.copyWith(
        name: edit.name,
        address: edit.address,
        latitude: edit.latitude,
        longitude: edit.longitude,
        accuracy: edit.accuracy,
        crs: edit.crs,
        isPinned: edit.isPinned,
      ),
    );
    toastSuccess0('已更新「${edit.name}」');
  }

  Future<void> _handleDeleteFavorite(SavedLocation item) async {
    final confirmed = await showDeleteFavoriteConfirmDialog(context, item);
    if (!confirmed) return;

    await _controller.deleteFavorite(item.id);
    toastSuccess0('已删除「${item.name}」');
  }

  Future<void> _handleMenuAction(String value) async {
    switch (value) {
      case 'batch_resolve':
        await _handleBatchResolveRooms();
      case 'export_classpulse':
        await _handleExportToClassPulse();
      case 'export_clipboard':
        await exportCampusLocationsToClipboard(_controller);
      case 'export_file':
        await exportCampusLocationsToFile(_controller);
      case 'import_clipboard':
        await _handleImportJsonFromDialog();
      case 'import_file':
        await importCampusLocationsFromFile(_controller);
    }
  }

  Future<void> _handleExportToClassPulse() async {
    await showExportCampusBundleDialog(
      context,
      controller: _controller,
    );
  }

  Future<void> _handleBatchResolveRooms() async {
    final result = await showBatchResolveTimetableRoomsDialog(
      context,
      controller: _controller,
    );
    if (!mounted || result == null) return;
    toastSuccess0(result.summary);
  }

  Future<void> _handleImportJsonFromDialog() async {
    final result = await showImportCampusLocationsJsonDialog(
      context,
      controller: _controller,
    );
    if (!mounted || result == null) return;
    toastSuccess0(result.summary);
  }
}

class _ModeOptionTile extends StatelessWidget {
  const _ModeOptionTile({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.extra,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Material(
      color: selected
          ? scheme.primaryContainer.withValues(alpha: 0.35)
          : scheme.surfaceContainerLow.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.65)
                  : scheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: selected ? scheme.primary : scheme.outline,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (extra != null) extra!,
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 「使用中」小标签，样式与 AccountManagerPage 的 _CurrentBadge 保持一致。
class _ActiveBadge extends StatelessWidget {
  const _ActiveBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        label,
        style: TextStyle(color: scheme.onPrimaryContainer, fontSize: 12),
      ),
    );
  }
}

/// 卡片内信息行，样式与 AccountManagerPage 的 _InfoLine 保持一致。
class _InfoLine extends StatelessWidget {
  const _InfoLine({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: scheme.outline),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
