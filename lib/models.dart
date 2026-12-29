import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'services/document_lock.dart';

enum PageSizeKey { auto, a3, a4, a5, a6, b4, b5, letter, legal, tabloid, executive, idCard, photo4x6 }

enum PaperOrientation { auto, portrait, landscape }

enum PageFilter {
  original,
  blackWhite,
  enhance,
  vivid,
  lighten,
  grayscale,
}

enum MarkType { pen, highlight, text, signature, picture }

/// The kinds of pen to sign with.
enum InkLine {
  fountain('Ink pen'),
  ballpoint('Ballpoint'),
  brush('Brush'),
  calligraphy('Calligraphy');

  const InkLine(this.label);

  final String label;
}

/// How the lines of a signature look. They are given their shape when they are
/// drawn, so all of this can still be changed after signing.
class SignatureInk {
  const SignatureInk({this.line = InkLine.fountain, this.thickness = 0.016, this.forces = const []});

  final InkLine line;

  /// Usual width of the lines, as a part of the width of the signature.
  final double thickness;

  /// How heavy the pen was at each point of each line, from 0 to 1. Empty for
  /// signatures from before version 0.5.
  final List<List<double>> forces;

  Map<String, dynamic> toJson() => {
        'line': line.name,
        'thickness': (thickness * 100000).round() / 100000,
        if (forces.isNotEmpty) 'forces': [for (final f in forces) [for (final v in f) (v * 100).round() / 100]],
      };

  factory SignatureInk.fromJson(dynamic json) => json is! Map
      ? const SignatureInk()
      : SignatureInk(
          line: InkLine.values.asNameMap()[json['line']] ?? InkLine.fountain,
          thickness: (json['thickness'] as num?)?.toDouble() ?? 0.016,
          forces: strokesFromJson(json['forces']),
        );
}

/// A signature to use again.
class Signature {
  const Signature({required this.strokes, this.color = black, this.ink = const SignatureInk()});

  static const black = 0xFF111827;

  /// Lines as x, y pairs from the top left corner, where 1 is the width.
  final List<List<double>> strokes;

  /// Less than fully opaque for see-through ink.
  final int color;
  final SignatureInk ink;

  Map<String, dynamic> toJson() => {'strokes': strokesToJson(strokes), 'color': color, 'ink': ink.toJson()};

  /// Before version 0.5 only the lines were kept.
  factory Signature.fromJson(dynamic json) => json is List
      ? Signature(strokes: strokesFromJson(json))
      : Signature(
          strokes: strokesFromJson((json as Map)['strokes']),
          color: json['color'] as int? ?? black,
          ink: SignatureInk.fromJson(json['ink']),
        );
}

/// Something drawn or written on a page. Positions go from 0 to 1 across the
/// page image as it looks after cropping, before rotation; sizes are parts of
/// its longest side.
class Mark {
  const Mark({
    required this.type,
    required this.color,
    required this.size,
    this.strokes = const [],
    this.ink = const SignatureInk(),
    this.text = '',
    this.picture,
    this.x = 0.5,
    this.y = 0.5,
    this.turns = 0,
    this.tilt = 0,
  });

  final MarkType type;
  final int color;

  /// Line width, height of the letters, or width of the signature or picture.
  final double size;

  /// Lines as x, y pairs. On the page for a pen or highlighter; for a signature
  /// from its own top left corner, where 1 is its width.
  final List<List<double>> strokes;

  /// Only for a signature.
  final SignatureInk ink;
  final String text;

  /// A small JPEG or PNG, for example an ID photo. It is opened by `openPictures`.
  final Uint8List? picture;

  /// Middle of a text, signature or picture.
  final double x, y;

  /// Quarter turns clockwise, so it reads upright on a page that was rotated.
  final int turns;

  /// How much further it was turned with two fingers: clockwise, in radians.
  final double tilt;

  /// The whole way it is turned.
  double get angle => turns * math.pi / 2 + tilt;

  /// Text, signatures and pictures can be moved, resized and turned.
  bool get isPlaced => type == MarkType.text || type == MarkType.signature || type == MarkType.picture;

  Mark copyWith({
    int? color,
    double? size,
    List<List<double>>? strokes,
    String? text,
    double? x,
    double? y,
    double? tilt,
  }) =>
      Mark(
        type: type,
        color: color ?? this.color,
        size: size ?? this.size,
        strokes: strokes ?? this.strokes,
        ink: ink,
        text: text ?? this.text,
        picture: picture,
        x: x ?? this.x,
        y: y ?? this.y,
        turns: turns,
        tilt: tilt ?? this.tilt,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'color': color,
        'size': size,
        if (strokes.isNotEmpty) 'strokes': strokesToJson(strokes),
        if (type == MarkType.signature) 'ink': ink.toJson(),
        if (text.isNotEmpty) 'text': text,
        if (picture != null) 'picture': base64Encode(picture!),
        'x': x,
        'y': y,
        'turns': turns,
        if (tilt != 0) 'tilt': (tilt * 10000).round() / 10000,
      };

  factory Mark.fromJson(Map<String, dynamic> j) => Mark(
        type: MarkType.values.byName(j['type'] as String),
        color: j['color'] as int,
        size: (j['size'] as num).toDouble(),
        strokes: strokesFromJson(j['strokes']),
        ink: SignatureInk.fromJson(j['ink']),
        text: j['text'] as String? ?? '',
        picture: switch (j['picture']) { final String data => base64Decode(data), _ => null },
        x: (j['x'] as num).toDouble(),
        y: (j['y'] as num).toDouble(),
        turns: j['turns'] as int? ?? 0,
        tilt: (j['tilt'] as num?)?.toDouble() ?? 0,
      );
}

/// Rounded, because long drawings would make the document list large.
List<List<double>> strokesToJson(List<List<double>> strokes) => [
      for (final s in strokes) [for (final v in s) (v * 10000).round() / 10000],
    ];

List<List<double>> strokesFromJson(dynamic json) => [
      for (final s in json as List? ?? const []) [for (final v in s as List) (v as num).toDouble()],
    ];

/// Changes made to a page. They are always applied to the original image, so
/// they can be changed or undone at any time without losing quality.
class PageEdits {
  const PageEdits({
    this.filter = PageFilter.original,
    this.corners,
    this.brightness = 0,
    this.contrast = 0,
    this.sharpness = 0,
    this.marks = const [],
  });

  final PageFilter filter;

  /// Area to keep, as x, y pairs from 0 to 1 on the original image: top left,
  /// top right, bottom right, bottom left. Null keeps the whole image.
  final List<double>? corners;

  /// -100 to 100.
  final int brightness, contrast;

  /// 0 to 100.
  final int sharpness;

  /// Drawn over the finished page, in this order.
  final List<Mark> marks;

  bool get isNone =>
      filter == PageFilter.original &&
      corners == null &&
      brightness == 0 &&
      contrast == 0 &&
      sharpness == 0 &&
      marks.isEmpty;

  PageEdits withFilter(PageFilter filter) => PageEdits(
      filter: filter,
      corners: corners,
      brightness: brightness,
      contrast: contrast,
      sharpness: sharpness,
      marks: marks);

  /// Marks belong to a place on the cropped page, so another crop removes them.
  PageEdits withCorners(List<double>? corners) => PageEdits(
      filter: filter, corners: corners, brightness: brightness, contrast: contrast, sharpness: sharpness);
  PageEdits withLight(int brightness, int contrast, int sharpness) => PageEdits(
      filter: filter,
      corners: corners,
      brightness: brightness,
      contrast: contrast,
      sharpness: sharpness,
      marks: marks);
  PageEdits withMarks(List<Mark> marks) => PageEdits(
      filter: filter,
      corners: corners,
      brightness: brightness,
      contrast: contrast,
      sharpness: sharpness,
      marks: marks);

  Map<String, dynamic> toJson() => {
        'filter': filter.name,
        'corners': corners,
        'brightness': brightness,
        'contrast': contrast,
        if (sharpness != 0) 'sharpness': sharpness,
        if (marks.isNotEmpty) 'marks': [for (final m in marks) m.toJson()],
      };

  factory PageEdits.fromJson(Map<String, dynamic> j) => PageEdits(
        filter: PageFilter.values.asNameMap()[j['filter']] ?? PageFilter.original,
        corners: (j['corners'] as List?)?.map((v) => (v as num).toDouble()).toList(),
        brightness: j['brightness'] as int? ?? 0,
        contrast: j['contrast'] as int? ?? 0,
        sharpness: j['sharpness'] as int? ?? 0,
        marks: [for (final m in j['marks'] as List? ?? const []) Mark.fromJson(m as Map<String, dynamic>)],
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

  ScanPage copyWith({String? id, int? rotation}) => ScanPage(
        id: id ?? this.id,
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

/// Letters for a watermark and page numbers. The app and the PDF use the same
/// files, so both look the same.
enum StampFont {
  plain('Plain', 'StampPlain', 'Roboto-Regular'),
  serif('Book', 'StampSerif', 'PTSerif-Regular'),
  typewriter('Typewriter', 'StampTypewriter', 'CourierPrime-Regular'),
  poster('Poster', 'StampPoster', 'Anton-Regular'),
  handwritten('Handwritten', 'StampHandwritten', 'PatrickHand-Regular');

  const StampFont(this.label, this.family, this._file);

  final String label, family, _file;

  String get asset => 'assets/fonts/$_file.ttf';
}

/// How the letters of a watermark or page number look.
class StampLook {
  const StampLook({this.font = StampFont.plain, required this.size, required this.opacity, this.color = 0xFF000000});

  final StampFont font;

  /// Height of the letters in points, like in Word.
  final double size;

  /// 5 to 100 percent.
  final int opacity;
  final int color;

  StampLook copyWith({StampFont? font, double? size, int? opacity, int? color}) => StampLook(
        font: font ?? this.font,
        size: size ?? this.size,
        opacity: opacity ?? this.opacity,
        color: color ?? this.color,
      );

  Map<String, dynamic> toJson() => {'font': font.name, 'size': size, 'opacity': opacity, 'color': color};

  factory StampLook.fromJson(Map<String, dynamic> j) => StampLook(
        font: StampFont.values.asNameMap()[j['font']] ?? StampFont.plain,
        size: (j['size'] as num).toDouble(),
        opacity: j['opacity'] as int,
        color: j['color'] as int,
      );
}

enum WatermarkDirection {
  diagonal('Diagonal'),
  horizontal('Horizontal'),
  vertical('Vertical'),
  diagonalDown('Diagonal down');

  const WatermarkDirection(this.label);

  final String label;
}

enum WatermarkAmount {
  once('Once'),
  three('3 times'),
  everywhere('Fill the page');

  const WatermarkAmount(this.label);

  final String label;
}

/// Someone's own words over every page. Not the mark of the Free plan.
class OwnWatermark {
  const OwnWatermark({
    required this.text,
    this.direction = WatermarkDirection.diagonal,
    this.amount = WatermarkAmount.once,
    this.look = const StampLook(size: 110, opacity: 35, color: 0xFF6B7280),
  });

  static const maxLength = 60;

  final String text;
  final WatermarkDirection direction;
  final WatermarkAmount amount;
  final StampLook look;

  OwnWatermark copyWith({String? text, WatermarkDirection? direction, WatermarkAmount? amount, StampLook? look}) =>
      OwnWatermark(
        text: text ?? this.text,
        direction: direction ?? this.direction,
        amount: amount ?? this.amount,
        look: look ?? this.look,
      );

  Map<String, dynamic> toJson() =>
      {'text': text, 'direction': direction.name, 'amount': amount.name, 'look': look.toJson()};

  factory OwnWatermark.fromJson(Map<String, dynamic> j) => OwnWatermark(
        text: j['text'] as String,
        direction: WatermarkDirection.values.asNameMap()[j['direction']] ?? WatermarkDirection.diagonal,
        amount: WatermarkAmount.values.asNameMap()[j['amount']] ?? WatermarkAmount.once,
        look: StampLook.fromJson(j['look'] as Map<String, dynamic>),
      );
}

enum NumberStyle {
  number,
  page,
  numberOf,
  pageOf;

  String write(int number, int last) => switch (this) {
        NumberStyle.number => '$number',
        NumberStyle.page => 'Page $number',
        NumberStyle.numberOf => '$number of $last',
        NumberStyle.pageOf => 'Page $number of $last',
      };
}

enum NumberPlace {
  topLeft('Top left'),
  topCenter('Top middle'),
  topRight('Top right'),
  bottomLeft('Bottom left'),
  bottomCenter('Bottom middle'),
  bottomRight('Bottom right');

  const NumberPlace(this.label);

  final String label;

  bool get isTop => index < 3;

  /// -1 for left, 0 for the middle, 1 for right.
  int get side => index % 3 - 1;
}

class PageNumbers {
  const PageNumbers({
    this.style = NumberStyle.number,
    this.place = NumberPlace.bottomCenter,
    this.first = 1,
    this.likeWatermark = false,
    this.look = const StampLook(size: 11, opacity: 100),
  });

  final NumberStyle style;
  final NumberPlace place;

  /// The number of the first page.
  final int first;

  /// Takes the font, color and opacity of the watermark, but not its size.
  final bool likeWatermark;
  final StampLook look;

  PageNumbers copyWith({NumberStyle? style, NumberPlace? place, int? first, bool? likeWatermark, StampLook? look}) =>
      PageNumbers(
        style: style ?? this.style,
        place: place ?? this.place,
        first: first ?? this.first,
        likeWatermark: likeWatermark ?? this.likeWatermark,
        look: look ?? this.look,
      );

  Map<String, dynamic> toJson() => {
        'style': style.name,
        'place': place.name,
        'first': first,
        if (likeWatermark) 'likeWatermark': true,
        'look': look.toJson(),
      };

  factory PageNumbers.fromJson(Map<String, dynamic> j) => PageNumbers(
        style: NumberStyle.values.asNameMap()[j['style']] ?? NumberStyle.number,
        place: NumberPlace.values.asNameMap()[j['place']] ?? NumberPlace.bottomCenter,
        first: j['first'] as int? ?? 1,
        likeWatermark: j['likeWatermark'] as bool? ?? false,
        look: StampLook.fromJson(j['look'] as Map<String, dynamic>),
      );
}

/// What is written over every page when a document is saved or shared. The page
/// images themselves don't change.
class Stamps {
  const Stamps({this.watermark, this.numbers});

  final OwnWatermark? watermark;
  final PageNumbers? numbers;

  bool get isNone => watermark == null && numbers == null;

  Map<String, dynamic> toJson() =>
      {if (watermark != null) 'watermark': watermark!.toJson(), if (numbers != null) 'numbers': numbers!.toJson()};

  factory Stamps.fromJson(Map<String, dynamic> j) => Stamps(
        watermark: j['watermark'] == null ? null : OwnWatermark.fromJson(j['watermark'] as Map<String, dynamic>),
        numbers: j['numbers'] == null ? null : PageNumbers.fromJson(j['numbers'] as Map<String, dynamic>),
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
    this.markupUnlocked = false,
    this.translateUnlocked = false,
    this.stamps = const Stamps(),
    this.isCard = false,
    this.lock,
    this.folder,
    this.deletedAt,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<ScanPage> pages;
  final PageSizeKey pageSize;
  final PaperOrientation orientation;

  /// Someone on the Free plan watched an ad to export this document once without
  /// the ScanDoc watermark, and didn't export it yet.
  final bool watermarkRemoved;

  /// Someone watched an ad to draw on and sign this document. That stays.
  final bool markupUnlocked;

  /// The same, to translate this document.
  final bool translateUnlocked;
  final Stamps stamps;

  /// Whether it was made with the ID card scanner, so that its cards can be put on
  /// other pages.
  final bool isCard;

  /// Null without a password. While nobody entered it, the pages above are not
  /// known, nor anything else but the name, folder and dates.
  final DocumentLock? lock;

  /// The name of the folder it is in, if any. A folder exists for as long as a
  /// document is in it.
  final String? folder;

  /// When it was put in the trash. Null for all others.
  final DateTime? deletedAt;

  /// How many pages there are, also while they are locked.
  int get pageCount => pages.isEmpty ? lock?.pages ?? 0 : pages.length;

  /// The files of the pages, also while they are locked.
  Set<String> get files => pages.isEmpty ? {...?lock?.files} : {for (final p in pages) ...[p.file, p.original]};

  ScanDocument copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ScanPage>? pages,
    PageSizeKey? pageSize,
    PaperOrientation? orientation,
    bool? watermarkRemoved,
    bool? markupUnlocked,
    bool? translateUnlocked,
    Stamps? stamps,
    DocumentLock? Function()? lock,
    String? Function()? folder,
    DateTime? Function()? deletedAt,
  }) =>
      ScanDocument(
        id: id ?? this.id,
        name: name ?? this.name,
        createdAt: createdAt ?? this.createdAt,
        updatedAt: updatedAt ?? DateTime.now(),
        pages: pages ?? this.pages,
        pageSize: pageSize ?? this.pageSize,
        orientation: orientation ?? this.orientation,
        watermarkRemoved: watermarkRemoved ?? this.watermarkRemoved,
        markupUnlocked: markupUnlocked ?? this.markupUnlocked,
        translateUnlocked: translateUnlocked ?? this.translateUnlocked,
        stamps: stamps ?? this.stamps,
        isCard: isCard,
        lock: lock == null ? this.lock : lock(),
        folder: folder == null ? this.folder : folder(),
        deletedAt: deletedAt == null ? this.deletedAt : deletedAt(),
      );

  /// Same document with other pages, keeping its modified date.
  ScanDocument withPages(List<ScanPage> pages) => copyWith(pages: pages, updatedAt: updatedAt);

  /// What is left of a locked document without its password.
  ScanDocument closed() => ScanDocument.fromJson(toJson());

  /// The same document with what its lock hid.
  ScanDocument opened(Map<String, dynamic> contents) => ScanDocument.fromJson({...toJson(), ...contents});

  /// How it is kept on the phone. Of a locked document, that is the lock.
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'folder': ?folder,
        'deletedAt': ?deletedAt?.toIso8601String(),
        if (lock case final lock?) ...{'pages': const [], 'lock': lock.toJson()} else ...contents(),
      };

  /// Everything a password hides.
  Map<String, dynamic> contents() => {
        'pages': pages.map((p) => p.toJson()).toList(),
        'pageSize': pageSize.name,
        'orientation': orientation.name,
        if (watermarkRemoved) 'watermarkRemoved': true,
        if (markupUnlocked) 'markupUnlocked': true,
        if (translateUnlocked) 'translateUnlocked': true,
        if (!stamps.isNone) 'stamps': stamps.toJson(),
        if (isCard) 'isCard': true,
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
        markupUnlocked: j['markupUnlocked'] as bool? ?? false,
        translateUnlocked: j['translateUnlocked'] as bool? ?? false,
        stamps: j['stamps'] == null ? const Stamps() : Stamps.fromJson(j['stamps'] as Map<String, dynamic>),
        // Until version 0.8.1, only the name told.
        isCard: j['isCard'] as bool? ?? (j['name'] as String).startsWith(RegExp(r'ID card \d{4}-')),
        lock: j['lock'] == null ? null : DocumentLock.fromJson(j['lock'] as Map<String, dynamic>),
        folder: j['folder'] as String?,
        deletedAt: j['deletedAt'] == null ? null : DateTime.parse(j['deletedAt'] as String),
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
    this.freeName,
    this.freeEndsAt,
    this.firstName,
    this.lastName,
    this.phone,
    this.termsAccepted = true,
  });

  final int id;
  final String name;
  final String email;

  /// Null for accounts from before these were asked for.
  final String? firstName, lastName, phone;

  /// Whether the user agreed to the current Terms and Privacy Policy.
  final bool termsAccepted;

  /// 'user', 'moderator' or 'admin'.
  final String role;

  /// Changes with every new profile photo; null without one.
  final String? avatarVersion;

  bool get isAdmin => role == 'admin';

  /// Admins and moderators can use the whole app and manage accounts.
  bool get isStaff => isAdmin || role == 'moderator';

  /// 'free' or 'premium', as reported by the server at the last sync.
  final String plan;

  /// 'weekly', 'monthly', 'yearly', 'permanent' or 'free' while premium.
  final String? period;

  /// Free Premium without an end gets a date here too, for phones that are
  /// offline. [premiumUntil] is the one to show.
  final DateTime? expiresAt;

  /// What staff called the free Premium they turned on, and when it ends, if
  /// that is known.
  final String? freeName;
  final DateTime? freeEndsAt;

  /// Premium only counts while the paid period has not ended, so an expired
  /// plan turns free even when the phone is offline.
  bool get isPremium =>
      plan == 'premium' && (isPermanent || (expiresAt != null && expiresAt!.isAfter(DateTime.now())));

  /// Permanent Premium has no end date.
  bool get isPermanent => plan == 'premium' && period == 'permanent';

  /// Whether this is Premium that staff turned on for everyone or a group.
  bool get isFree => plan == 'premium' && period == 'free';

  /// The last moment of Premium, or null if there is none yet.
  DateTime? get premiumUntil => isFree ? freeEndsAt?.subtract(const Duration(seconds: 1)) : expiresAt;

  factory ApiUser.fromJson(Map<String, dynamic> j) {
    final m = j['membership'] as Map<String, dynamic>;
    final expires = m['expires_at'] as String?;
    final free = m['free'] as Map<String, dynamic>?;
    return ApiUser(
      id: j['id'] as int,
      name: j['name'] as String,
      email: j['email'] as String,
      role: j['role'] as String? ?? 'user',
      avatarVersion: j['avatar_version'] as String?,
      plan: m['plan'] as String,
      period: m['period'] as String?,
      expiresAt: expires == null ? null : DateTime.parse(expires),
      freeName: free?['name'] as String?,
      freeEndsAt: _date(free?['ends_at']),
      firstName: j['first_name'] as String?,
      lastName: j['last_name'] as String?,
      phone: j['phone'] as String?,
      termsAccepted: j['terms_accepted'] as bool? ?? true,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'email': email,
        'role': role,
        'avatar_version': avatarVersion,
        'first_name': firstName,
        'last_name': lastName,
        'phone': phone,
        'terms_accepted': termsAccepted,
        'membership': {
          'plan': plan,
          'period': period,
          'expires_at': expiresAt?.toIso8601String(),
          if (freeName != null) 'free': {'name': freeName, 'ends_at': freeEndsAt?.toUtc().toIso8601String()},
        },
      };
}

/// What someone fills in to sign up.
class SignUpDetails {
  const SignUpDetails({
    required this.firstName,
    required this.lastName,
    this.phone,
    required this.email,
    required this.password,
  });

  final String firstName, lastName, email, password;

  /// Like +639171234567, or null: a number is optional.
  final String? phone;
}

/// A sign-up that waits for the code from the email.
class PendingSignUp {
  const PendingSignUp(this.token, this.details);

  final String token;
  final SignUpDetails details;

  String get email => details.email;
}

/// A forgotten password that waits for the code from the email.
class PendingReset {
  const PendingReset(this.token, this.email);

  final String token, email;
}

/// What a plan costs one person, in centavos.
class PlanPrice {
  const PlanPrice(this.full, [int? price, this.percent = 0, this.offer, this.endsAt]) : _price = price ?? full;

  factory PlanPrice.fromJson(Map<String, dynamic> j) => PlanPrice(
        j['full_cents'] as int,
        j['price_cents'] as int,
        j['percent'] as int,
        j['offer'] as String?,
        _date(j['ends_at']),
      );

  final int full, percent;
  final int _price;

  /// Name of the discount.
  final String? offer;
  final DateTime? endsAt;

  /// The phone can be offline when a discount ends.
  bool get isDiscounted => percent > 0 && (endsAt == null || endsAt!.isAfter(DateTime.now()));
  int get price => isDiscounted ? _price : full;

  /// For someone new, until the server was reached once. Keep in step with
  /// `config/membership.php` in the API.
  static const defaults = {
    'monthly': PlanPrice(12900),
    'yearly': PlanPrice(154800, 123800, 20, 'First-time subscribers'),
  };

  static Map<String, PlanPrice> all(dynamic json) => {
        ...defaults,
        for (final MapEntry(:key, :value) in (json as Map<String, dynamic>? ?? const {}).entries)
          key: PlanPrice.fromJson(value as Map<String, dynamic>),
      };
}

/// In whole pesos, like the server.
int discounted(int cents, int percent) => (cents * (100 - percent) / 10000).round() * 100;

/// 123800 -> '₱1,238'.
String pesos(int cents) =>
    '₱${(cents / 100).round().toString().replaceAllMapped(RegExp(r'\d(?=(\d{3})+$)'), (m) => '${m[0]},')}';

/// A percentage off that staff started.
class Discount {
  Discount.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        name = j['name'] as String,
        percent = j['percent'] as int,
        period = j['period'] as String?,
        firstTimeOnly = j['first_time_only'] as bool,
        startsAt = _date(j['starts_at']),
        // It ends at midnight; people know it by its last day.
        endsAt = _date(j['ends_at'])?.subtract(const Duration(seconds: 1)),
        status = j['status'] as String;

  final int id, percent;
  final String name;

  /// 'monthly', 'yearly', or null for both.
  final String? period;
  final bool firstTimeOnly;
  final DateTime? startsAt, endsAt;

  /// 'off', 'planned', 'active' or 'ended'.
  final String status;
}

/// Who gets free Premium. The names are those of the API.
enum Audience {
  everyone('Everyone'),
  newAccounts('New accounts', 'new'),
  oldAccounts('Old accounts', 'old'),
  registered('By sign-up date'),
  active('Active accounts');

  const Audience(this.label, [this._key]);

  final String label;
  final String? _key;

  String get key => _key ?? name;
}

/// Premium that an admin turned on for a group of people.
class FreePremium {
  FreePremium.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        name = j['name'] as String,
        audience = Audience.values.firstWhere((a) => a.key == j['audience'], orElse: () => Audience.everyone),
        registeredFrom = _date(j['registered_from']),
        registeredUntil = _date(j['registered_until'])?.subtract(const Duration(seconds: 1)),
        activeDays = j['active_days'] as int?,
        startsAt = _date(j['starts_at'])!,
        // Like a discount, it ends at midnight after its last day.
        endsAt = _date(j['ends_at'])?.subtract(const Duration(seconds: 1)),
        status = j['status'] as String,
        people = j['people'] as int;

  final int id, people;
  final String name;
  final Audience audience;
  final DateTime? registeredFrom, registeredUntil, endsAt;
  final int? activeDays;
  final DateTime startsAt;

  /// 'off', 'planned', 'active' or 'ended'.
  final String status;
}

/// A message from staff to everyone with an account.
class Memo {
  Memo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        title = j['title'] as String,
        body = j['body'] as String,
        from = j['from'] as String?,
        createdAt = _date(j['created_at'])!;

  final int id;
  final String title, body;

  /// 'admin' or 'moderator'. Null if the writer is not staff anymore.
  final String? from;
  final DateTime createdAt;

  String get sender => from == null ? 'the ScanDoc team' : periodLabel(from);
}

/// Something important about someone's own account. The server writes the text,
/// so new kinds need no new app.
class Notice {
  Notice.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        kind = j['kind'] as String,
        title = j['title'] as String,
        body = j['body'] as String,
        date = _date(j['date']),
        open = j['open'] as String?,
        createdAt = _date(j['created_at'])!;

  final String id;

  /// 'premium' or 'security'.
  final String kind;

  /// [body] can have "{date}" in it, which stands for [date].
  final String title, body;
  final DateTime? date;

  /// What to show when it is tapped: 'plans', 'logins' or nothing.
  final String? open;
  final DateTime createdAt;
}

/// A promotion picture on the home page.
class PromoBanner {
  PromoBanner.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        width = j['width'] as int,
        height = j['height'] as int,
        link = j['link'] as String?,
        endsAt = _date(j['ends_at']);

  final int id, width, height;
  final String? link;
  final DateTime? endsAt;

  bool get ended => endsAt?.isBefore(DateTime.now()) ?? false;
}

/// A version of the app, and where to download it.
class AppRelease {
  AppRelease.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        version = j['version'] as String,
        link = j['link'] as String,
        notes = j['notes'] as String? ?? '',
        createdAt = _date(j['created_at'])!;

  final int id;
  final String version, link, notes;
  final DateTime createdAt;
}

/// The ads that admins can turn on and off, by their name on the server.
enum AdKind {
  /// Over the loading screen, with "Continue to app".
  appOpen('app_open'),

  // To watch instead of getting Premium.
  watermark('watermark'),
  markup('markup'),
  translate('translate');

  const AdKind(this.key);

  final String key;

  /// Those that are on, from an answer of the server.
  static Set<AdKind> on(Map<String, dynamic> j) => {for (final ad in values) if (j[ad.key] == true) ad};

  /// Until the server was asked for the first time.
  static const atFirst = {watermark, markup, translate};
}

/// Everything staff announced.
class News {
  const News({
    this.prices = PlanPrice.defaults,
    this.memos = const [],
    this.notices = const [],
    this.banners = const [],
    this.release,
    this.freePremium,
    this.ads = AdKind.atFirst,
  });

  factory News.fromJson(Map<String, dynamic> j) => News(
        prices: PlanPrice.all(j['prices']),
        memos: [for (final m in j['memos'] as List) Memo.fromJson(m as Map<String, dynamic>)],
        notices: [for (final n in j['notices'] as List? ?? const []) Notice.fromJson(n as Map<String, dynamic>)],
        banners: [for (final b in j['banners'] as List) PromoBanner.fromJson(b as Map<String, dynamic>)],
        release: j['release'] == null ? null : AppRelease.fromJson(j['release'] as Map<String, dynamic>),
        freePremium: switch (j['free_premium']) {
          {'name': final String name, 'ends_at': final String? end} => (
              name: name,
              until: _date(end)?.subtract(const Duration(seconds: 1)),
            ),
          _ => null,
        },
        ads: switch (j['ads']) {
          final Map<String, dynamic> ads => AdKind.on(ads),
          _ => AdKind.atFirst,
        },
      );

  final Map<String, PlanPrice> prices;
  final List<Memo> memos;
  final List<Notice> notices;
  final List<PromoBanner> banners;
  final AppRelease? release;

  /// What someone gets who makes an account now. Only told without an account.
  final ({String name, DateTime? until})? freePremium;

  /// The ads that are on.
  final Set<AdKind> ads;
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
  ManagedUser(this.account, {
    required this.disabled,
    required this.canManage,
    this.mainAdmin = false,
    this.createdAt,
    this.lastSeen,
    this.emailVerified = true,
  });

  factory ManagedUser.fromJson(Map<String, dynamic> j) => ManagedUser(
        ApiUser.fromJson(j),
        disabled: j['disabled'] as bool,
        canManage: j['can_manage'] as bool,
        mainAdmin: j['main_admin'] as bool? ?? false,
        createdAt: _date(j['created_at']),
        lastSeen: _date(j['last_seen_at']),
        emailVerified: j['email_verified'] as bool? ?? true,
      );

  final ApiUser account;
  final bool disabled;

  /// Whether the signed-in admin or moderator may change this account.
  final bool canManage;

  /// The owner of ScanDoc, whose account no other admin can change.
  final bool mainAdmin;
  final DateTime? createdAt;

  /// When this person last logged in or opened the app. Null if never, or if
  /// the signed-in moderator may not see it.
  final DateTime? lastSeen;

  String get roleLabel => mainAdmin
      ? 'Main admin'
      : account.isStaff
          ? periodLabel(account.role)
          : 'Member';

  /// Whether the user entered the code sent to their email.
  final bool emailVerified;
}

/// A sign-up, a login, or something unusual.
class Activity {
  Activity.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        type = j['type'] as String,
        unusual = j['unusual'] as bool,
        userId = (j['user'] as Map?)?['id'] as int?,
        userName = (j['user'] as Map?)?['name'] as String?,
        email = j['email'] as String?,
        ip = j['ip'] as String?,
        device = j['device'] as String?,
        deviceName = j['device_name'] as String?,
        appVersion = j['app_version'] as String?,
        newPhone = j['new_phone'] as bool? ?? false,
        thisPhone = j['this_phone'] as bool? ?? false,
        createdAt = _date(j['created_at'])!;

  final int id;
  final String type;
  final bool unusual;

  /// Only in someone's own login activity: the account was not used on this
  /// phone before, and it is the phone that asks.
  final bool newPhone, thisPhone;
  final int? userId;
  final String? userName, email, ip, device, deviceName, appVersion;
  final DateTime createdAt;

  String get who => userName ?? email ?? 'Someone without an account';

  String get title => switch (type) {
        'registered' => 'Signed up',
        'login' => 'Logged in',
        'login_failed' => 'Wrong password',
        'password_changed' => 'Password changed',
        'blocked' => 'Blocked, but tried again',
        'password_guessing' => 'Guessing passwords',
        'many_accounts' => 'Several accounts on one phone',
        'modified_app' => 'Changed copy of the app',
        'premium_without_access' => 'Premium used without access',
        _ => type,
      };

  /// What it means, for staff who decide what to do.
  String? get explanation => switch (type) {
        'login_failed' => 'Someone entered a wrong password, or an email without an account.',
        'blocked' => 'A blocked phone or network tried to use an account.',
        'password_guessing' => 'Many wrong passwords in one hour, for this account or from this address.',
        'many_accounts' => 'Three or more accounts are used on this phone. It can be a shared phone, or someone making '
            'new accounts to get around a block.',
        'modified_app' => 'The app on this phone is not the one you published. Someone may have changed it to unlock '
            'Premium.',
        'premium_without_access' => 'Premium tools were used while this account had no Premium. The original app does '
            'not allow that.',
        _ => null,
      };
}

/// One entry, with what is needed to decide about blocking.
class ActivityDetails {
  ActivityDetails.fromJson(Map<String, dynamic> j)
      : activity = Activity.fromJson(j['activity'] as Map<String, dynamic>),
        accountsOnAddress = j['accounts_on_address'] as int,
        accountsOnDevice = j['accounts_on_device'] as int,
        addressBlock = j['address_block'] as int?,
        deviceBlock = j['device_block'] as int?;

  final Activity activity;
  final int accountsOnAddress, accountsOnDevice;

  /// The ID of the block in force, if there is one.
  final int? addressBlock, deviceBlock;
}

class ActivitySummary {
  ActivitySummary.fromJson(Map<String, dynamic> j)
      : signUps = [
          for (final d in j['sign_ups'] as List) (day: DateTime.parse(d['date'] as String), count: d['count'] as int),
        ],
        loginsToday = j['logins_today'] as int,
        activeDevices = j['active_devices'] as int,
        unusual = j['unusual'] as int,
        blocks = j['blocks'] as int,
        latestUnusual = [
          for (final a in j['latest_unusual'] as List) Activity.fromJson(a as Map<String, dynamic>),
        ];

  /// The last 14 days, oldest first.
  final List<({DateTime day, int count})> signUps;

  /// Different people today, different phones and entries in the last 7 days.
  final int loginsToday, activeDevices, unusual;
  final int blocks;
  final List<Activity> latestUnusual;

  int get signUpsToday => signUps.last.count;
}

/// A phone an account was used on.
class UserDevice {
  UserDevice.fromJson(Map<String, dynamic> j)
      : device = j['device'] as String,
        name = j['name'] as String? ?? 'Unknown phone',
        appVersion = j['app_version'] as String?,
        ip = j['ip'] as String?,
        lastSeen = _date(j['last_seen_at'])!,
        block = j['block'] as int?;

  final String device, name;
  final String? appVersion, ip;
  final DateTime lastSeen;
  final int? block;
}

/// A phone or internet address that can't use accounts.
class Block {
  Block.fromJson(Map<String, dynamic> j)
      : id = j['id'] as int,
        isDevice = j['type'] == 'device',
        value = j['value'] as String,
        label = j['label'] as String?,
        createdBy = j['created_by'] as String?,
        expiresAt = _date(j['expires_at']),
        createdAt = _date(j['created_at'])!;

  final int id;
  final bool isDevice;
  final String value;
  final String? label, createdBy;
  final DateTime? expiresAt;
  final DateTime createdAt;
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
        // Staff gave it directly, so the person never saw the code.
        'voucher' when actor != null => 'Voucher from $actor',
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
        redeemable = j['redeemable'] as bool,
        givenTo = (j['given_to'] as List?)?.cast<String>();

  final int id;
  final String code;
  final String period;
  final int maxUses;
  final int usedCount;
  final DateTime? expiresAt;
  final bool disabled;
  final bool redeemable;

  /// The names of the people staff gave it to. Null for a code to share.
  final List<String>? givenTo;

  bool get fullyUsed => usedCount >= maxUses;

  String get status => givenTo != null
      ? 'Given'
      : fullyUsed
          ? 'Fully used'
          : disabled
              ? 'Turned off'
              : redeemable
                  ? 'Active'
                  : 'Expired';
}

class Overview {
  Overview.fromJson(Map<String, dynamic> j)
      : users = j['users'] as int,
        newThisWeek = j['new_this_week'] as int,
        premium = j['premium'] as int,
        disabled = j['disabled'] as int,
        unusual = j['unusual'] as int? ?? 0;

  final int users;
  final int newThisWeek;
  final int premium;
  final int disabled;

  /// Unusual activity in the last 7 days.
  final int unusual;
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
