enum PageSizeKey { auto, a3, a4, a5, a6, b4, b5, letter, legal, tabloid, executive, idCard, photo4x6 }

enum PaperOrientation { auto, portrait, landscape }

enum PageFilter {
  original,
  blackWhite,
  enhance,
  vivid,
  lighten,
  grayscale;

  /// The other filters need Premium.
  bool get isFree => this == original || this == blackWhite;
}

/// Changes made to a page. They are always applied to the original image, so
/// they can be changed or undone at any time without losing quality.
class PageEdits {
  const PageEdits({this.filter = PageFilter.original, this.corners, this.brightness = 0, this.contrast = 0});

  final PageFilter filter;

  /// Area to keep, as x, y pairs from 0 to 1 on the original image: top left,
  /// top right, bottom right, bottom left. Null keeps the whole image.
  final List<double>? corners;

  /// -100 to 100.
  final int brightness, contrast;

  bool get isNone => filter == PageFilter.original && corners == null && brightness == 0 && contrast == 0;

  PageEdits withFilter(PageFilter filter) =>
      PageEdits(filter: filter, corners: corners, brightness: brightness, contrast: contrast);
  PageEdits withCorners(List<double>? corners) =>
      PageEdits(filter: filter, corners: corners, brightness: brightness, contrast: contrast);
  PageEdits withLight(int brightness, int contrast) =>
      PageEdits(filter: filter, corners: corners, brightness: brightness, contrast: contrast);

  Map<String, dynamic> toJson() =>
      {'filter': filter.name, 'corners': corners, 'brightness': brightness, 'contrast': contrast};

  factory PageEdits.fromJson(Map<String, dynamic> j) => PageEdits(
        filter: PageFilter.values.asNameMap()[j['filter']] ?? PageFilter.original,
        corners: (j['corners'] as List?)?.map((v) => (v as num).toDouble()).toList(),
        brightness: j['brightness'] as int? ?? 0,
        contrast: j['contrast'] as int? ?? 0,
      );
}

/// One page of a document, stored as an image file in app storage.
/// Scans are JPEGs; pages imported from a PDF are rendered to PNG.
class ScanPage {
  ScanPage({
    required this.id,
    required this.file,
    required this.width,
    required this.height,
    this.rotation = 0,
    String? original,
    this.edits = const PageEdits(),
  }) : original = original ?? file;

  final String id;

  /// The image to show and export, with [edits] applied. Path relative to the
  /// app documents folder, e.g. `pages/abc.jpg`, because the absolute app
  /// folder changes between iOS updates. [width] and [height] are its size.
  final String file;
  final int width;
  final int height;

  /// The untouched scan. Same as [file] while there are no edits.
  final String original;
  final PageEdits edits;

  /// Clockwise rotation in degrees: 0, 90, 180 or 270.
  final int rotation;

  ScanPage copyWith({int? rotation}) => ScanPage(
        id: id,
        file: file,
        width: width,
        height: height,
        rotation: rotation ?? this.rotation,
        original: original,
        edits: edits,
      );

  ScanPage withImage(String file, int width, int height, PageEdits edits) => ScanPage(
        id: id,
        file: file,
        width: width,
        height: height,
        rotation: rotation,
        original: original,
        edits: edits,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'file': file,
        'width': width,
        'height': height,
        'rotation': rotation,
        if (original != file) 'original': original,
        if (!edits.isNone) 'edits': edits.toJson(),
      };

  factory ScanPage.fromJson(Map<String, dynamic> j) => ScanPage(
        id: j['id'] as String,
        file: j['file'] as String,
        width: j['width'] as int,
        height: j['height'] as int,
        rotation: j['rotation'] as int? ?? 0,
        original: j['original'] as String?,
        edits: j['edits'] == null ? const PageEdits() : PageEdits.fromJson(j['edits'] as Map<String, dynamic>),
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
    this.orientation = PaperOrientation.auto,
    this.watermarkRemoved = false,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;
  final PageSizeKey pageSize;
  final PaperOrientation orientation;

  /// Someone on the Free plan watched an ad for this document.
  final bool watermarkRemoved;

  ScanDocument copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    List<ScanPage>? pages,
    PageSizeKey? pageSize,
    PaperOrientation? orientation,
    bool? watermarkRemoved,
  }) =>
      ScanDocument(
        id: id ?? this.id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: DateTime.now(),
        pages: pages ?? this.pages,
        pageSize: pageSize ?? this.pageSize,
        orientation: orientation ?? this.orientation,
        watermarkRemoved: watermarkRemoved ?? this.watermarkRemoved,
      );

  /// Same document with other pages, keeping its modified date.
  ScanDocument withPages(List<ScanPage> pages) => ScanDocument(
        id: id,
        name: name,
        createdAt: createdAt,
        updatedAt: updatedAt,
        pages: pages,
        pageSize: pageSize,
        orientation: orientation,
        watermarkRemoved: watermarkRemoved,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'pages': pages.map((p) => p.toJson()).toList(),
        'pageSize': pageSize.name,
        'orientation': orientation.name,
        if (watermarkRemoved) 'watermarkRemoved': true,
      };

  factory ScanDocument.fromJson(Map<String, dynamic> j) => ScanDocument(
        id: j['id'] as String,
        name: j['name'] as String,
        createdAt: DateTime.parse(j['createdAt'] as String),
        updatedAt: DateTime.parse(j['updatedAt'] as String),
        pages: (j['pages'] as List).map((p) => ScanPage.fromJson(p as Map<String, dynamic>)).toList(),
        pageSize: PageSizeKey.values.asNameMap()[j['pageSize']] ?? PageSizeKey.auto,
        orientation: PaperOrientation.values.asNameMap()[j['orientation']] ?? PaperOrientation.auto,
        watermarkRemoved: j['watermarkRemoved'] as bool? ?? false,
      );
}

/// The signed-in user as returned by the API, cached on the device for offline use.
class ApiUser {
  ApiUser({
    required this.id,
    required this.name,
    required this.email,
    required this.plan,
    this.role = 'user',
    this.avatarVersion,
    this.period,
    this.expiresAt,
  });

  final int id;
  final String name;
  final String email;

  /// 'user', 'moderator' or 'admin'.
  final String role;

  /// Changes with every new profile photo; null without one.
  final String? avatarVersion;

  bool get isAdmin => role == 'admin';

  /// Admins and moderators can use the whole app and manage accounts.
  bool get isStaff => isAdmin || role == 'moderator';

  /// 'free' or 'premium', as reported by the server at the last sync.
  final String plan;

  /// 'weekly', 'monthly', 'yearly' or 'permanent' while premium.
  final String? period;
  final DateTime? expiresAt;

  /// Premium only counts while the paid period has not ended, so an expired
  /// plan turns free even when the phone is offline.
  bool get isPremium =>
      plan == 'premium' && (isPermanent || (expiresAt != null && expiresAt!.isAfter(DateTime.now())));

  /// Permanent Premium has no end date.
  bool get isPermanent => plan == 'premium' && period == 'permanent';

  factory ApiUser.fromJson(Map<String, dynamic> j) {
    final m = j['membership'] as Map<String, dynamic>;
    final expires = m['expires_at'] as String?;
    return ApiUser(
      id: j['id'] as int,
      name: j['name'] as String,
      email: j['email'] as String,
      role: j['role'] as String? ?? 'user',
      avatarVersion: j['avatar_version'] as String?,
      plan: m['plan'] as String,
      period: m['period'] as String?,
      expiresAt: expires == null ? null : DateTime.parse(expires),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role,
        'avatar_version': avatarVersion,
        'membership': {
          'plan': plan,
          'period': period,
          'expires_at': expiresAt?.toIso8601String(),
        },
      };
}

/// 'monthly' -> 'Monthly'.
String periodLabel(String? period) =>
    period == null || period.isEmpty ? '' : period[0].toUpperCase() + period.substring(1);

DateTime? _date(dynamic value) => value == null ? null : DateTime.parse(value as String).toLocal();

/// One page of a list from the API.
class PagedList<T> {
  PagedList(this.items, {required this.hasMore, required this.total});

  factory PagedList.fromJson(Map<String, dynamic> j, T Function(Map<String, dynamic>) item) {
    final meta = j['meta'] as Map<String, dynamic>;
    return PagedList(
      [for (final e in j['data'] as List) item(e as Map<String, dynamic>)],
      hasMore: (meta['current_page'] as int) < (meta['last_page'] as int),
      total: meta['total'] as int,
    );
  }

  final List<T> items;
  final bool hasMore;
  final int total;
}

/// An account as admins and moderators see it.
class ManagedUser {
  ManagedUser(this.account, {required this.disabled, required this.canManage, this.createdAt});

  factory ManagedUser.fromJson(Map<String, dynamic> j) => ManagedUser(
        ApiUser.fromJson(j),
        disabled: j['disabled'] as bool,
        canManage: j['can_manage'] as bool,
        createdAt: _date(j['created_at']),
      );

  final ApiUser account;
  final bool disabled;

  /// Whether the signed-in admin or moderator may change this account.
  final bool canManage;
  final DateTime? createdAt;
}

/// One change to someone's Premium.
class SubscriptionEvent {
  SubscriptionEvent.fromJson(Map<String, dynamic> j)
      : userId = (j['user'] as Map)['id'] as int,
        userName = (j['user'] as Map)['name'] as String? ?? 'Deleted account',
        actor = j['actor'] as String?,
        voucher = j['voucher'] as String?,
        action = j['action'] as String,
        source = j['source'] as String,
        period = j['period'] as String?,
        expiresAt = _date(j['expires_at']),
        createdAt = _date(j['created_at'])!,
        amountCents = j['amount_cents'] as int?;

  final int userId;
  final String userName;
  final String? actor;
  final String? voucher;
  final String action;
  final String source;
  final String? period;
  final DateTime? expiresAt;
  final DateTime createdAt;

  /// Only sent to admins.
  final int? amountCents;

  String get title => action == 'ended' ? 'Premium ended' : '${periodLabel(period)} Premium';

  String get how => switch (source) {
        'purchase' => 'Purchased',
        'voucher' => 'Voucher ${voucher ?? ''}'.trim(),
        'staff' => 'By ${actor ?? 'staff'}',
        _ => 'By the user',
      };
}

class Voucher {
  Voucher.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        code = j['code'] as String,
        period = j['period'] as String,
        maxUses = j['max_uses'] as int,
        usedCount = j['used_count'] as int,
        expiresAt = _date(j['expires_at']),
        disabled = j['disabled'] as bool,
        redeemable = j['redeemable'] as bool;

  final int id;
  final String code;
  final String period;
  final int maxUses;
  final int usedCount;
  final DateTime? expiresAt;
  final bool disabled;
  final bool redeemable;
}

class Overview {
  Overview.fromJson(Map<String, dynamic> j)
      : users = j['users'] as int,
        newThisWeek = j['new_this_week'] as int,
        premium = j['premium'] as int,
        disabled = j['disabled'] as int;

  final int users;
  final int newThisWeek;
  final int premium;
  final int disabled;
}

class Revenue {
  Revenue.fromJson(Map<String, dynamic> j)
      : currency = j['currency'] as String,
        totalCents = j['total_cents'] as int,
        purchases = j['purchases'] as int,
        months = [
          for (final m in j['months'] as List) (month: m['month'] as String, cents: m['amount_cents'] as int),
        ];

  final String currency;
  final int totalCents;
  final int purchases;

  /// Newest first, as 'YYYY-MM'.
  final List<({String month, int cents})> months;

  String format(int cents) => '$currency ${(cents / 100).toStringAsFixed(2)}';
}
