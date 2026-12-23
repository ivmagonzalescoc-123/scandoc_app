/// Address of the ScanDoc Laravel API (the `scandoc-api` project).
///
/// Override per build without editing code:
///   flutter run --dart-define=API_URL=http://192.168.1.10:8000/api
/// Android emulator can also use http://10.0.2.2:8000/api.
/// Release builds must use an https:// address.
const apiUrl = String.fromEnvironment(
  'API_URL',
  defaultValue: 'http://10.84.1.132:8000/api',
);
