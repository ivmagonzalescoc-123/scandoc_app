import 'dart:math';

import 'font_widths.dart';
import 'page_ink.dart';
import 'scan_words.dart';

// Text recognition also makes a guess at what was written by hand. As text it
// would no longer look like the page, so these words are found here, to stay a
// picture. The numbers were measured on 2,600 words, printed and written.

/// What tells a word of a printer from one of a pen.
class _Look {
  _Look(this.letters, this.fit, this.score, this.color);

  final int letters;

  /// How wide it is for its height, compared with Arial.
  final double fit;

  /// Above 0 for written, below for printed.
  double score;
  final (double, double, double)? color;
}

/// The words in [lines] that were written by hand. [rules] are the lines on the
/// page that belong to no table.
Set<ScanWord> findHandwriting(List<List<ScanWord>> lines, PageInk ink, [List<Rule> rules = const []]) {
  final looks = {for (final line in lines) for (final word in line) word: ?_lookOf(word, ink)};
  if (looks.isEmpty) return {};

  // Other fonts are wider or narrower than Arial, but always the same.
  final usual = middleOf([for (final l in looks.values) if (l.letters > 2) l.fit]).clamp(-0.2, 0.35);
  // How sure text recognition mostly is on this page. Less for all words of a
  // bad scan, and only for some if those were written.
  final sure = middleOf([for (final w in looks.keys) if (w.sure > 0) w.sure]).clamp(0.6, 0.9);
  for (final MapEntry(key: word, value: look) in looks.entries) {
    // The room beside one letter is not in its box, so its width says nothing.
    if (look.letters > 1) look.score += 6.5 * min(0.6, (look.fit - usual).abs());
    if (word.sure > 0) look.score += ((sure - 0.15 - word.sure) * 7).clamp(-1.0, 4.0);
    // Nobody writes in white on a dark ground.
    if (look.color case final color? when word.lifted && min(color.$1, min(color.$2, color.$3)) > 0.7) look.score -= 4;
    // What text recognition can't read next to it was mostly written too.
    if (_unread(word, lines, ink)) look.score += 2.5;
    if (_filledIn(word, lines, rules)) look.score += 2;
  }
  final found = _together(lines, looks);

  // One number is too little to tell, but it has the color of the pen.
  (double, double, double)? colorOf(Iterable<ScanWord> words) {
    final colors = [for (final w in words) if (looks[w]!.letters > 1) ?looks[w]!.color];
    if (colors.length < 2) return null;
    return (
      middleOf([for (final c in colors) c.$1]),
      middleOf([for (final c in colors) c.$2]),
      middleOf([for (final c in colors) c.$3]),
    );
  }

  final pen = colorOf(found), printed = colorOf(looks.keys.where((w) => !found.contains(w)));
  if (pen == null || printed == null) return found;
  final between = _away(pen, printed);
  if (between < 0.15) return found;
  for (final line in lines) {
    final more = <_Look, double>{};
    for (final word in line) {
      final look = looks[word];
      if (look == null || look.score <= -2) continue;
      if (look.color case final color?) {
        more[look] = 4 * ((_away(color, printed) - _away(color, pen)) / between).clamp(-1.0, 1.0);
      }
    }
    // A printed heading can have that color too. Several words tell enough
    // without it.
    final same = [for (final MapEntry(:key, :value) in more.entries) if (value > 0) key];
    if (same.fold(0, (sum, l) => sum + l.letters) > 7 && same.fold(0.0, (sum, l) => sum + _sumOf(l)) < -1.5) continue;
    more.forEach((look, value) => look.score += value);
  }
  return _together(lines, looks);
}

double _away((double, double, double) a, (double, double, double) b) =>
    sqrt(pow(a.$1 - b.$1, 2) + pow(a.$2 - b.$2, 2) + pow(a.$3 - b.$3, 2));

final _tall = RegExp(r'[A-Z0-9bdfhkltij₱]'), _deep = RegExp(r'[gjpqy]');

_Look? _lookOf(ScanWord word, PageInk ink) {
  final edges = ink.edgesIn(word.box), high = word.box.bottom - word.box.top;
  if (edges == null || high <= 0 || word.width <= 0) return null;
  final (starts, ends) = edges;
  final letters = lettersOf(word.text);
  final size = high / ((word.text.contains(_tall) ? 0.72 : 0.5) + (word.text.contains(_deep) ? 0.21 : 0));
  return _Look(
    letters,
    log(word.width / max(0.1, DocumentFont.arial.widthOf(word.text)) / size),
    // A short word tells less.
    (letters < 3 ? 9.2 - 7.5 * starts : 10.2 - 11.3 * starts) - 5.9 * ends,
    ink.colorIn(word.box),
  );
}

/// Whether this word is on a line to fill in: one that starts after a word, and
/// goes on after the last word on it.
bool _filledIn(ScanWord word, List<List<ScanWord>> lines, List<Rule> rules) {
  final b = word.box, high = b.bottom - b.top;
  for (final r in rules) {
    if ((r.at - b.bottom).abs() > high * 0.7 || b.left < r.start - 4 || b.right > r.end + 4) continue;
    var label = false, last = r.start;
    for (final line in lines) {
      for (final w in line) {
        if (w.box.top > b.bottom || w.box.bottom < b.top) continue;
        if (w.box.right < r.start + 4) {
          if (r.start - w.box.right < 30) label = true;
        } else if (w.box.left < r.end) {
          last = max(last, w.box.right);
        }
      }
    }
    if (label && r.end - last > 20) return true;
  }
  return false;
}

/// Whether there is something as high as this word right beside it, that was not
/// recognized as text.
bool _unread(ScanWord word, List<List<ScanWord>> lines, PageInk ink) {
  final b = word.box, high = b.bottom - b.top;
  bool letters(double left, double right) {
    for (final line in lines) {
      for (final w in line) {
        if (w == word || w.box.bottom < b.top + high * 0.2 || w.box.top > b.bottom - high * 0.2) continue;
        if (w.box.right > left && w.box.left < right) {
          // Up to the next word.
          w.box.left > b.left ? right = min(right, w.box.left) : left = max(left, w.box.right);
        }
      }
    }
    if (right - left < high * 0.4) return false;
    final found = ink.inkIn((left: left, top: b.top, right: right, bottom: b.bottom));
    if (found == null || found.bottom - found.top <= high * 0.6 || found.right - found.left <= high * 0.4) return false;
    // A logo goes on above and below the line.
    bool more(double top, double bottom) =>
        ink.inkIn((left: found.left, top: top, right: found.right, bottom: bottom)) != null;
    return !more(b.top - high * 0.5, b.top - high * 0.3) || !more(b.bottom + high * 0.3, b.bottom + high * 0.5);
  }

  return letters(b.left - high * 2, b.left - high * 0.2) || letters(b.right + high * 0.2, b.right + high * 2);
}

/// What a word adds when a line is decided. In doubt it is printed.
double _sumOf(_Look look) => (look.score.clamp(-6.0, 6.0) - 1.5) * min(1, 0.25 + look.letters * 0.15);

/// Decides for whole lines at once: words next to each other mostly are of the
/// same kind, which helps with short ones.
Set<ScanWord> _together(List<List<ScanWord>> lines, Map<ScanWord, _Look> looks) {
  final result = <ScanWord>{};
  for (final line in lines) {
    // The best sums when the last word is printed or written, and what the word
    // before it was then.
    // Tables are full of single numbers, which say little: mostly printed.
    var printed = 0.0, written = line.fold(0, (sum, w) => sum + lettersOf(w.text)) < 3 ? -1.0 : 0.0;
    final before = <(bool, bool)>[];
    for (final (i, word) in line.indexed) {
      final look = looks[word];
      // Signs alone go with the words beside them.
      final score = look == null || look.letters == 0 ? 0.0 : _sumOf(look);
      // Where there is room between them, it is more likely to change.
      final gap = i == 0 ? 0.0 : word.box.left - line[i - 1].box.right;
      final change = i == 0 ? 0.0 : gap > (word.box.bottom - word.box.top) * 1.2 ? 1.5 : 4.0;
      final (toPrinted, toWritten) = (written - change > printed, printed - change <= written);
      before.add((toPrinted, toWritten));
      (printed, written) = (max(printed, written - change) - score, max(written, printed - change) + score);
    }
    var hand = written > printed;
    for (var i = line.length - 1; i >= 0; i--) {
      if (hand) result.add(line[i]);
      hand = hand ? before[i].$2 : before[i].$1;
    }
  }
  return result;
}
