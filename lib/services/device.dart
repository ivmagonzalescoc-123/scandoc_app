import 'package:flutter/services.dart';

/// What the server is told about this phone, as request headers, once the user
/// has agreed to the Terms and Privacy Policy. Android hides the MAC address
/// from apps, so a phone is recognised by an ID that stays the same when the app
/// is installed again. Only a hash of it leaves the phone.
Future<Map<String, String>> deviceHeaders() async {
  try {
    final info = await const MethodChannel('scandoc/device').invokeMapMethod<String, String>('info');
    if (info == null) return const {};
    return {
      for (final (header, key) in const [
        ('X-Device-Id', 'id'),
        ('X-Device-Name', 'name'),
        ('X-App-Version', 'version'),
        ('X-App-Signature', 'signature'),
      ])
        // Headers can't hold other characters.
        header: (info[key] ?? '').replaceAll(RegExp(r'[^\x20-\x7E]'), ''),
    };
  } on PlatformException {
    return const {};
  } on MissingPluginException {
    return const {};
  }
}
