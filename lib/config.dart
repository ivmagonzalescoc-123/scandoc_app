/// Address of the ScanDoc Laravel API (the `scandoc-api` project).
///
/// The default is this PC as seen through `adb reverse`, which `tool/run.ps1`
/// sets up, so it keeps working when the PC's Wi-Fi IP changes.
///
/// Override per build without editing code:
///   flutter run --dart-define=API_URL=http://192.168.1.10:8000/api
/// Release builds must be given an https:// address.
const apiUrl = String.fromEnvironment('API_URL', defaultValue: 'http://127.0.0.1:8000/api');

/// While true, every feature is unlocked for everyone, with or without an
/// account, and nothing about Premium is shown. Turn it off once payments work:
///   flutter run --dart-define=FREE_FOR_ALL=false
const freeForAll = bool.fromEnvironment('FREE_FOR_ALL', defaultValue: true);
