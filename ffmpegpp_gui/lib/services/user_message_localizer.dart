import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' show ClientException;

import '../plugins/plugin_marketplace.dart';
import '../plugins/plugin_runtime.dart';

/// Localizes host diagnostics, never words inside arbitrary user content.
/// Callers should retain exception types/codes instead of calling toString().
abstract final class UserMessageLocalizer {
  static String localize(Object message, {required String language}) {
    final raw = message.toString();
    if (language.split(RegExp('[-_]')).first.toLowerCase() != 'zh') {
      return raw;
    }

    String? reason;
    String diagnostic = raw;
    if (message is PluginException) {
      reason = _pluginReasons[message.code] ?? _knownMessages[message.message];
      reason ??= '插件操作未完成。请保留诊断信息，检查插件设置或联系插件作者。';
      diagnostic = '[${message.code}] $raw';
    } else if (message is PluginMarketplaceException) {
      final status = message.code.startsWith('http_')
          ? message.code.substring('http_'.length)
          : null;
      reason = status != null
          ? '插件源返回 HTTP $status。请确认仓库地址可以访问；私有仓库需要使用具备 Contents: Read 权限的用户令牌。'
          : _marketplaceReasons[message.code];
      reason ??= '插件市场操作未完成。请检查网络、仓库地址和仓库凭据后重试。';
      diagnostic = '[${message.code}] $raw';
    } else if (message is FileSystemException) {
      // Numeric errno belongs to the platform; never infer it from path text.
      final code = message.osError?.errorCode;
      if (code == 2 || (Platform.isWindows && code == 3)) {
        reason = '找不到所需文件或目录。请确认路径仍然存在，或重新选择文件。';
      } else if (code == (Platform.isWindows ? 5 : 13) ||
          (!Platform.isWindows && code == 1)) {
        reason = '无法访问文件或目录。请检查访问权限，或选择可读写的位置。';
      } else if (code == (Platform.isWindows ? 112 : 28)) {
        reason = '存储空间不足。请清理空间或选择其他输出位置后重试。';
      } else {
        reason = _fileFailure;
      }
    } else if (message is SocketException || message is ClientException) {
      reason = _networkFailure;
    } else if (message is TimeoutException) {
      reason = _timeoutFailure;
    } else if (message is HandshakeException) {
      reason = '安全连接验证失败。请检查系统时间、证书和代理设置后重试。';
    } else if (message is DioException) {
      reason = switch (message.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.sendTimeout ||
        DioExceptionType.receiveTimeout => _timeoutFailure,
        DioExceptionType.transformTimeout =>
          '网络数据转换超时。请减少请求数据或稍后重试；如持续发生，请保留诊断信息反馈。',
        DioExceptionType.connectionError => _networkFailure,
        DioExceptionType.badCertificate => '安全连接验证失败。请检查系统时间、证书和代理设置后重试。',
        DioExceptionType.badResponse => '服务器拒绝了请求或返回异常状态。请检查服务地址、凭据和下方状态信息后重试。',
        DioExceptionType.cancel => '网络请求已取消。如仍需继续，请重新发起操作。',
        DioExceptionType.unknown => '网络请求未完成。请检查网络与服务设置，并保留下方诊断信息。',
      };
    } else if (message is MissingPluginException) {
      reason = _missingPlatformPlugin;
    } else if (message is PlatformException) {
      reason = switch (message.code) {
        'permission_denied' ||
        'PERMISSION_DENIED' ||
        'access_denied' => '系统未授予所需权限。请在系统设置中允许访问，或重新选择文件后重试。',
        'not_available' ||
        'unavailable' ||
        'UNAVAILABLE' => '所需系统功能暂不可用。请检查平台支持情况并重新启动应用后重试。',
        _ => '系统操作未完成。请检查权限和所选文件，并保留下方诊断信息。',
      };
    } else if (message is ProcessException) {
      reason = '无法启动所需程序。请检查程序路径、安装状态和执行权限后重试。';
    } else {
      // These exact host-owned templates also support older String callers.
      reason = _knownMessages[raw];
      reason ??= _serializedExceptionReason(raw);
      if (reason == null && (message is Exception || message is Error)) {
        reason = _unknownFailure;
      }
    }
    return reason == null ? raw : '$reason\n诊断：$diagnostic';
  }

  static const _unknownFailure = '操作未完成。请查看下方诊断信息，检查相关设置后重试；如仍失败，请附上诊断信息反馈。';
  static const _fileFailure = '文件操作失败。请检查文件是否存在、访问权限和可用空间后重试。';
  static const _networkFailure = '网络连接失败。请检查网络、服务地址和代理设置后重试。';
  static const _timeoutFailure = '操作等待超时。请检查服务是否正常、网络是否可用，稍后重试。';
  static const _missingPlatformPlugin = '所需系统插件未注册或当前平台不支持此功能。请重新启动或更新应用后重试。';

  static String? _serializedExceptionReason(String raw) {
    // Only anchored Dart/framework exception forms are recognized. No substring
    // replacements: paths, user notes, URLs and technical identifiers stay whole.
    if (RegExp(
      r'^(FileSystemException|PathNotFoundException|PathAccessException): ',
    ).hasMatch(raw)) {
      return _fileFailure;
    }
    if (RegExp(r'^(SocketException|ClientException): ').hasMatch(raw)) {
      return _networkFailure;
    }
    if (RegExp(r'^TimeoutException(?: after [^:]+)?: ').hasMatch(raw)) {
      return _timeoutFailure;
    }
    if (raw.startsWith('MissingPluginException(')) {
      return _missingPlatformPlugin;
    }
    if (raw.startsWith('ProcessException: ')) {
      return '无法启动所需程序。请检查程序路径、安装状态和执行权限后重试。';
    }
    if (RegExp(
      r'^(Exception: |FormatException(?:: | \(at )|Bad state: |PlatformException\(|DioException \[)',
    ).hasMatch(raw)) {
      return _unknownFailure;
    }
    return null;
  }

  static const _pluginReasons = <String, String>{
    'runtime_unavailable': '当前平台的插件运行环境不可用。请使用包含 WebAssembly 运行环境的应用版本。',
    'runtime_failure': '插件运行失败。请检查插件版本与输入文件，保留诊断信息并联系插件作者。',
    'invalid_response': '插件或后端返回的数据格式不正确。请更新兼容的应用和插件后重试。',
    'invalid_package': '插件安装包无效或已损坏。请重新下载完整的插件 ZIP 安装包。',
    'version_not_newer': '所选插件版本不比已安装版本新。请安装更新版本；如需恢复旧版，请使用回滚。',
    'plugin_disabled': '插件已停用或尚未通过校验。请在插件管理中检查并启用插件后重试。',
    'node_disabled': '所选插件节点已停用。请在插件管理中启用该节点后重试。',
    'feature_disabled': '实验性插件功能已关闭。请在插件设置中启用后重试。',
    'permission_denied': '插件缺少所需授权。请在插件管理中检查权限，并仅授予你信任的访问权限。',
    'redirect_denied': '插件网络请求的重定向被安全规则阻止。请核对授权域名或联系插件作者。',
    'timeout': '插件运行超时。请减少输入数据后重试；如持续发生，请联系插件作者。',
    'cancelled': '插件操作已取消。如仍需继续，请检查插件启用状态后重新操作。',
    'dependency_missing': '缺少所需依赖插件，或依赖未启用、未通过校验。请在插件管理中检查依赖后重试。',
    'dependency_version': '依赖插件的版本不符合要求。请按下方诊断安装匹配的版本。',
    'dependency_cycle': '插件依赖存在循环。请联系插件作者修复依赖关系。',
    'app_incompatible': '插件与当前应用版本不兼容。请更新应用或安装兼容的插件版本。',
    'capability_unavailable': '当前应用不支持插件要求的功能。请更新应用或选择兼容版本的插件。',
    'package_changed': '已安装插件的文件校验不一致。请从可信来源重新安装插件。',
    'unsafe_path': '插件路径未通过安全检查。请重新选择有效安装包，并联系插件作者检查路径。',
    'unsafe_storage': '插件存储位置未通过安全检查。请检查插件数据目录中的链接和访问权限。',
    'invalid_storage': '插件保存的数据无效。请备份诊断信息，并检查或重新安装相关插件。',
    'storage_quota': '插件存储空间已达到限制。请清理不再需要的插件数据后重试。',
    'package_size': '插件安装包超过大小限制。请使用符合限制的安装包。',
    'expanded_size': '插件解压后的大小超过限制。请联系插件作者缩减安装包。',
    'resource_size': '插件资源超过大小限制。请缩小资源或联系插件作者。',
    'settings_size': '插件设置超过大小限制。请减少设置内容后重试。',
    'json_size': '插件请求或响应的数据超过大小限制。请减少输入内容或联系插件作者。',
    'host_budget': '插件请求次数或数据量超过安全限制。请减少输入内容或联系插件作者。',
    'invalid_entry': '插件调用入口不受支持。请更新兼容的插件版本后重试。',
    'invalid_host_request': '插件发出的系统请求无效。请更新插件或联系插件作者。',
    'data_only': '此插件只包含配置数据，不能执行节点。请选择包含可执行节点的插件。',
    'not_installed': '所需插件尚未安装。请先安装对应插件后重试。',
    'preview_acknowledgement': '插件需要先确认预览内容。请检查预览并确认后再启用。',
    'undeclared_node': '插件使用了未声明的节点。请安装兼容版本或联系插件作者。',
    'invalid_wallpaper': '插件壁纸不符合图片要求。请联系插件作者检查图片格式和尺寸。',
    'invalid_module': '插件执行模块无效。请重新下载安装包或联系插件作者。',
    'invalid_icon': '插件图标无效或超过限制。请联系插件作者检查图标文件。',
    'metadata_mismatch': '插件返回的元数据与声明不一致。请重新安装兼容版本或联系插件作者。',
  };

  /// PluginMarketplaceException 的 code（含 `http_<status>` 前缀的单独处理）。
  static const _marketplaceReasons = <String, String>{
    'download_size': '下载的数据与服务器声明的长度不一致。请重试；如仍失败，请更换网络或代理后再试。',
    'timeout': '插件市场请求超时。请检查网络和代理设置，稍后重试。',
    'network': '无法连接插件源。请检查网络、仓库地址和代理设置后重试。',
    'size_limit': '插件源返回的数据超过允许的大小限制。请联系插件作者检查仓库内容。',
    'source_only': '该插件只提供源码。请作者发布 .fppplugin 安装包，或按锁定版本自行构建后导入。',
    'checksum': '插件安装包校验失败，文件可能已损坏或被篡改。请重新下载，或联系插件作者。',
    'credentials': '仓库凭据无效，或不能发送到该地址。请使用具备 Contents: Read 权限的用户令牌。',
    'redirect': '仓库请求被意外重定向。请确认仓库地址正确；私有仓库请先配置有效令牌。',
    'ambiguous_package': '该版本包含多个插件安装包。请联系作者按插件 ID 命名安装包。',
    'package_identity': '下载的安装包与市场条目不一致，可能不是同一版本。请重新下载或联系作者。',
    'invalid_package': '插件安装包无效或已损坏。请重新下载完整的安装包。',
    'schema': '插件源返回的数据格式不受支持。请确认仓库符合市场 v1 格式，或联系作者更新。',
  };

  static const _knownMessages = <String, String>{
    'Plugin manager is not initialized.': '插件管理器尚未就绪。请稍后重试；如持续发生，请重新启动应用。',
    'Plugin manager is disposed.': '插件管理器已关闭。请重新打开插件页面或重新启动应用。',
    'Plugin installation limit reached.': '已达到插件安装数量上限。请卸载不再需要的插件后重试。',
    'Plugin registry is full.': '插件注册表已满。请卸载不再需要的插件后重试。',
    'No previous plugin version is available.': '没有可回滚的插件版本。请重新安装所需版本。',
    'Plugin validation failed.': '插件校验失败。请检查安装包和插件版本，或联系插件作者。',
    'The WebAssembly runtime is unavailable on this platform.':
        '当前平台的插件运行环境不可用。请使用包含 WebAssembly 运行环境的应用版本。',
    'WAMR is unavailable in this backend build':
        '当前后端未包含 WAMR 插件运行环境。请安装支持插件的完整应用版本。',
    'Wallpaper exceeds 32 MiB.': '壁纸文件超过 32 MiB。请压缩图片或选择较小的文件。',
    'Wallpaper exceeds its byte budget.': '壁纸文件超过大小限制。请压缩图片或选择较小的文件。',
    'Wallpaper exceeds its byte or size budget.':
        '壁纸文件过大、为空或尺寸无效。请重新导出较小的有效图片后重试。',
    'Wallpaper extension and image format must agree.':
        '壁纸扩展名与实际图片格式不一致。请用图片工具重新导出后选择正确的文件。',
    'Wallpaper import is busy; try again.': '正在处理其他壁纸。请等待当前导入完成后重试。',
    'Wallpaper source exceeds 32 megapixels.': '壁纸像素总数超过 32 兆像素。请降低图片分辨率后重试。',
    'Animated wallpapers are not supported.': '暂不支持动态壁纸。请导出静态图片后重试。',
    'Invalid wallpaper byte budget.': '壁纸导入的大小限制无效。请重新启动应用后重试。',
    'Invalid wallpaper dimensions.': '壁纸尺寸无效。请重新导出有效图片后重试。',
    'Unsupported wallpaper image signature.': '无法识别壁纸图片格式。请重新导出为受支持的静态图片后重试。',
    'Wallpaper decoder exceeded its target budget.': '壁纸解码结果超过安全尺寸限制。请缩小图片后重试。',
    'Wallpaper optimization failed.': '壁纸优化失败。请缩小图片或重新导出后重试。',
    'Wallpaper could not be decoded or optimized.':
        '无法解码或优化壁纸。请确认图片完整，或重新导出后重试。',
    'Wallpaper destination must not be a symbolic link.':
        '壁纸保存位置不能是符号链接。请选择应用可直接写入的位置。',
    // Preserve useful localization for older callers that pass only message text.
    'The server response was incomplete.':
        '下载的数据与服务器声明的长度不一致。请重试；如仍失败，请更换网络或代理后再试。',
    'The package download is incomplete.': '下载的插件安装包不完整。请重试；如仍失败，请更换网络或代理后再试。',
  };
}
