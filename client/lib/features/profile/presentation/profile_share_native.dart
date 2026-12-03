import 'package:flutter/services.dart';

Future<bool> shareProfileText(String text) async {
  try {
    return await const MethodChannel('com.shade.app/profile_share')
            .invokeMethod<bool>('share', text) ??
        false;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
