import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:perfect_freehand/perfect_freehand.dart';
import 'package:saber/components/canvas/_stroke.dart';
import 'package:saber/data/poszol_ocr.dart';
import 'package:sbn/has_size.dart';
import 'package:sbn/tool_id.dart';

Stroke _s(List<Offset> pts, [ToolId tool = ToolId.fountainPen]) {
  final s = Stroke(
    color: Colors.black,
    pressureEnabled: false,
    options: StrokeOptions(),
    pageIndex: 0,
    page: HasSize(const Size(1000, 1400)),
    toolId: tool,
  );
  for (final p in pts) s.addPoint(p);
  return s;
}

/// a "letter": a zigzag 30 wide, [h] tall, starting at (x, y)
Stroke _letter(double x, double y, [double h = 40]) =>
    _s([for (var i = 0; i <= 6; i++) Offset(x + i * 5, y + (i.isEven ? 0 : h))]);

void main() {
  test('two lines of letters with accents above them form two lines, in writing order', () {
    final a1 = _letter(100, 100), a2 = _letter(140, 102), a3 = _letter(180, 98);
    final acc = _s([const Offset(150, 80), const Offset(156, 74)]); // an accent above line 1
    final b1 = _letter(100, 200), b2 = _letter(140, 203);
    final dot = _s([const Offset(145, 182), const Offset(146, 183)]); // a dot above line 2
    final hl = _s([const Offset(90, 120), const Offset(300, 120)], ToolId.highlighter);
    final lines = PoszolOcr.groupLines([a1, a2, acc, a3, b1, b2, dot, hl]);
    expect(lines.length, 2);
    expect(lines[0].map((i) => i.$1).toList(), [a1, a2, acc, a3]);
    expect(lines[1].map((i) => i.$1).toList(), [b1, b2, dot]);
  });

  test('a lone accent between two lines goes to the line below', () {
    final a = _letter(100, 100), b = _letter(100, 200);
    final acc = _s([const Offset(110, 170), const Offset(114, 166)]);
    final lines = PoszolOcr.groupLines([a, b, acc]);
    expect(lines[1].map((i) => i.$1), contains(acc));
  });

  test('accents and case do not matter in search', () {
    expect(PoszolOcr.fold('Folyó ŐSZI Ütő'), 'folyo oszi uto');
  });
}
