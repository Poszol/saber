// Poszol: tenyérvédelem univerzális (ujjnak látszó) tollhoz.
//
// Az Android az ilyen tollat és a tenyeret is ujjként jelenti. Két egyszerű
// szűrő dönti el, mi a tenyér:
//  - tenyérzóna: az itt leérő érintés sosem rajzol, nem nagyít, nem lapoz;
//  - nagy érintés: a küszöbnél nagyobb érintési felület tenyérnek számít.
// A kiszűrt érintést a vászon gesztusfelismerője egyszerűen nem veszi fel,
// így a toll vonala zavartalanul megy tovább, és a tenyér nem teszi
// kétujjas nagyítássá a mozdulatot.

import 'dart:collection';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saber/data/prefs.dart';

abstract final class PalmFilter {
  /// A zóna-réteg kulcsa: ehhez képest számoljuk az érintés helyét.
  static final overlayKey = GlobalKey(debugLabel: 'palmZoneOverlay');

  /// Android dp ≈ 1/160 hüvelyk (közelítés).
  static const double mmPerLogicalPx = 25.4 / 160;

  /// Legutóbbi érintések (mérettel és döntéssel) a beállító ablakhoz.
  static final recent = ListQueue<String>();

  /// Az érintési felület becsült mérete mm-ben.
  /// Androidon a Flutter ide a getToolMajor()-t teszi (a nagyobbik átmérő).
  static double contactMm(PointerEvent e) => e.radiusMajor * mmPerLogicalPx;

  static Rect? zoneRect() {
    if (!stows.palmZoneEnabled.value) return null;
    final ctx = overlayKey.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    final s = box.size;
    final a = box.localToGlobal(
      Offset(
        stows.palmZoneL.value / 1000 * s.width,
        stows.palmZoneT.value / 1000 * s.height,
      ),
    );
    final b = box.localToGlobal(
      Offset(
        stows.palmZoneR.value / 1000 * s.width,
        stows.palmZoneB.value / 1000 * s.height,
      ),
    );
    return Rect.fromPoints(a, b);
  }

  /// null = mehet; különben a kiszűrés oka.
  static String? rejectReason(PointerDownEvent e) {
    // Valódi aktív toll, egér, érintőpad: nem szűrjük.
    if (e.kind != PointerDeviceKind.touch &&
        e.kind != PointerDeviceKind.unknown) {
      return null;
    }
    final zone = zoneRect();
    if (zone != null && zone.contains(e.position)) return 'tenyérzóna';
    if (stows.palmSizeFilter.value &&
        contactMm(e) > stows.palmSizeThresholdMm.value) {
      return 'nagy felület';
    }
    return null;
  }

  /// Bekapcsolt tenyérvédelem (kéz ikon): zóna + egy-érintéses írás.
  static bool get active => stows.palmZoneEnabled.value;

  /// Az editor ezt nézi a vonás lezárásakor: ha igaz, a vonás tenyérnyom, eldobja.
  static bool discardPalmStroke = false;

  /// Menet közben a küszöb fölé nőtt (nem valódi tollas) érintés.
  static bool isGrownPalm(PointerEvent e) =>
      (e.kind == PointerDeviceKind.touch ||
          e.kind == PointerDeviceKind.unknown) &&
      stows.palmSizeFilter.value &&
      contactMm(e) > stows.palmSizeThresholdMm.value;

  static void note(String line) {
    recent.addFirst(line);
    while (recent.length > 10) {
      recent.removeLast();
    }
  }

  static bool isPalm(PointerDownEvent e) {
    final reason = rejectReason(e);
    final mm = contactMm(e).toStringAsFixed(1);
    note(reason == null ? '$mm mm → felvéve' : '$mm mm → kihagyva ($reason)');
    return reason != null;
  }
}

/// Egy felvett (nem tenyérnek ítélt) érintés adatai.
class _Tracked {
  _Tracked(this.downTime, this.start, this.mm, this.kind, this.device)
    : last = start;
  final Duration downTime;
  final Offset start;
  Offset last;
  final double mm;
  final PointerDeviceKind kind;
  final int device;
  double maxMoveMm = 0;
}

/// A vászon nagyító/pásztázó/rajzoló felismerője tenyérvédelemmel.
///
/// Bekapcsolt tenyérvédelemnél (kéz ikon):
///  - írás közben (ha a felvett érintés már mozdult) minden újabb érintés
///    kimarad — a tenyér nem csinál belőle nagyítást, nem törli a vonalat;
///  - ha az eddigi érintés csak nyugszik (tenyér ért le előbb), az új érintés
///    átveszi az írást, a nyugvó érintés nyoma eldobódik;
///  - két ujj együtt (kb. 0,25 mp-en belül, hasonló méret) továbbra is nagyít.
class PalmRejectingScaleGestureRecognizer extends ScaleGestureRecognizer {
  PalmRejectingScaleGestureRecognizer({super.debugOwner});

  static const _pinchWindow = Duration(milliseconds: 250);
  static const _movingMm = 4.0;

  final _palmPointers = <int>{};
  final _tracked = <int, _Tracked>{};

  void _skip(PointerDownEvent event, String reason) {
    _palmPointers.add(event.pointer);
    PalmFilter.note(
      '${PalmFilter.contactMm(event).toStringAsFixed(1)} mm → kihagyva ($reason)',
    );
  }

  /// Egy már felvett érintést leállít úgy, mintha felemelték volna;
  /// ha rajzolt, a nyomát az editor eldobja.
  void _dropTracked(int pointer, Duration timeStamp) {
    final t = _tracked.remove(pointer);
    if (t == null) return;
    PalmFilter.discardPalmStroke = true;
    try {
      super.handleEvent(
        PointerCancelEvent(
          pointer: pointer,
          timeStamp: timeStamp,
          position: t.last,
          kind: t.kind,
          device: t.device,
        ),
      );
    } finally {
      PalmFilter.discardPalmStroke = false;
    }
  }

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (PalmFilter.isPalm(event)) {
      _palmPointers.add(event.pointer);
      return false;
    }
    if (!super.isPointerAllowed(event)) return false;
    if (!PalmFilter.active || _tracked.isEmpty) return true;

    // Írás (vagy görgetés) közben: új érintés nem jöhet be.
    if (_tracked.values.any((t) => t.maxMoveMm >= _movingMm)) {
      _skip(event, 'írás közben');
      return false;
    }

    final firstDown = _tracked.values
        .map((t) => t.downTime)
        .reduce((a, b) => a < b ? a : b);
    if (event.timeStamp - firstDown <= _pinchWindow) {
      final newMm = PalmFilter.contactMm(event);
      final oldMm = _tracked.values.map((t) => t.mm).reduce(max);
      if (newMm > oldMm * 1.5 + 2) {
        // Az új jóval nagyobb: tenyér.
        _skip(event, 'nagyobb, mint a másik érintés');
        return false;
      }
      if (oldMm <= newMm * 1.5 + 2) {
        // Hasonló méret, szinte egyszerre: két ujj, nagyítás/görgetés.
        return true;
      }
      // Az új jóval kisebb (toll a tenyér után): a régi a tenyér, eldobjuk.
    }

    // Az eddigi érintés csak nyugszik: tenyér. Eldobjuk, az új kapja az írást.
    for (final pointer in _tracked.keys.toList()) {
      PalmFilter.note('nyugvó érintés eldobva, az új ír');
      _dropTracked(pointer, event.timeStamp);
    }
    return true;
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    _tracked[event.pointer] = _Tracked(
      event.timeStamp,
      event.position,
      PalmFilter.contactMm(event),
      event.kind,
      event.device,
    );
  }

  @override
  void handleEvent(PointerEvent event) {
    final t = _tracked[event.pointer];
    if (t != null) {
      if (event is PointerMoveEvent) {
        // Menet közben megnőtt érintés: tenyér, a nyomát eldobjuk.
        if (PalmFilter.active && PalmFilter.isGrownPalm(event)) {
          PalmFilter.note(
            '${PalmFilter.contactMm(event).toStringAsFixed(1)} mm → menet közben megnőtt, eldobva',
          );
          _dropTracked(event.pointer, event.timeStamp);
          return;
        }
        t.last = event.position;
        final moved =
            (event.position - t.start).distance * PalmFilter.mmPerLogicalPx;
        if (moved > t.maxMoveMm) t.maxMoveMm = moved;
      } else if (event is PointerUpEvent || event is PointerCancelEvent) {
        _tracked.remove(event.pointer);
      }
    }
    super.handleEvent(event);
  }

  @override
  void rejectGesture(int pointer) {
    _tracked.remove(pointer);
    super.rejectGesture(pointer);
  }

  @override
  void didStopTrackingLastPointer(int pointer) {
    _tracked.clear();
    super.didStopTrackingLastPointer(pointer);
  }

  @override
  void handleNonAllowedPointer(PointerDownEvent event) {
    // Tenyér: csendben kimarad. Az alapviselkedés az egész gesztust
    // elvetné, ami a folyamatban lévő tollvonalat is megszakítaná.
    if (_palmPointers.remove(event.pointer)) return;
    super.handleNonAllowedPointer(event);
  }
}

/// A tenyérzóna kirajzolása és a két fogantyú (mozgatás, méretezés).
/// Maga a zóna nem fogja meg az érintést; azt a felismerő szűri.
class PalmZoneOverlay extends StatelessWidget {
  const PalmZoneOverlay({super.key});

  static const _tabW = 96.0;
  static const _tabH = 36.0;
  static const _minW = 2 * _tabW + 16;
  static const _minH = 100.0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        stows.palmZoneEnabled,
        stows.palmZoneL,
        stows.palmZoneT,
        stows.palmZoneR,
        stows.palmZoneB,
      ]),
      builder: (context, _) => SizedBox.expand(
        key: PalmFilter.overlayKey,
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (!stows.palmZoneEnabled.value) return const SizedBox.shrink();
            final w = constraints.maxWidth;
            final h = constraints.maxHeight;
            final zone = Rect.fromLTRB(
              stows.palmZoneL.value / 1000 * w,
              stows.palmZoneT.value / 1000 * h,
              stows.palmZoneR.value / 1000 * w,
              stows.palmZoneB.value / 1000 * h,
            );
            const orange = Color(0xFFFF8C00);

            void save(Rect r) {
              stows.palmZoneL.value = (r.left / w * 1000).round();
              stows.palmZoneT.value = (r.top / h * 1000).round();
              stows.palmZoneR.value = (r.right / w * 1000).round();
              stows.palmZoneB.value = (r.bottom / h * 1000).round();
            }

            double clamp(double v, double lo, double hi) =>
                hi < lo ? lo : v.clamp(lo, hi);

            void move(Offset d) {
              final l = clamp(zone.left + d.dx, 0, w - zone.width);
              final t = clamp(zone.top + d.dy, _tabH, h - zone.height);
              save(Rect.fromLTWH(l, t, zone.width, zone.height));
            }

            void resize(Offset d) {
              final t = clamp(zone.top + d.dy, _tabH, zone.bottom - _minH);
              final r = clamp(zone.right + d.dx, zone.left + _minW, w);
              save(Rect.fromLTRB(zone.left, t, r, zone.bottom));
            }

            Widget tab(String label, void Function(Offset) onDrag) =>
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanUpdate: (d) => onDrag(d.delta),
                  child: Container(
                    width: _tabW,
                    height: _tabH,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: orange.withValues(alpha: 0.9),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                );

            return Stack(
              children: [
                Positioned.fromRect(
                  rect: zone,
                  child: IgnorePointer(
                    child: Container(
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: orange.withValues(alpha: 0.13),
                        border: Border.all(
                          color: orange.withValues(alpha: 0.7),
                          width: 2,
                        ),
                      ),
                      child: Text(
                        'Tenyérzóna',
                        style: TextStyle(
                          color: orange.withValues(alpha: 0.7),
                          fontSize: 16,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: zone.left,
                  top: zone.top - _tabH,
                  child: tab('✥ mozgat', move),
                ),
                Positioned(
                  left: zone.right - _tabW,
                  top: zone.top - _tabH,
                  child: tab('⤢ méret', resize),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Beállító ablak: zóna be/ki, nagy érintés szűrése és küszöbe,
/// valamint a legutóbbi érintések mérete (ebből látszik, hova kell a küszöb).
Future<void> showPalmSettings(BuildContext context) {
  return showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final thr = stows.palmSizeThresholdMm.value;
        return AlertDialog(
          title: const Text('Tenyérvédelem'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Tenyérzóna'),
                  value: stows.palmZoneEnabled.value,
                  onChanged: (v) =>
                      setState(() => stows.palmZoneEnabled.value = v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Nagy érintés (tenyér) kiszűrése'),
                  value: stows.palmSizeFilter.value,
                  onChanged: (v) =>
                      setState(() => stows.palmSizeFilter.value = v),
                ),
                Text('Küszöb: $thr mm (efölött tenyérnek számít)'),
                Slider(
                  min: 3,
                  max: 40,
                  divisions: 37,
                  value: thr.toDouble().clamp(3, 40),
                  onChanged: (v) => setState(
                    () => stows.palmSizeThresholdMm.value = v.round(),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    stows.palmZoneL.value = 400;
                    stows.palmZoneT.value = 550;
                    stows.palmZoneR.value = 1000;
                    stows.palmZoneB.value = 1000;
                  }),
                  child: const Text('Zóna alaphelyzetbe'),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Legutóbbi érintések (a küszöb a toll és a tenyér mérete közé kerüljön):',
                ),
                const SizedBox(height: 4),
                if (PalmFilter.recent.isEmpty)
                  const Text('– még nincs –')
                else
                  for (final line in PalmFilter.recent) Text(line),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Kész'),
            ),
          ],
        );
      },
    ),
  );
}
