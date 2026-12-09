import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/android_platform.dart';
import '../services/progress_feature_availability.dart';
import 'progress_notification_preview.dart';

/// ColorOS-only controls. Provider/configuration failures stay visible, and all
/// results describe submission rather than claiming the system displayed a card.
class FluidCloudDiagnostics extends StatefulWidget {
  const FluidCloudDiagnostics({
    super.key,
    required this.isZh,
    required this.value,
    required this.onChanged,
  });

  final bool isZh;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  State<FluidCloudDiagnostics> createState() => _FluidCloudDiagnosticsState();
}

class _FluidCloudDiagnosticsState extends State<FluidCloudDiagnostics>
    with WidgetsBindingObserver {
  Map<String, Object?>? _status;
  Map<String, Object?>? _result;
  Map<String, Object?>? _stopError;
  bool _loading = true;
  bool _queryFailed = false;
  bool _busy = false;
  bool _running = false;
  bool _stopped = false;
  bool _ended = false;
  int _refreshGeneration = 0;
  Timer? _testTimer;

  bool get _isZh => widget.isZh;

  String _tr(String zh, String en) => _isZh ? zh : en;

  static String _text(Object? value) => value?.toString().trim() ?? '';

  static bool _accepted(Map<String, Object?>? result) =>
      result?['accepted'] == true &&
      (result?['delivery'] == 'fluidcloud' ||
          result?['delivery'] == 'live_update');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _testTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final generation = ++_refreshGeneration;
    setState(() => _loading = true);
    final status = await AndroidPlatformBridge.fluidCloudStatus();
    if (!mounted || generation != _refreshGeneration) return;
    setState(() {
      // Keep the known ColorOS entry visible when a later query fails.
      if (status != null) _status = Map.of(status);
      _queryFailed = status == null;
      _loading = false;
    });
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _result = null;
      _stopError = null;
      _stopped = false;
      _ended = false;
    });
    Map<String, Object?>? result;
    try {
      result = await AndroidPlatformBridge.testFluidCloud();
    } catch (error) {
      result = {
        'accepted': false,
        'delivery': 'unavailable',
        'code': 'bridge_error',
        'message': error.toString(),
      };
    }
    if (!mounted) return;
    final response =
        result ??
        {
          'accepted': false,
          'delivery': 'unavailable',
          'code': 'bridge_unavailable',
          'message': 'No response from the Android test bridge',
        };
    setState(() {
      _result = Map.of(response);
      _busy = false;
      _running = _accepted(response);
    });
    _testTimer?.cancel();
    if (_running) {
      // The native session also expires at 20 s; this timer only updates the UI.
      _testTimer = Timer(const Duration(seconds: 20), () {
        if (!mounted) return;
        setState(() {
          _running = false;
          _ended = true;
        });
        unawaited(_refresh());
      });
    }
    await _refresh();
  }

  Future<void> _stop() async {
    setState(() => _busy = true);
    try {
      await AndroidPlatformBridge.stopFluidCloudTest();
      if (!mounted) return;
      _testTimer?.cancel();
      setState(() {
        _busy = false;
        _running = false;
        _stopped = true;
        _stopError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _stopError = {
          'code': error is PlatformException ? error.code : 'stop_failed',
          'message': error is PlatformException
              ? error.message
              : error.toString(),
        };
      });
    }
    await _refresh();
  }

  String _explain(String code) => switch (code) {
    'integration_unconfigured' => _tr(
      '当前构建未配置可用的 OPPO 接入标识。正式版本需要开发者完成平台接入。',
      'This build has no usable OPPO integration identifiers. Production requires developer onboarding.',
    ),
    'provider_unavailable' => _tr(
      '端侧意图服务不可达。检查系统版本及对应厂商服务；可用时会采用 Android 16 标准 Live Update。',
      'The intent provider is unreachable. Check the OS and vendor service; Android 16 Live Update can be used when available.',
    ),
    '10101001' => _tr(
      'OPPO 接入权限/包名白名单未获授权。需开发者联系 OPPO 开通，普通用户设置无法补齐正式权限。',
      'OPPO integration permission/package allowlisting is missing. The developer must obtain OPPO authorization; user settings cannot grant it.',
    ),
    '10101002' => _tr(
      'OPPO 接入权限已过期，需开发者联系 OPPO 续期或重新授权。',
      'OPPO integration permission has expired. The developer must contact OPPO to renew authorization.',
    ),
    '10102001' => _tr(
      '流体云参数校验失败，请复制诊断详情交给开发者核对。',
      'Fluid Cloud parameter validation failed. Copy the diagnostic details for the developer.',
    ),
    '10103002' => _tr(
      '调用频次超出 OPPO 限制，请稍后重试；持续出现时请保留诊断详情。',
      'The OPPO request rate limit was exceeded. Retry later and retain diagnostics if it persists.',
    ),
    '10103004' => _tr(
      '流体云实体数量达到系统上限，请稍后重试，或将详情交给开发者核查卡片清理。',
      'The Fluid Cloud entity limit was reached. Retry later or ask the developer to check card cleanup using these diagnostics.',
    ),
    '10103005' => _tr(
      '当前系统或服务版本不支持此流体云能力，请检查系统更新，或使用可用的标准 Live Update。',
      'The OS or service version does not support this Fluid Cloud capability. Check system updates or use standard Live Update when available.',
    ),
    '10103003' => _tr(
      'OPPO 返回服务或授权开关未启用。检查小布建议授权及对应厂商开关，再重新检测。',
      'OPPO reports a disabled service or authorization switch. Check Xiaobu Suggestions authorization and vendor settings, then recheck.',
    ),
    'no_permission' ||
    'notification_permission_denied' ||
    'notifications_disabled' => _tr(
      '系统通知权限或应用通知开关未开启，请检查下方系统通知设置。',
      'Notification permission or the app notification switch is off. Check system notification settings.',
    ),
    'promotion_disabled' => _tr(
      '系统「允许实时更新」未开启，请进入实时更新设置开启；普通通知权限不能替代此开关。',
      'Allow live updates is off. Open Live Update settings; ordinary notification permission is a separate control.',
    ),
    'progress_channel_minimized' => _tr(
      '进度通知渠道已最小化，重要性过低，无法提升为实时更新。请在系统通知设置中取消最小化或恢复默认进度通知。',
      'The progress channel is minimized and cannot be promoted to a live update. Remove minimization or restore the default progress notification settings.',
    ),
    'progress_channel_disabled' || 'progress_channel_blocked' => _tr(
      '进度通知渠道已关闭，请在应用通知设置中开启。',
      'The progress notification channel is disabled. Enable it in app notification settings.',
    ),
    'stop_failed' => _tr(
      '系统未确认停止测试，请重试停止；若仍失败，请保留诊断原文。',
      'The system did not confirm that the test stopped. Retry stopping it and retain the original diagnostics if it persists.',
    ),
    'status_query_failed' || 'bridge_unavailable' || 'bridge_error' => _tr(
      '无法读取原生结果。请重新检测；若仍失败，请保留诊断详情。',
      'The native result could not be read. Recheck and retain diagnostic details if it persists.',
    ),
    _ => _tr(
      '系统返回此状态；请查看诊断详情中的原文，检查通知权限与对应厂商开关。',
      'The system returned this status. Read the original diagnostic details and check notification permission and vendor settings.',
    ),
  };

  Widget _error(String label, String code) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        '$label · $code\n${_explain(code)}',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.error),
      ),
    ),
  );

  Widget _action({
    required Key key,
    required String label,
    required VoidCallback? onPressed,
  }) => TextButton(
    key: key,
    style: TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    ),
    onPressed: onPressed,
    child: Text(label, textAlign: TextAlign.center),
  );

  @override
  Widget build(BuildContext context) {
    final status = _status;
    if (!shouldShowFluidCloudProgressSetting(status)) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final body = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: scheme.onSurfaceVariant);
    final configured = isFluidCloudIntegrationConfigured(status);
    final integration = isFluidCloudIntegrationAvailable(status);
    final provider = status?['intentShareAvailable'] == true;
    final liveUpdates = status?['liveUpdatesSupported'] == true;
    final demo = status?['usingDemoTemplate'] == true;
    final available = canEnableFluidCloudProgress(status) && !_queryFailed;
    final availabilityCode = !integration && !liveUpdates
        ? 'integration_unconfigured'
        : !provider && !liveUpdates
        ? 'provider_unavailable'
        : '';
    final lastCode = _text(status?['lastErrorCode']);
    final resultCode = _text(_result?['code']);
    final resultAccepted = _accepted(_result);
    final route = _result?['delivery'] == 'live_update'
        ? 'Android Live Update'
        : _tr('OPPO 流体云', 'OPPO Fluid Cloud');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(height: 24, color: scheme.outlineVariant),
          Semantics(
            header: true,
            child: Text(
              _tr('OPPO 流体云', 'OPPO Fluid Cloud'),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          const SizedBox(height: 8),
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _tr('允许将进度展示在流体云上', 'Show progress in Fluid Cloud'),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Switch(
                      key: const ValueKey('fluid-cloud-progress-switch'),
                      value: available && widget.value,
                      onChanged: available ? widget.onChanged : null,
                    ),
                  ],
                ),
                Text(
                  _tr(
                    '向系统提交任务进度；胶囊与卡片由系统决定是否显示及最终样式。',
                    'Submit task progress to the system, which decides whether and how to display a capsule or card.',
                  ),
                  style: body,
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Text(
            demo
                ? _tr(
                    '调试样例模式 · 非正式接入',
                    'Debug sample mode · No production authorization',
                  )
                : configured
                ? _tr(
                    '已配置正式接入标识 · 展示仍受系统控制',
                    'Production identifiers configured · Display remains system-controlled',
                  )
                : liveUpdates
                ? _tr(
                    'OPPO 正式接入未配置；可使用 Android 标准 Live Update，展示由系统决定。',
                    'OPPO production integration is not configured. Standard Android Live Update is available, with display controlled by the system.',
                  )
                : _tr(
                    '正式接入需 OPPO 平台授权；普通系统设置不能授予正式接入权限。',
                    'Production requires OPPO platform authorization; ordinary system settings cannot grant integration permission.',
                  ),
            style: Theme.of(context).textTheme.labelLarge,
          ),
          if (demo) ...[
            const SizedBox(height: 8),
            Text(
              _tr(
                '官方样例调测需联系 OPPO 获取调测 APK，并在「智慧建议服务」App 切换测试环境、启用小布建议授权。正式接入仍需平台授权。',
                'For official sample testing, obtain the debug APK from OPPO, switch the Smart Suggestions Service app to its test environment, and enable Xiaobu Suggestions authorization. Production still needs platform approval.',
              ),
              style: body,
            ),
          ],
          if (RegExp(
                r'^v?14(?:\.|$)',
                caseSensitive: false,
              ).hasMatch(_text(status?['colorOsVersion'])) &&
              status?['legacyIconConfigured'] == false) ...[
            const SizedBox(height: 8),
            Text(
              _tr(
                'ColorOS 14：开发者需为 oppoFluidCloudLegacyIconUrl 配置真实可访问的 HTTPS 图标资源。',
                'ColorOS 14: the developer must configure oppoFluidCloudLegacyIconUrl with an accessible HTTPS icon resource.',
              ),
              style: body,
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              Text(
                _tr('端侧意图服务：', 'Intent provider: ') +
                    (provider
                        ? _tr('可达', 'Reachable')
                        : _tr('不可达', 'Unreachable')),
                style: body,
              ),
              Text(
                'Android Live Update: ${liveUpdates ? _tr('支持', 'Supported') : _tr('不支持', 'Unsupported')}',
                style: body,
              ),
            ],
          ),
          if (liveUpdates && status?['promotedNotificationsAllowed'] == false)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _tr(
                  '系统未允许提升通知，Live Update 不保证出现胶囊。',
                  'Promoted notifications are not allowed; Live Update is not guaranteed to appear as a capsule.',
                ),
                style: body,
              ),
            ),
          if (liveUpdates && status?['progressChannelEnabled'] == false)
            _error(
              _tr('标准进度通知受限', 'Standard progress is restricted'),
              'progress_channel_disabled',
            ),
          if (liveUpdates &&
              status?['progressChannelEnabled'] == true &&
              status?['progressChannelPromotable'] == false)
            _error(
              _tr('进度通知已最小化', 'Progress notification minimized'),
              'progress_channel_minimized',
            ),
          if (availabilityCode.isNotEmpty)
            _error(_tr('当前不可用', 'Currently unavailable'), availabilityCode),
          if (_queryFailed)
            _error(_tr('状态查询失败', 'Status query failed'), 'status_query_failed'),
          if (lastCode.isNotEmpty && lastCode != '0')
            _error(_tr('最近原生错误', 'Last native error'), lastCode),
          const SizedBox(height: 8),
          Text(
            _tr(
              '专用测试持续 20 秒，与真实任务独立。仅尝试流体云或标准 Live Update；不可用时会返回原因。系统接收不代表已展示。',
              'The dedicated 20-second test is independent of real tasks. It attempts Fluid Cloud or standard Live Update and reports unavailable routes. System acceptance does not confirm display.',
            ),
            style: body,
          ),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (context, constraints) {
              final actions = [
                _action(
                  key: const ValueKey('fluid-cloud-test'),
                  label: _busy && !_running
                      ? _tr('正在提交…', 'Submitting…')
                      : _tr('单独测试流体云（20 秒）', 'Test Fluid Cloud only (20 s)'),
                  onPressed:
                      available && !_busy && !_running && _stopError == null
                      ? _test
                      : null,
                ),
                if (resultAccepted && !_stopped)
                  _action(
                    key: const ValueKey('fluid-cloud-stop-test'),
                    label: _tr('停止测试', 'Stop test'),
                    onPressed: _busy ? null : _stop,
                  ),
                _action(
                  key: const ValueKey('fluid-cloud-refresh'),
                  label: _loading
                      ? _tr('检测中…', 'Checking…')
                      : _tr('重新检测', 'Recheck'),
                  onPressed: _loading ? null : _refresh,
                ),
                if (liveUpdates)
                  _action(
                    key: const ValueKey('fluid-cloud-live-update-settings'),
                    label: _tr('实时更新设置', 'Live Update settings'),
                    onPressed: AndroidPlatformBridge.openLiveUpdateSettings,
                  ),
                _action(
                  key: const ValueKey('fluid-cloud-notification-settings'),
                  label: _tr('系统通知设置', 'Notification settings'),
                  onPressed: AndroidPlatformBridge.openNotificationSettings,
                ),
              ];
              final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
              if (constraints.maxWidth / scale < 300) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: actions,
                );
              }
              return Wrap(spacing: 8, runSpacing: 8, children: actions);
            },
          ),
          if (_result != null) ...[
            const SizedBox(height: 8),
            Semantics(
              liveRegion: true,
              child: Text(
                resultAccepted
                    ? _tr(
                        '已提交系统（$route），不代表已展示。',
                        'Submitted to the system ($route); display is not confirmed.',
                      )
                    : _tr(
                        '测试未被系统接收，未发送普通通知。',
                        'The test was not accepted. No ordinary notification was sent.',
                      ),
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: resultAccepted ? scheme.onSurface : scheme.error,
                ),
              ),
            ),
            if (!resultAccepted || (resultCode.isNotEmpty && resultCode != '0'))
              _error(
                _tr('测试结果', 'Test result'),
                resultCode.isEmpty ? 'unavailable' : resultCode,
              ),
            if (_stopped || _ended)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _stopped
                      ? _tr('测试已停止', 'Test stopped')
                      : _tr(
                          '20 秒测试窗口已结束，显示状态以系统为准。',
                          'The 20-second test window has elapsed; the system controls final display.',
                        ),
                  style: body,
                ),
              ),
          ],
          if (_stopError != null)
            _error(
              _tr('停止测试失败', 'Could not stop the test'),
              _text(_stopError?['code']),
            ),
          ExpansionTile(
            key: const ValueKey('fluid-cloud-details'),
            tilePadding: EdgeInsets.zero,
            title: Text(
              _tr('诊断详情（可复制）', 'Diagnostic details (selectable)'),
              style: body,
            ),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: SelectableText(
                  const JsonEncoder.withIndent('  ').convert({
                    'status': status,
                    if (_result != null) 'lastTest': _result,
                    if (_stopError != null) 'stopError': _stopError,
                  }),
                  style: body,
                ),
              ),
            ],
          ),
          ExpansionTile(
            key: const ValueKey('fluid-cloud-preview'),
            tilePadding: EdgeInsets.zero,
            title: Text(
              _tr('进度卡样式示意', 'Progress card illustration'),
              style: body,
            ),
            children: [
              ProgressNotificationPreview(isZh: _isZh),
              const SizedBox(height: 8),
            ],
          ),
        ],
      ),
    );
  }
}
