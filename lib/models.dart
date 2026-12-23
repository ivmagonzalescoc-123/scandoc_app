enum PageSizeKey { auto, a4, letter, legal }

enum MarginKey { none, small, normal }

/// One page of a document, stored as an image file in app storage.
/// Scans are JPEGs; pages imported from a PDF are rendered to PNG.
class ScanPage {
  ScanPage({
    required this.id,
    required this.file,
    required this.width,
    required this.height,
    this.rotation = 0,
  });

  final String id;

  /// Path relative to the app documents folder, e.g. `pages/abc.jpg`.
  /// Relative because the absolute app folder changes between iOS updates.
  final String file;
  final int width;
  final int height;

  /// Clockwise rotation in degrees: 0, 90, 180 or 270.
  final int rotation;

  ScanPage copyWith({int? rotation}) =>
      ScanPage(id: id, file: file, width: width, height: height, rotation: rotation ?? this.rotation);

  Map<String, dynamic> toJson() => {
        'id': id,
        'file': file,
        'width': width,
        'height': height,
        'rotation': rotation,
      };

  factory ScanPage.fromJson(Map<String, dynamic> j) => ScanPage(
        id: j['id'] as String,
        file: j['file'] as String,
        width: j['width'] as int,
        height: j['height'] as int,
        rotation: j['rotation'] as int? ?? 0,
      );
}

class ScanDocument {
  ScanDocument({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.updatedAt,
    required this.pages,
    this.pageSize = PageSizeKey.auto,
    this.margin = MarginKey.none,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;
  final PageSizeKey pageSize;
  final MarginKey margin;

  ScanDocument copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    List<ScanPage>? pages,
    PageSizeKey? pageSize,
    MarginKey? margin,
  }) =>
      ScanDocument(
        id: id ?? this.id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: DateTime.now(),
        pages: pages ?? this.pages,
        pageSize: pageSize ?? this.pageSize,
        margin: margin ?? this.margin,
      );

  /// Same document with other pages, keeping its modified date.
  ScanDocument withPages(List<ScanPage> pages) => ScanDocument(
        id: id,
        name: name,
        createdAt: createdAt,
        updatedAt: updatedAt,
        pages: pages,
        pageSize: pageSize,
        margin: margin,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'pages': pages.map((p) => p.toJson()).toList(),
        'pageSize': pageSize.name,
        'margin': margin.name,
      };

  factory ScanDocument.fromJson(Map<String, dynamic> j) => ScanDocument(
        id: j['id'] as String,
        name: j['name'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        updatedAt: DateTime.parse(j['updatedAt'] as String),
        pages: (j['pages'] as List).map((p) => ScanPage.fromJson(p as Map<String, dynamic>)).toList(),
        pageSize: PageSizeKey.values.byName(j['pageSize'] as String? ?? 'auto'),
        margin: MarginKey.values.byName(j['margin'] as String? ?? 'none'),
      );
}

/// The signed-in user as returned by the API, cached on the device for offline use.
class ApiUser {
  ApiUser({
    required this.id,
    required this.name,
    required this.email,
    required this.plan,
    this.period,
    this.expiresAt,
  });

  final int id;
  final String name;
  final String email;

  /// 'free' or 'premium', as reported by the server at the last sync.
  final String plan;

  /// 'monthly' or 'yearly' while premium.
  final String? period;
  final DateTime? expiresAt;

  /// Premium only counts while the paid period has not ended, so an expired
  /// plan turns free even when the phone is offline.
  bool get isPremium => plan == 'premium' && expiresAt != null && expiresAt!.isAfter(DateTime.now());

  factory ApiUser.fromJson(Map<String, dynamic> j) {
    final m = j['membership'] as Map<String, dynamic>;
    final expires = m['expires_at'] as String?;
    return ApiUser(
      id: j['id'] as int,
      name: j['name'] as String,
      email: j['email'] as String,
      plan: m['plan'] as String,
      period: m['period'] as String?,
      expiresAt: expires == null ? null : DateTime.parse(expires),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'membership': {
          'plan': plan,
          'period': period,
          'expires_at': expiresAt?.toIso8601String(),
        },
      };
}
