import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'package:tronclass/common/toast.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/location/location_dialogs.dart';
import 'package:tronclass/tronclass/location/location_manager_controller.dart';
import 'package:tronclass/tronclass/location/location_models.dart';
import 'package:tronclass/tronclass/radar_rollcalls/location_selection.dart';
import 'package:tronclass/tronclass/location/auto_rollcall_button.dart';

/// 首页「签到定位」快捷卡片，样式与首页扫码/签到卡片和账号卡片保持一致。
class HomeLocationCard extends StatelessWidget {
  const HomeLocationCard({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = LocationManagerController.ensure();

    return Obx(() {
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final mode = controller.mode;
      final active = controller.activeLocation;
      final selectedFav = controller.selectedFavorite;
      final isLocating = controller.isLocating.value;
      final allFavorites = controller.favorites.toList();

      final quickFavorites = allFavorites.take(8).toList();
      final hasMoreFavorites = allFavorites.length > 8;

      final IconData modeIcon;
      final Color modeIconColor;
      final Color badgeBg;
      final Color badgeFg;

      switch (mode) {
        case LocationMode.currentGps:
          modeIcon = Icons.my_location;
          modeIconColor = scheme.primary;
          badgeBg = scheme.primaryContainer;
          badgeFg = scheme.onPrimaryContainer;
        case LocationMode.preset:
          modeIcon = selectedFav != null
              ? Icons.star_rounded
              : Icons.location_on;
          modeIconColor = scheme.primary;
          badgeBg = selectedFav != null
              ? scheme.primaryContainer
              : scheme.secondaryContainer;
          badgeFg = selectedFav != null
              ? scheme.onPrimaryContainer
              : scheme.onSecondaryContainer;
        case LocationMode.pickOnRollcall:
          modeIcon = Icons.touch_app_outlined;
          modeIconColor = scheme.onSurfaceVariant;
          badgeBg = scheme.surfaceContainerHigh;
          badgeFg = scheme.onSurfaceVariant;
      }

      final summarySubtitle = controller.summarySubtitle;
      final showCoordsRow = active != null;
      final subtitleHasCoords =
          active != null && summarySubtitle.contains(active.formattedCoords);

      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              spreadRadius: 1,
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Row 1: 标题、模式徽标与管理入口
            Row(
              children: [
                Icon(modeIcon, size: 20, color: modeIconColor),
                const SizedBox(width: 8),
                Text(
                  '签到定位',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        controller.modeLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: badgeFg,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                TextButton(
                  onPressed: () => Get.toNamed(AppRoute.locationManagerPage),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('管理'),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // Row 2: 当前生效定位摘要框
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          controller.summaryTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (summarySubtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            summarySubtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (showCoordsRow) ...[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (!subtitleHasCoords)
                                Text(
                                  active.formattedCoords,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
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
                                  '${active.crsLabel} · ±${active.accuracy.round()}m',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (mode == LocationMode.currentGps) ...[
                    const SizedBox(width: 4),
                    if (isLocating)
                      const SizedBox(
                        width: 36,
                        height: 36,
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else
                      IconButton(
                        tooltip: '刷新当前位置',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.refresh, size: 20),
                        onPressed: () =>
                            _refreshCurrentGps(context, controller),
                      ),
                  ] else if (mode == LocationMode.preset &&
                      active != null &&
                      !controller.isCurrentCustomFavorited) ...[
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: '收藏当前定位',
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.star_border,
                        size: 20,
                        color: scheme.primary,
                      ),
                      onPressed: () =>
                          _favoriteActiveLocation(context, controller, active),
                    ),
                  ],
                ],
              ),
            ),

            // Row 3: 常用收藏快捷切换 Chip
            if (quickFavorites.isNotEmpty) ...[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int i = 0; i < quickFavorites.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      _buildFavoriteChip(
                        context: context,
                        controller: controller,
                        item: quickFavorites[i],
                        isSelected:
                            mode == LocationMode.preset &&
                            selectedFav?.id == quickFavorites[i].id,
                      ),
                    ],
                    if (hasMoreFavorites) ...[
                      const SizedBox(width: 8),
                      ActionChip(
                        label: const Text('全部...'),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        onPressed: () =>
                            _openFavoritesSheet(context, controller),
                      ),
                    ],
                  ],
                ),
              ),
            ],

            const SizedBox(height: 12),

            // Row 4: 4 个主操作按钮（当前位置 / 地图选点 / 自动点名 / 收藏位置）
            Row(
              children: [
                Expanded(
                  child: _buildCompactActionButton(
                    isTonal: mode == LocationMode.currentGps,
                    onPressed: isLocating
                        ? null
                        : () => _useCurrentGps(context, controller),
                    icon: isLocating
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location, size: 16),
                    label: '当前位置',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildCompactActionButton(
                    isTonal: true,
                    onPressed: () => _pickOnMap(context, controller, active),
                    icon: const Icon(Icons.map_outlined, size: 16),
                    label: '地图选点',
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(child: AutoRollcallButton(controller: controller)),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildCompactActionButton(
                    isTonal: false,
                    onPressed: () {
                      if (allFavorites.isNotEmpty) {
                        _openFavoritesSheet(context, controller);
                      } else {
                        Get.toNamed(AppRoute.locationManagerPage);
                      }
                    },
                    icon: const Icon(Icons.bookmarks_outlined, size: 16),
                    label: '收藏位置',
                  ),
                ),
              ],
            ),

            const SizedBox(height: 8),

            // Row 5: 已收藏教室一键直达快捷开关
            Row(
              children: [
                Icon(
                  Icons.bolt_outlined,
                  size: 15,
                  color: controller.quickAutoRollcall
                      ? scheme.primary
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    controller.quickAutoRollcall
                        ? '已收藏教室一键直达已开启（长按自动点名可重选）'
                        : '已收藏教室一键直达已关闭（每次点名先地图确认）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  selected: controller.quickAutoRollcall,
                  label: const Text('一键直达'),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onSelected: (enabled) {
                    controller.setQuickAutoRollcall(enabled);
                    toastSuccess0(
                      enabled ? '已开启已收藏教室一键直达' : '已关闭一键直达，点名时将先地图确认',
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      );
    });
  }

  Widget _buildFavoriteChip({
    required BuildContext context,
    required LocationManagerController controller,
    required SavedLocation item,
    required bool isSelected,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return ChoiceChip(
      selected: isSelected,
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      avatar: item.isPinned
          ? Icon(
              Icons.push_pin,
              size: 14,
              color: isSelected ? scheme.onSecondaryContainer : scheme.primary,
            )
          : null,
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 140),
        child: Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      onSelected: (_) {
        controller.selectFavorite(item.id);
        toastSuccess0('已切换定位：${item.name}');
      },
    );
  }

  Widget _buildCompactActionButton({
    required bool isTonal,
    required VoidCallback? onPressed,
    required Widget icon,
    required String label,
  }) {
    final content = FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [icon, const SizedBox(width: 4), Text(label, maxLines: 1)],
      ),
    );

    final style = ButtonStyle(
      padding: WidgetStateProperty.all(
        const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      ),
      minimumSize: WidgetStateProperty.all(const Size(0, 38)),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    if (isTonal) {
      return FilledButton.tonal(
        onPressed: onPressed,
        style: style,
        child: content,
      );
    }
    return OutlinedButton(onPressed: onPressed, style: style, child: content);
  }

  Future<void> _useCurrentGps(
    BuildContext context,
    LocationManagerController controller,
  ) async {
    final outcome = await controller.useCurrentGps(fetchNow: true);
    if (!context.mounted) return;
    await handleLocationOutcomeToast(context, outcome);
  }

  Future<void> _refreshCurrentGps(
    BuildContext context,
    LocationManagerController controller,
  ) async {
    final outcome = await controller.refreshCurrentGps();
    if (!context.mounted) return;
    await handleLocationOutcomeToast(context, outcome);
  }

  Future<void> _pickOnMap(
    BuildContext context,
    LocationManagerController controller,
    SavedLocation? active,
  ) async {
    final result = await Get.toNamed(
      AppRoute.mapLocationPickerPage,
      arguments: LocationPickerPageArgs(
        mode: LocationPickerMode.pickConfig,
        initialLatitude: active?.latitude,
        initialLongitude: active?.longitude,
        initialCrs: active?.crs ?? CoordinateSystem.wgs84,
        title: '设置签到位置',
        confirmLabel: '设为当前定位',
      ),
    );
    if (result is LocationSelectionResult) {
      await controller.setCustomLocation(
        result,
        name: result.name,
        address: result.address,
      );
      toastSuccess0('已更新签到定位');
    }
  }

  Future<void> _favoriteActiveLocation(
    BuildContext context,
    LocationManagerController controller,
    SavedLocation active,
  ) async {
    final defaultName = (active.name == '自定义位置' || active.name == '当前位置')
        ? null
        : active.name;
    final edit = await showSaveFavoriteDialog(
      context,
      initialLat: active.latitude,
      initialLon: active.longitude,
      initialAccuracy: active.accuracy,
      initialCrs: active.crs,
      initialName: defaultName,
      initialAddress: active.address,
      showSelectAfterSave: true,
      defaultSelectAfterSave: true,
    );
    if (edit == null) return;

    await controller.addFavorite(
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

  Future<void> _openFavoritesSheet(
    BuildContext context,
    LocationManagerController controller,
  ) async {
    final selected = await showFavoritePickerSheet(
      context,
      controller: controller,
      selectedId: controller.mode == LocationMode.preset
          ? controller.selectedFavorite?.id
          : null,
      onAddTap: () => _addFavoriteFromMap(context, controller),
      onManageTap: () => Get.toNamed(AppRoute.locationManagerPage),
    );
    if (selected != null) {
      controller.selectFavorite(selected.id);
      toastSuccess0('已切换定位：${selected.name}');
    }
  }

  Future<void> _addFavoriteFromMap(
    BuildContext context,
    LocationManagerController controller,
  ) async {
    final active = controller.activeLocation;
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
    if (picked is! LocationSelectionResult || !context.mounted) return;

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

    await controller.addFavorite(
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
}
