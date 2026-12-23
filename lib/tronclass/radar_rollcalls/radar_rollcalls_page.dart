import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:get/get.dart';
import 'package:tronclass/common/toast.dart';
import 'package:tronclass/routes.dart';
import 'package:tronclass/tronclass/location/location_dialogs.dart';
import 'package:tronclass/tronclass/location/location_models.dart';

import 'location_selection.dart';
import 'radar_rollcalls_controller.dart';

class RadarRollcallsPageArgs {
  final int rollcallId;

  /// 自动点名：用户在地图页确认后的位置，进入页面后直接提交。
  final LocationSelectionResult? initialSelection;
  final String? locationLabel;

  RadarRollcallsPageArgs({
    required this.rollcallId,
    this.initialSelection,
    this.locationLabel,
  });
}

class RadarRollcallsPage extends StatefulWidget {
  const RadarRollcallsPage({super.key, required this.args});

  final RadarRollcallsPageArgs args;

  @override
  State<RadarRollcallsPage> createState() => _RadarRollcallsPageState();
}

class _RadarRollcallsPageState extends State<RadarRollcallsPage> {
  static const Color _tealTop = Color(0xFF01b9bb);
  static const Color _tealBottom = Color(0xFF29cbcd);
  static const Color _tealButton = Color(0xFF20bec8);
  static const Color _tealDark = Color(0xFF008B8D);

  late final String _controllerTag;
  late final RadarRollcallsController controller;

  @override
  void initState() {
    super.initState();
    _controllerTag = widget.args.rollcallId.toString();
    if (Get.isRegistered<RadarRollcallsController>(tag: _controllerTag)) {
      Get.delete<RadarRollcallsController>(tag: _controllerTag, force: true);
    }
    controller = Get.put(
      RadarRollcallsController(rollcallId: widget.args.rollcallId),
      tag: _controllerTag,
    );
    if (widget.args.initialSelection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;
        await controller.signWithSelection(
          widget.args.initialSelection!,
          label: widget.args.locationLabel,
        );
      });
    }
  }

  @override
  void dispose() {
    if (Get.isRegistered<RadarRollcallsController>(tag: _controllerTag)) {
      Get.delete<RadarRollcallsController>(tag: _controllerTag);
    }
    super.dispose();
  }

  Future<void> _handleSignPressed() async {
    final gpsFailure = await controller.startRollcall();
    if (!mounted) return;
    if (gpsFailure != null && !gpsFailure.isSuccess) {
      await handleLocationOutcomeToast(context, gpsFailure);
    }
  }

  Future<void> _handleRetryPressed() async {
    controller.restartRadar();
    await _handleSignPressed();
  }

  Future<void> _handleSwitchFavorite() async {
    if (controller.isBusy) return;
    final locationManager = controller.locationManager;
    final selectedId = locationManager.mode == LocationMode.preset
        ? locationManager.selectedFavorite?.id
        : null;

    final chosen = await showFavoritePickerSheet(
      context,
      controller: locationManager,
      selectedId: selectedId,
      onManageTap: () => Get.toNamed(AppRoute.locationManagerPage),
    );
    if (!mounted || chosen == null) return;

    await locationManager.selectFavorite(chosen.id);
    if (!mounted) return;
    toastSuccess0('已切换定位：${chosen.name}');
  }

  Future<void> _handleUseCurrentGps() async {
    if (controller.isBusy || controller.locationManager.isLocating.value) {
      return;
    }
    final outcome = await controller.locationManager.useCurrentGps(
      fetchNow: true,
    );
    if (!mounted) return;
    await handleLocationOutcomeToast(context, outcome);
  }

  Future<void> _handlePickOnMap() async {
    if (controller.isBusy) return;
    await controller.openLocationPicker();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_tealTop, _tealBottom],
          ),
        ),
        child: Column(
          children: [
            // 上半部分：渐变背景 + SafeArea 内容
            Expanded(
              child: SafeArea(
                bottom: false,
                child: Column(
                  children: [
                    // 顶部标题栏
                    Container(
                      height: 60,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Get.back(),
                            icon: const Icon(
                              Icons.arrow_back_ios,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                          const Expanded(
                            child: Center(
                              child: Text(
                                '雷达点名',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 48), // 平衡左侧按钮
                        ],
                      ),
                    ),

                    // 中间状态区域
                    Expanded(
                      child: Obx(() {
                        switch (controller.currentState.value) {
                          case RadarRollcallState.radar:
                            return _buildRadarContent();
                          case RadarRollcallState.success:
                            return Center(child: _buildSuccessContent());
                          case RadarRollcallState.failure:
                            return Center(child: _buildFailureContent());
                        }
                      }),
                    ),
                  ],
                ),
              ),
            ),

            // 底部白色圆角卡片 - 不在 SafeArea 内，自行处理底部安全区
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + bottomInset),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(20),
                  topRight: Radius.circular(20),
                ),
              ),
              child: Obx(() => _buildBottomSection(context)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRadarContent() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        // 状态文本
        Obx(() {
          String statusText = '';
          if (controller.isLocating.value ||
              controller.locationManager.isLocating.value) {
            statusText = '正在获取当前位置...';
          } else if (controller.isScanning.value) {
            statusText = '正在签到...';
          }
          return SizedBox(
            height: 24,
            child: Text(
              statusText,
              style: const TextStyle(
                fontSize: 16,
                color: Colors.white,
                fontWeight: FontWeight.w400,
              ),
            ),
          );
        }),

        const SizedBox(height: 12),

        // 雷达图标 - 紧贴底部并在小屏自动缩放避免溢出
        Flexible(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 230, maxWidth: 230),
            child: SvgPicture.asset(
              'assets/images/rollcalls_icon-radar.svg',
              width: 230,
              height: 230,
              fit: BoxFit.contain,
              colorFilter: const ColorFilter.mode(
                Colors.white,
                BlendMode.srcIn,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSuccessContent() {
    final locationLabel = controller.usedLocationLabel.value.trim();
    final timeText = controller.signedAtText.value.isNotEmpty
        ? controller.signedAtText.value
        : DateTime.now().toString().substring(0, 16);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 成功状态图标
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 190),
            child: Image.asset(
              'assets/images/radar-rollcall-success.png',
              fit: BoxFit.contain,
            ),
          ),

          const SizedBox(height: 24),

          // 成功文字
          const Text(
            '签到成功',
            style: TextStyle(
              fontSize: 18,
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 8),

          // 时间信息
          Text(
            timeText,
            style: const TextStyle(
              fontSize: 15,
              color: Colors.white,
              fontWeight: FontWeight.w400,
            ),
          ),

          if (locationLabel.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.place_outlined,
                    size: 15,
                    color: Colors.white,
                  ),
                  const SizedBox(width: 4),
                  Flexible(
                    child: Text(
                      '定位：$locationLabel',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: Colors.white,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFailureContent() {
    final msg = controller.errorMessage.value.trim().isNotEmpty
        ? controller.errorMessage.value.trim()
        : '签到失败，请重试';

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 失败状态图标
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: Image.asset(
              'assets/images/radar-rollcall-failed.png',
              fit: BoxFit.contain,
            ),
          ),

          const SizedBox(height: 22),

          // 失败文字
          const Text(
            '签到失败',
            style: TextStyle(
              fontSize: 18,
              color: Colors.white,
              fontWeight: FontWeight.bold,
            ),
          ),

          const SizedBox(height: 8),

          // 错误信息
          Text(
            msg,
            style: const TextStyle(
              fontSize: 15,
              color: Colors.white,
              fontWeight: FontWeight.w400,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomSection(BuildContext context) {
    final state = controller.currentState.value;
    if (state == RadarRollcallState.success) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: _buildBottomButton(),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildLocationSummaryCard(context),
        const SizedBox(height: 18),
        _buildBottomButton(),
      ],
    );
  }

  Widget _buildLocationSummaryCard(BuildContext context) {
    final locationManager = controller.locationManager;
    final mode = locationManager.mode;
    final modeLabel = locationManager.modeLabel;
    final title = locationManager.summaryTitle;
    final subtitle = locationManager.summarySubtitle;
    final activeLoc = locationManager.activeLocation;
    final isManagerLocating = locationManager.isLocating.value;
    final isActionDisabled = controller.isBusy || isManagerLocating;

    final IconData modeIcon;
    switch (mode) {
      case LocationMode.currentGps:
        modeIcon = Icons.my_location;
      case LocationMode.preset:
        modeIcon = locationManager.selectedFavorite != null
            ? Icons.bookmark_rounded
            : Icons.place_rounded;
      case LocationMode.pickOnRollcall:
        modeIcon = Icons.map_outlined;
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF5FAFA),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFD8EFEF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: _tealTop.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(modeIcon, size: 18, color: _tealDark),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '当前签到定位',
                          style: TextStyle(
                            fontSize: 11,
                            color: Color(0xFF6B7B7E),
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: _tealTop.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            modeLabel,
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: _tealDark,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1F2D30),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFF5F6F73),
                      ),
                    ),
                    if (activeLoc != null &&
                        activeLoc.address.trim().isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        '${activeLoc.formattedCoords} · ${activeLoc.crsLabel}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Color(0xFF839498),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 9),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _buildQuickActionPill(
                icon: Icons.bookmarks_outlined,
                label: '切换收藏',
                selected:
                    mode == LocationMode.preset &&
                    locationManager.selectedFavorite != null,
                onPressed: isActionDisabled ? null : _handleSwitchFavorite,
              ),
              _buildQuickActionPill(
                icon: Icons.my_location,
                label: isManagerLocating ? '定位中' : '当前位置',
                selected: mode == LocationMode.currentGps,
                loading: isManagerLocating,
                onPressed: isActionDisabled ? null : _handleUseCurrentGps,
              ),
              _buildQuickActionPill(
                icon: Icons.add_location_alt_outlined,
                label: '地图选点',
                selected: mode == LocationMode.pickOnRollcall,
                onPressed: isActionDisabled ? null : _handlePickOnMap,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionPill({
    required IconData icon,
    required String label,
    required bool selected,
    bool loading = false,
    required VoidCallback? onPressed,
  }) {
    final fgColor = selected ? _tealDark : const Color(0xFF3E5054);
    final bgColor = selected ? _tealTop.withValues(alpha: 0.14) : Colors.white;
    final borderColor = selected
        ? _tealTop.withValues(alpha: 0.55)
        : const Color(0xFFD2E2E3);

    return OutlinedButton.icon(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        foregroundColor: fgColor,
        backgroundColor: bgColor,
        side: BorderSide(color: borderColor, width: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
      ),
      icon: loading
          ? SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: fgColor,
              ),
            )
          : Icon(icon, size: 14),
      label: Text(label),
    );
  }

  Widget _buildBottomButton() {
    final isLocating =
        controller.isLocating.value ||
        controller.locationManager.isLocating.value;
    final isBusy = controller.isBusy;

    switch (controller.currentState.value) {
      case RadarRollcallState.radar:
        final String label;
        if (isLocating) {
          label = '定位中';
        } else if (controller.isScanning.value) {
          label = '签到中';
        } else {
          label = '签到';
        }
        return _buildCircleActionButton(
          label: label,
          onPressed: isBusy ? null : _handleSignPressed,
        );

      case RadarRollcallState.success:
        return _buildCircleActionButton(
          label: '完成',
          onPressed: () => Get.back(),
        );

      case RadarRollcallState.failure:
        final String label;
        if (isLocating) {
          label = '定位中';
        } else if (controller.isScanning.value) {
          label = '签到中';
        } else {
          label = '重试';
        }
        return _buildCircleActionButton(
          label: label,
          onPressed: isBusy ? null : _handleRetryPressed,
        );
    }
  }

  Widget _buildCircleActionButton({
    required String label,
    required VoidCallback? onPressed,
  }) {
    return Center(
      child: SizedBox(
        width: 120,
        height: 120,
        child: ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: _tealButton,
            foregroundColor: Colors.white,
            disabledBackgroundColor: _tealButton.withValues(alpha: 0.78),
            disabledForegroundColor: Colors.white,
            shape: const CircleBorder(),
            elevation: 0,
          ),
          child: Text(
            label,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}
