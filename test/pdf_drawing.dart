// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT).
// crates/openecraft-core/src/render/tests.rs and
// crates/openecraft-pdf/src/pdf/tests.rs. See THIRD_PARTY_NOTICES.md.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';

typedef _Destination = ({int page, double x, double y});
typedef _Link = ({int page, String target, Rect rect});

class PdfDrawing {
  PdfDrawing(List<int> bytes) {
    final raw = latin1.decode(bytes);
    objects = {
      for (final m in RegExp(
        r'(\d+) 0 obj\s*([\s\S]*?)\s*endobj',
      ).allMatches(raw))
        int.parse(m[1]!): m[2]!,
    };
    pages.addAll(
      objects.entries
          .where((e) => RegExp(r'/Type\s*/Page\b').hasMatch(e.value))
          .map((e) => e.key),
    );
    for (final m in RegExp(
      r'\(ecad:([^)]*)\)\s*<<\s*/D\[(\d+) 0 R\s*/XYZ\s+([\d.-]+)\s+([\d.-]+)\s+null\]\s*>>',
    ).allMatches(raw)) {
      destinations[m[1]!] = (
        page: pages.indexOf(int.parse(m[2]!)),
        x: double.parse(m[3]!),
        y: double.parse(m[4]!),
      );
    }
    for (final object in objects.entries.where(
      (e) => RegExp(r'/Subtype\s*/Link\b').hasMatch(e.value),
    )) {
      final value = object.value;
      expect(value, contains('/S/GoTo'));
      expect(value, contains('/Border[0 0 0]'));
      final page = pages.indexOf(
        int.parse(RegExp(r'/P\s*(\d+) 0 R').firstMatch(value)![1]!),
      );
      expect(page, isNonNegative);
      expect(
        objects[pages[page]],
        contains(RegExp('/Annots\\[[^\\]]*\\b${object.key} 0 R')),
      );
      final target = RegExp(r'/D\(ecad:([^)]*)\)').firstMatch(value)![1]!;
      expect(destinations, contains(target));
      expect(destinations[target]!.page, isNonNegative);
      final coords =
          RegExp(r'/Rect\[([^\]]+)\]')
              .firstMatch(value)![1]!
              .split(RegExp(r'\s+'))
              .map(double.parse)
              .toList();
      final rect = Rect.fromLTRB(coords[0], coords[1], coords[2], coords[3]);
      expect(rect.isEmpty, isFalse);
      links.add((page: page, target: target, rect: rect));
    }
  }
  late final Map<int, String> objects;
  final pages = <int>[];
  final destinations = <String, _Destination>{};
  final links = <_Link>[];

  String _stream(int id) {
    final object = objects[id]!;
    final start = object.indexOf('stream\n') + 7;
    final size = int.parse(RegExp(r'/Length\s*(\d+)').firstMatch(object)![1]!);
    final bytes = object.substring(start, start + size);
    return object.startsWith('<</') &&
            object.substring(0, start).contains('/FlateDecode')
        ? latin1.decode(zlib.decode(latin1.encode(bytes)))
        : bytes;
  }

  String _image(int id) {
    final dictionary = objects[id]!.split('stream').first;
    final shape =
        RegExp(
          r'/(Width|Height|ColorSpace|BitsPerComponent)\s*/?\w+',
        ).allMatches(dictionary).map((m) => m[0]).join();
    final mask = RegExp(r'/SMask\s*(\d+) 0 R').firstMatch(dictionary);
    final alpha = mask == null ? '' : _image(int.parse(mask[1]!));
    return '$shape(${base64.encode(latin1.encode(_stream(id)))})$alpha';
  }

  // Subset glyph numbers depend on the order in which earlier pages use the fonts.
  late final _fonts = {
    for (final entry in objects.entries)
      if (RegExp(r'/ToUnicode\s*(\d+) 0 R').firstMatch(entry.value)
          case final ref?)
        'F${entry.key}': (
          name: RegExp(r'/BaseFont/([^\s/]+)').firstMatch(entry.value)![1]!,
          glyphs: {
            for (final m in RegExp(
              r'<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>',
            ).allMatches(_stream(int.parse(ref[1]!)).split('beginbfchar').last))
              m[1]!.toLowerCase(): m[2]!,
          },
        ),
  };

  List<Object?> page(int index) {
    final page = objects[pages[index]]!;
    final stream = _stream(
      int.parse(RegExp(r'/Contents\s*(\d+) 0 R').firstMatch(page)![1]!),
    );
    var font = '';
    final drawing = stream.replaceAllMapped(
      RegExp(
        r'/(F\d+)\s|<([0-9a-fA-F]+)>|/(\w+) Do|/ActualText\s*<[\da-fA-F]+>',
      ),
      (match) {
        if (match[1] case final key?) {
          font = key;
          return '/${_fonts[key]!.name} ';
        }
        if (match[3] case final name?) {
          final image = int.parse(
            RegExp('/$name\\s+(\\d+) 0 R').firstMatch(page)![1]!,
          );
          return _image(image);
        }
        if (match[2] == null) return match[0]!;
        final codes = match[2]!.toLowerCase();
        expect(codes.length % 4, 0);
        final chars = [
          for (var i = 0; i < codes.length; i += 4)
            _fonts[font]!.glyphs[codes.substring(i, i + 4)]!,
        ];
        return '<${chars.join(" ")}>';
      },
    );
    return [
      RegExp(r'/MediaBox\[([^\]]+)\]').firstMatch(page)![1]!,
      drawing,
      for (final link in links.where((l) => l.page == index))
        (link.target, link.rect),
      for (final MapEntry(:key, :value) in destinations.entries)
        if (value.page == index) (key, value.x, value.y),
    ];
  }
}
