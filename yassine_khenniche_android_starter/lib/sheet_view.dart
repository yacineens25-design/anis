import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart' as zip;
import 'package:flutter/material.dart';
import 'package:xml/xml.dart' as x;

const _maxRows = 500, _maxCols = 60;

Iterable<x.XmlElement> _all(x.XmlNode? n, String name) =>
    n?.descendants.whereType<x.XmlElement>().where((e) => e.name.local == name) ??
    const [];
x.XmlElement? _one(x.XmlNode? n, String name) => _all(n, name).firstOrNull;
int _int(x.XmlElement? e, String name) =>
    int.tryParse(e?.getAttribute(name) ?? '') ?? 0;

// "B3" -> row 2, column 1.
(int, int) _place(String ref) {
  var c = 0, i = 0;
  while (i < ref.length && ref.codeUnitAt(i) >= 65) {
    c = c * 26 + ref.codeUnitAt(i++) - 64;
  }
  return (int.parse(ref.substring(i)) - 1, c - 1);
}

class _Cell {
  _Cell(this.rect, this.text, this.number, this.style);
  final Rect rect;
  final String text;
  final bool number;
  final int style;
}

class _Sheet {
  _Sheet(this.name, this.cells, this.size, this.rtl);
  final String name;
  final List<_Cell> cells;
  final Size size;
  final bool rtl;
}

class _Book {
  final List<_Sheet> sheets = [];
  List<x.XmlElement> xfs = [], fonts = [], fills = [], borders = [];
  final Map<int, String> formats = {};
  List<Color> theme = [];

  Color? color(x.XmlElement? e) {
    if (e == null) return null;
    Color? base;
    final rgb = e.getAttribute('rgb');
    final t = int.tryParse(e.getAttribute('theme') ?? '');
    final index = int.tryParse(e.getAttribute('indexed') ?? '');
    if (rgb != null) {
      base = Color(0xFF000000 |
          int.parse(rgb.substring(rgb.length - 6), radix: 16));
    } else if (t != null && t < theme.length) {
      base = theme[t];
    } else if (index != null) {
      const basic = [0xFF000000, 0xFFFFFFFF, 0xFFFF0000, 0xFF00FF00,
        0xFF0000FF, 0xFFFFFF00, 0xFFFF00FF, 0xFF00FFFF];
      if (index >= 8 && index < 16) base = Color(basic[index - 8]);
      if (index == 22) base = const Color(0xFFC0C0C0);
    }
    final tint = double.tryParse(e.getAttribute('tint') ?? '') ?? 0;
    if (base == null || tint == 0) return base;
    return Color.lerp(base, tint > 0 ? Colors.white : Colors.black, tint.abs());
  }

  // Common number formats: percent, fixed decimals and dates.
  String show(String raw, int style) {
    final value = double.tryParse(raw);
    if (value == null) return raw;
    final id = style < xfs.length ? _int(xfs[style], 'numFmtId') : 0;
    final format = formats[id] ??
        const {1: '0', 2: '0.00', 9: '0%', 10: '0.00%'}[id] ?? '';
    final plain = format.replaceAll(RegExp(r'"[^"]*"|\[[^\]]*\]'), '');
    if ((id >= 14 && id <= 17) || id == 22 || RegExp('[yd]').hasMatch(plain)) {
      final d = DateTime.utc(1899, 12, 30).add(Duration(days: value.floor()));
      return '${d.day}/${d.month}/${d.year}';
    }
    final decimals = RegExp(r'\.(0+)').firstMatch(plain)?[1]?.length;
    if (plain.contains('%')) {
      return '${(value * 100).toStringAsFixed(decimals ?? 0)}%';
    }
    if (decimals != null) return value.toStringAsFixed(decimals);
    if (plain.startsWith('0')) return value.toStringAsFixed(0);
    if (value == value.roundToDouble()) return value.toStringAsFixed(0);
    return double.parse(value.toStringAsFixed(10)).toString();
  }
}

Future<_Book> _read(File file) async {
  final archive = zip.ZipDecoder().decodeBytes(await file.readAsBytes());
  x.XmlDocument? doc(String path) {
    final found = archive.findFile(path);
    return found == null
        ? null
        : x.XmlDocument.parse(utf8.decode(found.content as List<int>));
  }

  final book = _Book();
  final styles = doc('xl/styles.xml');
  List<x.XmlElement> list(String name) =>
      _one(styles, name)?.childElements.toList() ?? [];
  book.xfs = list('cellXfs');
  book.fonts = list('fonts');
  book.fills = list('fills');
  book.borders = list('borders');
  for (final f in _all(styles, 'numFmt')) {
    book.formats[_int(f, 'numFmtId')] = f.getAttribute('formatCode') ?? '';
  }
  final scheme = _one(doc('xl/theme/theme1.xml'), 'clrScheme');
  final colors = [
    for (final e in scheme?.childElements ?? <x.XmlElement>[])
      Color(0xFF000000 |
          int.parse(
              e.childElements.first.getAttribute('lastClr') ??
                  e.childElements.first.getAttribute('val')!,
              radix: 16))
  ];
  // Excel swaps the first two pairs: light, dark, light, dark.
  if (colors.length >= 4) {
    book.theme = [colors[1], colors[0], colors[3], colors[2], ...colors.skip(4)];
  }
  final shared = [
    for (final si in _all(doc('xl/sharedStrings.xml'), 'si'))
      _all(si, 't')
          .where((t) => t.parentElement?.name.local != 'rPh')
          .map((t) => t.innerText)
          .join()
  ];
  final rels = doc('xl/_rels/workbook.xml.rels');
  for (final sheet in _all(doc('xl/workbook.xml'), 'sheet')) {
    if (sheet.getAttribute('state') == 'hidden') continue;
    final id = sheet.attributes.firstWhere((a) => a.name.local == 'id').value;
    final target = _all(rels, 'Relationship')
        .firstWhere((e) => e.getAttribute('Id') == id)
        .getAttribute('Target')!;
    final xml =
        doc(target.startsWith('/') ? target.substring(1) : 'xl/$target');
    if (xml == null) continue;

    final format = _one(xml, 'sheetFormatPr');
    final baseHeight =
        double.tryParse(format?.getAttribute('defaultRowHeight') ?? '') ?? 15;
    final baseWidth =
        double.tryParse(format?.getAttribute('defaultColWidth') ?? '') ?? 8.43;
    final heights = <int, double>{};
    final values = <(int, int), (String, bool, int)>{};
    var lastRow = 0, lastCol = 0;
    for (final row in _all(xml, 'row')) {
      final r = _int(row, 'r') - 1;
      if (r >= _maxRows) break;
      final h = double.tryParse(row.getAttribute('ht') ?? '');
      if (row.getAttribute('hidden') == '1') {
        heights[r] = 0;
      } else if (h != null) {
        heights[r] = h * 4 / 3;
      }
      for (final c in row.childElements.where((e) => e.name.local == 'c')) {
        final (_, col) = _place(c.getAttribute('r')!);
        if (col >= _maxCols) continue;
        final type = c.getAttribute('t');
        final v = _one(c, 'v')?.innerText ?? '';
        final style = _int(c, 's');
        var text = v;
        var number = false;
        if (type == 's') {
          text = shared[int.parse(v)];
        } else if (type == 'inlineStr') {
          text = _all(c, 't').map((t) => t.innerText).join();
        } else if (type == null && v.isNotEmpty) {
          text = book.show(v, style);
          number = true;
        }
        values[(r, col)] = (text, number, style);
        if (r > lastRow) lastRow = r;
        if (col > lastCol) lastCol = col;
      }
    }
    final spans = <(int, int), (int, int)>{};
    final covered = <(int, int)>{};
    for (final m in _all(xml, 'mergeCell')) {
      final parts = m.getAttribute('ref')!.split(':');
      final (r1, c1) = _place(parts.first);
      var (r2, c2) = _place(parts.last);
      if (r1 >= _maxRows || c1 >= _maxCols) continue;
      r2 = r2.clamp(r1, _maxRows - 1);
      c2 = c2.clamp(c1, _maxCols - 1);
      spans[(r1, c1)] = (r2, c2);
      for (var r = r1; r <= r2; r++) {
        for (var c = c1; c <= c2; c++) {
          if (r != r1 || c != c1) covered.add((r, c));
        }
      }
      if (r2 > lastRow) lastRow = r2;
      if (c2 > lastCol) lastCol = c2;
    }
    final widths = List<double>.filled(lastCol + 1, baseWidth * 7 + 5);
    for (final col in _all(xml, 'col')) {
      final w = double.tryParse(col.getAttribute('width') ?? '') ?? baseWidth;
      for (var c = _int(col, 'min') - 1;
          c < _int(col, 'max') && c <= lastCol;
          c++) {
        widths[c] = col.getAttribute('hidden') == '1' ? 0 : w * 7 + 5;
      }
    }
    final lefts = [0.0];
    for (final w in widths) {
      lefts.add(lefts.last + w);
    }
    final tops = [0.0];
    for (var r = 0; r <= lastRow; r++) {
      tops.add(tops.last + (heights[r] ?? baseHeight * 4 / 3));
    }
    final flag = _one(xml, 'sheetView')?.getAttribute('rightToLeft');
    final words = values.values.where((v) => !v.$2 && v.$1.isNotEmpty);
    final rtl = flag != null
        ? flag == '1' || flag == 'true'
        : words.where((v) => RegExp('[\u0600-\u06FF]').hasMatch(v.$1)).length *
                2 >
            words.length;
    final cells = <_Cell>[];
    for (var r = 0; r <= lastRow; r++) {
      for (var c = 0; c <= lastCol; c++) {
        if (covered.contains((r, c))) continue;
        final (r2, c2) = spans[(r, c)] ?? (r, c);
        final (text, number, style) = values[(r, c)] ?? ('', false, 0);
        final width = lefts[c2 + 1] - lefts[c];
        final height = tops[r2 + 1] - tops[r];
        if (width == 0 || height == 0) continue;
        cells.add(_Cell(Rect.fromLTWH(lefts[c], tops[r], width, height), text,
            number, style));
      }
    }
    book.sheets.add(_Sheet(sheet.getAttribute('name') ?? '', cells,
        Size(lefts.last, tops.last), rtl));
  }
  return book;
}

// Read-only view of an Excel file with its colours, borders and merges.
class SheetScreen extends StatefulWidget {
  const SheetScreen({super.key, required this.file});
  final File file;
  @override
  State<SheetScreen> createState() => _SheetScreenState();
}

class _SheetScreenState extends State<SheetScreen> {
  late final Future<_Book> book = _read(widget.file);
  final zoom = TransformationController();
  int current = 0;
  int? placed;
  final Set<int> flipped = {};

  @override
  void dispose() {
    zoom.dispose();
    super.dispose();
  }

  Widget cell(_Book b, _Cell c, bool rtl, double total) {
    final xf = c.style < b.xfs.length ? b.xfs[c.style] : null;
    x.XmlElement? pick(List<x.XmlElement> list, String id) {
      final i = _int(xf, id);
      return i < list.length ? list[i] : null;
    }

    final font = pick(b.fonts, 'fontId');
    final fill = _one(pick(b.fills, 'fillId'), 'patternFill');
    final border = pick(b.borders, 'borderId');
    final align = _one(xf, 'alignment');
    BorderSide side(String name) {
      final e = _one(border, name);
      final kind = e?.getAttribute('style');
      if (kind == null) {
        return const BorderSide(color: Color(0xFFD4D4D4), width: 0.5);
      }
      return BorderSide(
          color: b.color(_one(e, 'color')) ?? Colors.black,
          width: kind == 'thick' || kind == 'double'
              ? 2.5
              : kind.startsWith('medium') ? 1.8 : 1);
    }

    final horizontal = align?.getAttribute('horizontal');
    final vertical = align?.getAttribute('vertical');
    final wrap = align?.getAttribute('wrapText') == '1';
    final arabic = RegExp('[\u0600-\u06FF]').hasMatch(c.text);
    final ax = horizontal == 'center' || horizontal == 'centerContinuous'
        ? 0.0
        : horizontal == 'right'
            ? (rtl ? -1.0 : 1.0)
            : horizontal == 'left'
                ? (rtl ? 1.0 : -1.0)
                : c.number
                    ? 1.0
                    : (arabic || rtl ? 1.0 : -1.0);
    final ay = vertical == 'center' ? 0.0 : vertical == 'top' ? -1.0 : 1.0;
    final size = double.tryParse(
            _one(font, 'sz')?.getAttribute('val') ?? '') ?? 11;
    return Positioned.fromRect(
      rect: rtl
          ? Rect.fromLTWH(total - c.rect.right, c.rect.top, c.rect.width,
              c.rect.height)
          : c.rect,
      child: Container(
        alignment: Alignment(ax, ay),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: fill?.getAttribute('patternType') == 'solid'
              ? b.color(_one(fill, 'fgColor'))
              : null,
          border: Border(
            top: side('top'),
            bottom: side('bottom'),
            left: side(rtl ? 'right' : 'left'),
            right: side(rtl ? 'left' : 'right'),
          ),
        ),
        child: Text(
          c.text,
          softWrap: wrap,
          overflow: TextOverflow.clip,
          textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
          style: TextStyle(
            fontSize: size * 4 / 3,
            height: 1.1,
            color: b.color(_one(font, 'color')) ?? Colors.black,
            fontWeight: _one(font, 'b') != null ? FontWeight.bold : null,
            fontStyle: _one(font, 'i') != null ? FontStyle.italic : null,
            decoration:
                _one(font, 'u') != null ? TextDecoration.underline : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(widget.file.uri.pathSegments.last),
          actions: [
            IconButton(
              icon: const Icon(Icons.swap_horiz),
              tooltip: 'عكس اتجاه الجدول',
              onPressed: () => setState(() {
                if (!flipped.remove(current)) flipped.add(current);
                placed = null;
              }),
            ),
          ]),
      body: FutureBuilder<_Book>(
        future: book,
        builder: (context, result) {
          if (result.hasError) {
            return Center(child: Text('تعذرت قراءة الملف:\n${result.error}'));
          }
          final b = result.data;
          if (b == null) {
            return const Center(child: CircularProgressIndicator());
          }
          if (b.sheets.isEmpty) return const Center(child: Text('ملف فارغ'));
          final sheet = b.sheets[current];
          final rtl = sheet.rtl != flipped.contains(current);
          return Column(children: [
            Expanded(
              child: ColoredBox(
                color: Colors.white,
                child: LayoutBuilder(builder: (context, view) {
                  // A right-to-left sheet starts at its right edge.
                  if (placed != current) {
                    placed = current;
                    // First view: the whole width of the table fits the screen.
                    final k = (view.maxWidth / sheet.size.width).clamp(0.05, 1.0);
                    final free = view.maxWidth - sheet.size.width * k;
                    zoom.value = Matrix4.identity()
                      ..translate(rtl ? free : 0.0)
                      ..scale(k);
                  }
                  return InteractiveViewer(
                    transformationController: zoom,
                    constrained: false,
                    boundaryMargin: const EdgeInsets.all(200),
                    minScale: 0.05,
                    maxScale: 4,
                    child: SizedBox.fromSize(
                      size: sheet.size,
                      child: Stack(children: [
                        for (final c in sheet.cells)
                          cell(b, c, rtl, sheet.size.width),
                      ]),
                    ),
                  );
                }),
              ),
            ),
            if (b.sheets.length > 1)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (var i = 0; i < b.sheets.length; i++)
                    Padding(
                      padding: const EdgeInsets.all(4),
                      child: ChoiceChip(
                        label: Text(b.sheets[i].name),
                        selected: i == current,
                        onSelected: (_) => setState(() => current = i),
                      ),
                    ),
                ]),
              ),
          ]);
        },
      ),
    );
  }
}
