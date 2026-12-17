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

  static bool isPalm(PointerDownEvent e) {
    final reason = rejectReason(e);
    final mm = contactMm(e).toStringAsFixed(1);
    recent.addFirst(
      reason == null ? '$mm mm → ír' : '$mm mm → kihagyva ($reason)',
    );
    while (recent.length > 8) {
      recent.removeLast();
    }
    return reason != null;
  }
}

/// A vászon nagyító/pásztázó/rajzoló felismerője, ami a tenyeret nem veszi fel.
class PalmRejectingScaleGestureRecognizer extends ScaleGestureRecognizer {
  PalmRejectingScaleGestureRecognizer({super.debugOwner});

  final _palmPointers = <int>{};

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (PalmFilter.isPalm(event)) {
      _palmPointers.add(event.pointer);
      return false;
    }
    return super.isPointerAllowed(event);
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
