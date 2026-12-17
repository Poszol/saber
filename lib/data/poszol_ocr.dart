// Poszol: handwriting recognition (Zoli 2026-12-17: "az írott szöveget alatta
// rendes betűkké alakítja és kereshető").
//
// Google ML Kit digital ink recognition reads the pen strokes themselves (not a
// picture), on the device, without internet once the Hungarian model (~20 MB)
// is downloaded. A page's pen strokes are grouped into lines; each line is
// recognized once and remembered by a signature of its strokes, so only new or
// changed lines are read again. The results live in one index file outside the
// notes folder: it gives the grey text back at once when a note is opened, and
// it is what the search looks through.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart'
    as mlkit;
import 'package:logging/logging.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:sbn/tool_id.dart';

/// One recognized line of handwriting: where it is on the page and what it says.
class OcrLine {
  const OcrLine({required this.rect, required this.text, required this.sig});

  final Rect rect;
  final String text;

  /// A signature of the strokes the line was read from.
  final String sig;

  Map<String, dynamic> toJson() => {
    's': sig,
    't': text,
    'x': rect.left,
    'y': rect.top,
    'w': rect.width,
    'h': rect.height,
  };

  static OcrLine? fromJson(Object? json) {
    if (json is! Map) return null;
    final sig = json['s'], text = json['t'];
    final x = json['x'], y = json['y'], w = json['w'], h = json['h'];
    if (sig is! String || text is! String) return null;
    if (x is! num || y is! num || w is! num || h is! num) return null;
    return OcrLine(
      rect: Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()),
      text: text,
      sig: sig,
    );
  }
}

/// A search hit: the note and a piece of its recognized text.
class OcrHit {
  const OcrHit({required this.filePath, required this.snippet});
  final String filePath;
  final String snippet;
}

abstract final class PoszolOcr {
  static final log = Logger('PoszolOcr');

  /// The language of the handwriting.
  static const language = 'hu';

  static bool get supported => Platform.isAndroid || Platform.isIOS;

  static Future<bool>? _preparing;
  static mlkit.DigitalInkRecognizer? _recognizer;

  /// Lines already read, by signature (shared by all notes in this session).
  static final _known = <String, String>{};

  /// Downloads the Hungarian model once (it may take a while the first time),
  /// then keeps a recognizer ready. A failure is retried on the next call.
  static Future<bool> prepare() => _preparing ??= _prepare();
  static Future<bool> _prepare() async {
    if (!supported) return false;
    try {
      final models = mlkit.DigitalInkRecognizerModelManager();
      if (!await models.isModelDownloaded(language)) {
        log.info('downloading the $language handwriting model');
        final ok = await models.downloadModel(language, isWifiRequired: false);
        if (!ok) {
          _preparing = null;
          return false;
        }
      }
      _recognizer = mlkit.DigitalInkRecognizer(languageCode: language);
      return true;
    } catch (e, st) {
      log.warning('could not prepare the recognizer', e, st);
      _preparing = null;
      return false;
    }
  }

  // ---- lines ---------------------------------------------------------------

  static bool _isWriting(Stroke s) =>
      s.toolId == ToolId.fountainPen ||
      s.toolId == ToolId.ballpointPen ||
      s.toolId == ToolId.pencil;

  static Rect? _bounds(List<Offset> pts) {
    if (pts.isEmpty) return null;
    var l = pts.first.dx, r = l, t = pts.first.dy, b = t;
    for (final p in pts) {
      l = min(l, p.dx);
      r = max(r, p.dx);
      t = min(t, p.dy);
      b = max(b, p.dy);
    }
    return Rect.fromLTRB(l, t, r, b);
  }

  /// Groups the page's pen strokes into lines of writing. Bigger strokes
  /// (letters) make the lines; small ones (accents, dots) join the nearest line,
  /// the one below on a tie, as accents sit above their letters. Within a line
  /// the strokes keep the order they were written in.
  static List<List<(Stroke, List<Offset>, Rect)>> groupLines(
    List<Stroke> strokes,
  ) {
    final items = <(Stroke, List<Offset>, Rect)>[];
    for (final s in strokes) {
      if (!_isWriting(s)) continue;
      final pts = s.inkOffsets;
      final r = _bounds(pts);
      if (r == null) continue;
      items.add((s, pts, r));
    }
    if (items.isEmpty) return const [];

    final heights = items.map((i) => i.$3.height).toList()..sort();
    final median = max(heights[heights.length ~/ 2], 4.0);
    final big = items.where((i) => i.$3.height >= median * 0.4).toList()
      ..sort((a, b) => a.$3.top.compareTo(b.$3.top));
    final small = items.where((i) => i.$3.height < median * 0.4);

    final lines = <List<(Stroke, List<Offset>, Rect)>>[];
    final bands = <Rect>[];
    for (final it in big) {
      final r = it.$3;
      var best = -1;
      var bestOverlap = 0.0;
      for (var i = 0; i < bands.length; i++) {
        final overlap = min(r.bottom, bands[i].bottom) - max(r.top, bands[i].top);
        final need = 0.4 * min(r.height, bands[i].height);
        if (overlap > need && overlap > bestOverlap) {
          best = i;
          bestOverlap = overlap;
        }
      }
      if (best < 0) {
        lines.add([it]);
        bands.add(r);
      } else {
        lines[best].add(it);
        // the band grows sideways freely, upwards and downwards a little
        final b = bands[best];
        bands[best] = Rect.fromLTRB(
          min(b.left, r.left),
          min(b.top, r.top),
          max(b.right, r.right),
          max(b.bottom, r.bottom),
        );
      }
    }
    for (final it in small) {
      if (bands.isEmpty) break;
      final c = it.$3.center.dy;
      // ékezet és i-pont a betűje FÖLÖTT van: két sor közötti apró jelnél
      // az alatta lévő sor erősebben húz (a távolsága 0,6-szorosan számít)
      var best = 0;
      var bestScore = double.infinity;
      var bestDist = double.infinity;
      for (var i = 0; i < bands.length; i++) {
        final b = bands[i];
        final d = c < b.top ? b.top - c : (c > b.bottom ? c - b.bottom : 0.0);
        final score = c < b.top ? d * 0.6 : d;
        if (score < bestScore) {
          best = i;
          bestScore = score;
          bestDist = d;
        }
      }
      if (bestDist <= median * 1.2) lines[best].add(it);
    }

    // back into writing order within each line, lines from top to bottom
    final order = {for (var i = 0; i < strokes.length; i++) strokes[i]: i};
    for (final line in lines) {
      line.sort((a, b) => order[a.$1]!.compareTo(order[b.$1]!));
    }
    final idx = List.generate(lines.length, (i) => i)
      ..sort((a, b) => bands[a].top.compareTo(bands[b].top));
    return [for (final i in idx) lines[i]];
  }

  static String _sig(List<(Stroke, List<Offset>, Rect)> line) {
    final sb = StringBuffer();
    for (final (_, pts, r) in line) {
      sb
        ..write(pts.length)
        ..write(':')
        ..write(r.left.round())
        ..write(',')
        ..write(r.top.round())
        ..write(',')
        ..write(r.right.round())
        ..write(',')
        ..write(r.bottom.round())
        ..write(';');
    }
    return sb.toString();
  }

  /// Reads a page: the lines whose strokes have not changed come from memory,
  /// the others are recognized now. Returns null if the recognizer is not
  /// available (yet).
  static Future<List<OcrLine>?> readPage(
    List<Stroke> strokes, {
    required Size pageSize,
  }) async {
    final lines = groupLines(strokes);
    final out = <OcrLine>[];
    for (final line in lines) {
      final sig = _sig(line);
      final rect = line
          .map((i) => i.$3)
          .reduce((a, b) => a.expandToInclude(b));
      var text = _known[sig];
      if (text == null) {
        if (!await prepare()) return null;
        text = await _recognize(line, pageSize: pageSize, lineRect: rect);
        if (text == null) return null;
        _known[sig] = text;
      }
      if (text.trim().isEmpty) continue;
      out.add(OcrLine(rect: rect, text: text.trim(), sig: sig));
    }
    return out;
  }

  static Future<String?> _recognize(
    List<(Stroke, List<Offset>, Rect)> line, {
    required Size pageSize,
    required Rect lineRect,
  }) async {
    final recognizer = _recognizer;
    if (recognizer == null) return null;
    final ink = mlkit.Ink();
    var t = 0;
    for (final (_, pts, _) in line) {
      final stroke = mlkit.Stroke();
      for (final p in pts) {
        stroke.points.add(mlkit.StrokePoint(x: p.dx, y: p.dy, t: t));
        t += 8;
      }
      ink.strokes.add(stroke);
      t += 150;
    }
    try {
      final candidates = await recognizer.recognize(
        ink,
        context: mlkit.DigitalInkRecognitionContext(
          writingArea: mlkit.WritingArea(
            width: pageSize.width,
            height: max(lineRect.height * 1.6, 1),
          ),
        ),
      );
      return candidates.isEmpty ? '' : candidates.first.text;
    } catch (e, st) {
      log.warning('recognition failed', e, st);
      return null;
    }
  }

  // ---- the index (for opening and searching) -------------------------------

  static Map<String, dynamic>? _index;
  static Future<File> _indexFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/poszol_ocr_index.json');
  }

  static Future<Map<String, dynamic>> _loadIndex() async {
    if (_index != null) return _index!;
    try {
      final f = await _indexFile();
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map<String, dynamic>) return _index = j;
      }
    } catch (e, st) {
      log.warning('could not read the index', e, st);
    }
    return _index = <String, dynamic>{};
  }

  static Timer? _saveTimer;
  static void _saveIndexSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final f = await _indexFile();
        await f.writeAsString(jsonEncode(_index ?? const {}));
      } catch (e, st) {
        log.warning('could not write the index', e, st);
      }
    });
  }

  /// The lines remembered for a note, page by page (also fills the memory, so
  /// unchanged lines are not read again).
  static Future<List<List<OcrLine>>> linesOf(String filePath) async {
    final index = await _loadIndex();
    final pages = index[filePath];
    if (pages is! List) return const [];
    final out = <List<OcrLine>>[];
    for (final page in pages) {
      final lines = <OcrLine>[];
      if (page is List) {
        for (final j in page) {
          final line = OcrLine.fromJson(j);
          if (line == null) continue;
          lines.add(line);
          _known[line.sig] = line.text;
        }
      }
      out.add(lines);
    }
    return out;
  }

  /// Remembers a note's recognized lines (by page) under its path.
  static Future<void> remember(
    String filePath,
    List<List<OcrLine>> pages, {
    String? oldPath,
  }) async {
    if (filePath.isEmpty) return;
    final index = await _loadIndex();
    if (oldPath != null && oldPath != filePath) index.remove(oldPath);
    if (pages.every((p) => p.isEmpty)) {
      index.remove(filePath);
    } else {
      index[filePath] = [
        for (final p in pages) [for (final l in p) l.toJson()],
      ];
    }
    _saveIndexSoon();
  }

  /// Folds case and Hungarian accents, so "folyo" finds "folyó".
  static String fold(String s) {
    const from = 'áàâäãåéèêëíìîïóòôöőõúùûüűñç';
    const to = 'aaaaaaeeeeiiiiooooooouuuuunc';
    final lower = s.toLowerCase();
    final sb = StringBuffer();
    for (final ch in lower.split('')) {
      final i = from.indexOf(ch);
      sb.write(i < 0 ? ch : to[i]);
    }
    return sb.toString();
  }

  /// Notes whose handwriting contains every word of [query].
  static Future<List<OcrHit>> search(
    String query, {
    required bool Function(String filePath) exists,
  }) async {
    final words = fold(query).split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.isEmpty) return const [];
    final index = await _loadIndex();
    final hits = <OcrHit>[];
    final gone = <String>[];
    for (final MapEntry(key: path, value: pages) in index.entries) {
      if (!exists(path)) {
        gone.add(path);
        continue;
      }
      if (pages is! List) continue;
      final text = [
        for (final page in pages)
          if (page is List)
            for (final j in page)
              if (j is Map && j['t'] is String) j['t'] as String,
      ].join('\n');
      final folded = fold(text);
      if (!words.every(folded.contains)) continue;
      final at = folded.indexOf(words.first);
      final from = max(0, at - 30), to = min(text.length, at + 60);
      final snippet =
          '${from > 0 ? '…' : ''}${text.substring(from, to).replaceAll('\n', ' ')}${to < text.length ? '…' : ''}';
      hits.add(OcrHit(filePath: path, snippet: snippet));
    }
    if (gone.isNotEmpty) {
      gone.forEach(index.remove);
      _saveIndexSoon();
    }
    return hits;
  }
}
