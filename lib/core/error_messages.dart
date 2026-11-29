/// 将底层网络/OpenList 异常转为面向用户的简明中文提示，并识别是否可能与 OpenP2P 隧道有关。
library;

import 'package:dio/dio.dart';

import 'models.dart';
import 'openlist_client.dart';
import 'openp2p_probe.dart';

/// 判断错误是否可能是 OpenP2P 未启动或隧道未连通引起（用于决定是否展示「启动 OpenP2P」恢复入口）。
bool isLikelyOpenP2pIssue(Object error, SiteConfig? site) {
  if (site == null) return false;
  if (error is DioException) {
    switch (error.type) {
      case DioExceptionType.connectionError:
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return true;
      case DioExceptionType.unknown:
        final uri = Uri.tryParse(site.baseUrl);
        return uri != null && isLoopbackHost(uri.host);
      default:
        return false;
    }
  }
  return false;
}

/// 将任意异常格式化为可读的中文错误提示（屏蔽 DioException 堆栈与英文技术词）。
String formatNetworkError(Object error, {SiteConfig? site}) {
  if (error is OpenListApiException) {
    return error.message;
  }
  if (error is DioException) {
    final uri = site == null ? null : Uri.tryParse(site.baseUrl);
    final isLocal = uri != null && isLoopbackHost(uri.host);
    switch (error.type) {
      case DioExceptionType.connectionError:
        return isLocal
            ? '无法连接本机映射端口，请确认 OpenP2P 已启动并在线'
            : '无法连接到服务器，请检查网络或 OpenList 地址';
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return isLocal
            ? '连接超时，OpenP2P 隧道可能正在建立或家中服务响应缓慢'
            : '连接服务器超时，请检查网络状态后重试';
      case DioExceptionType.badCertificate:
        return 'HTTPS 证书校验失败，请检查服务器地址';
      case DioExceptionType.cancel:
        return '请求已取消';
      case DioExceptionType.badResponse:
        final code = error.response?.statusCode;
        if (code == 401 || code == 403) return '无访问权限（HTTP $code），请检查 OpenList 访客权限';
        if (code == 404) return '请求的目录或接口不存在（HTTP 404）';
        if (code != null && code >= 500) return 'OpenList 服务异常（HTTP $code），请稍后重试';
        return code == null ? '服务器返回异常响应' : '服务器返回异常状态（HTTP $code）';
      case DioExceptionType.unknown:
      default:
        return isLocal
            ? '网络连接异常，请确认 OpenP2P 正常运行后再试'
            : '网络连接异常，请检查网络后重试';
    }
  }
  final text = error.toString();
  if (text.startsWith('Exception: ')) {
    return text.substring('Exception: '.length);
  }
  return text;
}
