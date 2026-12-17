// Poszol: sorszámozott, dátumos PDF-fájlnév jegyzetenként.
// Példa: Matek_003_2026-12-17_1047.pdf

import 'dart:convert';

import 'package:saber/data/prefs.dart';

abstract final class PdfNaming {
  static final _illegal = RegExp(r'[\\/:*?"<>|\x00-\x1F]');

  static String _two(int v) => v.toString().padLeft(2, '0');

  /// A következő sorszámú fájlnév; a sorszámot el is tárolja.
  static String next({required String noteKey, required String title}) {
    Map<String, dynamic> counters;
    try {
      counters = (jsonDecode(stows.pdfExportCounters.value) as Map)
          .cast<String, dynamic>();
    } catch (_) {
      counters = {};
    }
    final n = ((counters[noteKey] as num?)?.toInt() ?? 0) + 1;
    counters[noteKey] = n;
    stows.pdfExportCounters.value = jsonEncode(counters);

    final now = DateTime.now();
    final stamp =
        '${now.year}-${_two(now.month)}-${_two(now.day)}_${_two(now.hour)}${_two(now.minute)}';
    var safe = title.replaceAll(_illegal, '_').trim();
    if (safe.isEmpty) safe = 'Jegyzet';
    return '${safe}_${n.toString().padLeft(3, '0')}_$stamp.pdf';
  }
}
