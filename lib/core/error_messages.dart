/// 将底层网络/OpenList 异常转为面向用户的简明中文提示，按直连/内网穿透两种场景措辞。
library;

import 'package:dio/dio.dart';

import 'models.dart';
import 'openlist_client.dart';

/// 判断主机名是否本机回环地址（内网穿透启用时 API 走 127.0.0.1 本地端口）。
bool isLoopbackHost(String host) {
  final h = host.toLowerCase();
  return h == '127.0.0.1' || h == 'localhost' || h == '::1' || h == '[::1]';
}

/// 将任意异常格式化为可读的中文错误提示（屏蔽 DioException 堆栈与英文技术词）。
/// [site] 为当前请求所用地址：内网穿透激活时是本机隧道端口，措辞归因到穿透链路。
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
            ? '内网穿透未连通，隧道可能仍在建立（约 10~25 秒）或已断开，稍后会自动重连'
            : '无法连接到服务器，请检查网络或 OpenList 地址';
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
        return isLocal
            ? '连接超时，内网穿透隧道可能正在建立或家中服务响应缓慢'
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
            ? '网络连接异常，可稍后重试或在设置中重连内网穿透'
            : '网络连接异常，请检查网络后重试';
    }
  }
  final text = error.toString();
  if (text.startsWith('Exception: ')) {
    return text.substring('Exception: '.length);
  }
  return text;
}
