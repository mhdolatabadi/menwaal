import 'package:flutter/services.dart';

const _channel = MethodChannel('ir.mhdolatabadi.menwaal/calendar');
Future<void> openAuthorization(Uri uri) async {
  await _channel.invokeMethod<void>('authorize', uri.toString());
}
