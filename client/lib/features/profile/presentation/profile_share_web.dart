import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

Future<bool> shareProfileText(String text) async {
  final navigator = web.window.navigator;
  if (!navigator.has('share')) return false;
  final data = web.ShareData(title: 'SHADE', text: text);
  if (navigator.has('canShare') && !navigator.canShare(data)) return false;
  try {
    await navigator.share(data).toDart;
    return true;
  } catch (error) {
    return error.toString().contains('AbortError');
  }
}
