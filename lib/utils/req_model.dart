import 'dart:convert';
import 'dart:io';

import 'package:ot_app/utils/res_model.dart';
import 'package:http/http.dart' as http;

typedef FromMap<T> = T Function(Map<String, dynamic> map);

class RequestModel {
  http.Client? client;
  final String url;
  final Map<String, dynamic> body;
  Map<String, String>? headers = {"Content-Type": "Application/json"};
  final String method;
  RequestModel({
    required this.method,
    required this.url,
    required this.body,
    this.headers,
  });

  Future<(Exception?, ResponseModel?)> _sendRefreshRequest() async {
    return (null, null);
  }

  Future<(Exception?, ResponseModel<T>?)> sendRequest<T>({
    required String url,
    required String method,
    required FromMap<T> fromMap,
    Map<String, String>? headers,
    dynamic body,
    required http.Client client,
  }) async {
    try {
      final uri = Uri.parse(url);

      final requestHeaders = <String, String>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        ...?headers,
      };

      late http.Response response;

      switch (method.toUpperCase()) {
        case 'GET':
          response = await client.get(uri, headers: requestHeaders);
          break;

        case 'POST':
          response = await client.post(
            uri,
            headers: requestHeaders,
            body: jsonEncode(body),
          );
          break;

        case 'PUT':
          response = await client.put(
            uri,
            headers: requestHeaders,
            body: jsonEncode(body),
          );
          break;

        case 'DELETE':
          response = await client.delete(uri, headers: requestHeaders);
          break;

        default:
          return (Exception('No Such Method Exception: $method'), null);
      }

      final statusCode = response.statusCode;

      if (response.body.isEmpty) {
        if (statusCode >= 200 && statusCode < 300) {
          return (null, ResponseModel<T>(StatusCode: statusCode, body: null));
        }

        return (
          HttpException(
            'Request failed with status code $statusCode',
            uri: uri,
          ),
          null,
        );
      }

      final decoded = jsonDecode(response.body);

      if (statusCode < 200 || statusCode >= 300) {
        return (
          HttpException(
            'Request failed with status code $statusCode: $decoded',
            uri: uri,
          ),
          null,
        );
      }

      if (decoded is! Map<String, dynamic>) {
        return (
          FormatException('Expected a JSON object in the response'),
          null,
        );
      }

      final parsedBody = fromMap(decoded);

      return (null, ResponseModel<T>(StatusCode: statusCode, body: parsedBody));
    } on Exception catch (e) {
      return (e, null);
    } catch (e) {
      return (Exception(e.toString()), null);
    }
  }
}
