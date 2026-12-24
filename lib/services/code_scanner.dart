import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const _channel = MethodChannel('scandoc/codes');

/// Google's code scanner is part of Google Play services, so only Android has it.
bool get canScanCodes => defaultTargetPlatform == TargetPlatform.android;

/// Opens the scanner for QR codes and barcodes. It needs no camera permission.
/// Returns what the code says, or null if the user cancelled.
Future<String?> scanCode() => _channel.invokeMethod<String>('scan');

/// The web address in a code, or null if it holds something else.
Uri? webLink(String code) {
  final uri = Uri.tryParse(code.trim());
  return uri != null && (uri.isScheme('https') || uri.isScheme('http')) && uri.host.isNotEmpty ? uri : null;
}
