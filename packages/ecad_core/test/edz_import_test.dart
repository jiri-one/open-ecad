// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ecad_core/edz_import.dart';
import 'package:test/test.dart';

Matcher failsWith(String code) =>
    throwsA(isA<EdzImportException>().having((e) => e.code, 'code', code));

void main() {
  late Directory temp;
  late File input;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('oecad-import-');
    input = File.fromUri(temp.uri.resolve('syntetický vzorek.edz'));
  });
  tearDown(() => temp.delete(recursive: true));

  test('missing executable disables only the import', () async {
    final service = EdzImporter(
      executable: File.fromUri(temp.uri.resolve('absent')),
    );
    await expectLater(service.read(input), failsWith('unavailable'));
  });

  Future<EdzImporter> fake(String command) async {
    final tool = File.fromUri(temp.uri.resolve('converter'));
    await tool.writeAsString('#!/bin/sh\n$command\n');
    await Process.run('chmod', ['+x', tool.path]);
    return EdzImporter(
      executable: tool,
      timeout: const Duration(milliseconds: 500),
    );
  }

  group('process failures', () {
    test('stops a stalled converter', () async {
      final service = await fake('exec sleep 10');
      await expectLater(service.read(input), failsWith('timeout'));
    });
    for (final (command, code) in [
      ('exit 42', 'process_failed'),
      ('echo broken', 'invalid_response'),
      ('''echo '{"version": 1}' ''', 'invalid_response'),
      ('''echo '{"version": 2}' ''', 'unsupported_version'),
    ]) {
      test('maps $command to $code', () async {
        final service = await fake(command);
        await expectLater(service.read(input), failsWith(code));
      });
    }
  }, skip: Platform.isWindows ? 'Requires a POSIX shell.' : false);

  const service = EdzImporter();
  group(
    'oecad-import',
    () {
      test('passes paths literally and decodes the versioned package', () async {
        await input.writeAsBytes(
          _zip({
            'manifest.xml':
                '<manifest><package type="part" key="Demo">'
                '<item type="picture" locator="sample.png"/>'
                '<item type="macro" locator="test.ema"/></package></manifest>',
            'items/partxml/part.xml':
                '<partsmanagement><part P_ARTICLE_PARTNR="Demo" P_ARTICLE_WIDTH="4,2" '
                'P_ARTICLE_DESCR1="cs_CZ@Tlačítko;en_US@Button;">'
                '<functiontemplate connectionDesignation="7"/></part></partsmanagement>',
            'items/picture/sample.png': 'abc',
            'items/macro/test.ema':
                '<TestPxfRoot Type="WindowMacro" Name="Test">'
                '<MacroVariant MacroFuncType="1" VariantId="2" ReferencePoint="1/2">'
                '<O31 A532="2/3"/><O32 A556="1/0"/><O30 A511="text"/>'
                '<O17 A1261="SPECIAL" A1262="17" A1263="0" A185="7">'
                '<S61x183 A1061="1"><S16x1062/></S61x183>'
                '<S53x5 A771="20036" A501="1/2"/></O17>'
                '<O17 A1261="IEC_symbol" A1381="300" A185="8">'
                '<S61x183 A1061="1"/><S53x5 A771="20038" A501="1/2"/></O17>'
                '<O17 A185="7"/></MacroVariant></TestPxfRoot>',
          }),
        );
        final package = await service.read(input);
        expect(package.version, 1);
        final part = package.parts.single;
        expect(part.descriptions['cs-CZ'], 'Tlačítko');
        expect(part.widthMm, 4.2);
        expect(part.connections.single.name, '7');
        expect(part.pictures.single, package.pictures.single.path);
        expect(package.pictures.single.bytes, utf8.encode('abc'));
        expect(part.macros.single, package.macros.single.path);
        final variant = package.macros.single.variants.single;
        expect(variant.unresolved, 1);
        final objects = variant.primitives;
        expect(objects, hasLength(5));
        expect((objects[0] as EdzLine).to, (x: 1.0, y: -1.0));
        expect((objects[1] as EdzArc).axisY, (x: 0.0, y: -1.0));
        expect((objects[2] as EdzText).text, 'text');
        expect((objects[3] as EdzPin).name, '7');
        expect((objects[3] as EdzPin).labelSide, EdzLabelSide.above);
        expect((objects[4] as EdzPin).name, '8');
        expect((objects[4] as EdzPin).labelSide, isNull);
      });
      test('forwards stable converter errors', () async {
        await expectLater(service.read(input), failsWith('input_io'));
        await input.writeAsString('invalid');
        await expectLater(service.read(input), failsWith('invalid_archive'));
      });
    },
    skip:
        EdzImporter.findExecutable() == null
            ? 'Build oecad-import in native/import to run process tests.'
            : false,
  );
}

Uint8List _zip(Map<String, String> entries) {
  final output = BytesBuilder();
  final directory = BytesBuilder();
  Uint8List u16(int value) =>
      (ByteData(2)..setUint16(0, value, Endian.little)).buffer.asUint8List();
  Uint8List u32(int value) =>
      (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();

  for (final entry in entries.entries) {
    final name = utf8.encode(entry.key);
    final data = utf8.encode(entry.value);
    // Gzip stores the CRC-32 immediately before the final four-byte length.
    final gz = gzip.encode(data);
    final header = <int>[
      ...u16(20),
      ...u16(0),
      ...u16(0),
      ...u32(0),
      ...gz.sublist(gz.length - 8, gz.length - 4),
      ...u32(data.length),
      ...u32(data.length),
      ...u16(name.length),
      ...u16(0),
    ];
    directory.add([
      ...u32(0x02014b50),
      ...u16(20),
      ...header,
      ...Uint8List(10),
      ...u32(output.length),
      ...name,
    ]);
    output.add([...u32(0x04034b50), ...header, ...name, ...data]);
  }
  final start = output.length;
  output.add(directory.toBytes());
  output.add([
    ...u32(0x06054b50),
    ...u32(0),
    ...u16(entries.length),
    ...u16(entries.length),
    ...u32(directory.length),
    ...u32(start),
    ...u16(0),
  ]);
  return output.takeBytes();
}
