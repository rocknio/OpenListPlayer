/// 网络错误人话翻译与 OpenP2P 故障识别纯 Dart 单测。
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:openlistplayer/core/error_messages.dart';
import 'package:openlistplayer/core/models.dart';
import 'package:openlistplayer/core/openlist_client.dart';

void main() {
  const localSite = SiteConfig(baseUrl: 'http://127.0.0.1:5244');
  const lanSite = SiteConfig(baseUrl: 'http://192.168.2.29:5244');
  final req = RequestOptions(path: '/api/fs/list');

  group('formatNetworkError', () {
    test('OpenListApiException 直接返回其语义消息', () {
      const err = OpenListApiException('尚未配置有效的 OpenList 站点地址');
      expect(formatNetworkError(err, site: localSite), '尚未配置有效的 OpenList 站点地址');
    });

    test('本机端口映射连接失败提示检查 OpenP2P', () {
      final err = DioException(
        requestOptions: req,
        type: DioExceptionType.connectionError,
        error: const SocketException('Connection refused'),
      );
      final msg = formatNetworkError(err, site: localSite);
      expect(msg, contains('OpenP2P'));
      expect(isLikelyOpenP2pIssue(err, localSite), isTrue);
    });

    test('非本机地址连接失败提示检查网络或地址，不强制归因 OpenP2P', () {
      final err = DioException(
        requestOptions: req,
        type: DioExceptionType.connectionError,
      );
      final msg = formatNetworkError(err, site: lanSite);
      expect(msg, contains('无法连接到服务器'));
      expect(isLikelyOpenP2pIssue(err, lanSite), isTrue);
    });

    test('超时错误返回简洁中文提示', () {
      final err = DioException(
        requestOptions: req,
        type: DioExceptionType.connectionTimeout,
      );
      expect(formatNetworkError(err, site: localSite), contains('超时'));
    });

    test('HTTP 403/404/500 分别返回明确业务语义', () {
      final e403 = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: req, statusCode: 403),
      );
      final e404 = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: req, statusCode: 404),
      );
      final e502 = DioException(
        requestOptions: req,
        type: DioExceptionType.badResponse,
        response: Response(requestOptions: req, statusCode: 502),
      );
      expect(formatNetworkError(e403, site: localSite), contains('无访问权限'));
      expect(formatNetworkError(e404, site: localSite), contains('不存在'));
      expect(formatNetworkError(e502, site: localSite), contains('服务异常'));
      expect(isLikelyOpenP2pIssue(e404, localSite), isFalse);
    });
  });
}
