// SPDX-License-Identifier: GPL-3.0-or-later
import 'dart:math';

import 'package:ecad_core/ecad_core.dart';

EcadProject wiredExample() => DemoProject.create(
  language: 'en',
).copyWith(continuationFormat: '{ref} {device}:{pin}');

Iterable<List<EcadCommand>> localPrintEdits(
  EcadProject project,
  Random random,
) sync* {
  final remote = project.pages[1];
  final marker = remote.continuations.single;
  final wire = remote.wires.single;
  yield JunctionPlacement(
    project,
    remote.id,
    const ConnectionCorner(
      id: 'tap',
      position: Vec2(300, 190),
      kind: JunctionKind.tee,
      orientation: CornerOrientation.topRight,
    ),
  ).choices();
  for (var i = 0; i < 3; i++) {
    final id = 'alternate_$i';
    final position = Vec2(
      410 + random.nextInt(8) * 20,
      370 + random.nextInt(4) * 20,
    );
    yield [
      AddDevice(
        remote.id,
        remote.devices.last.copyWith(id: id, position: position),
      ),
      SetPreferredOccurrence(remote.id, id),
    ];
    yield [
      DeleteContinuationMarker(remote.id, marker.id),
      AddContinuationMarker(
        remote.id,
        marker.copyWith(id: id, position: position),
      ),
    ];
    yield [
      DeleteWire(remote.id, wire.id),
      AddWire(
        remote.id,
        Wire(
          id: id,
          from: wire.from,
          to: const TerminalRef(deviceId: 'dev_contact', portId: 'out'),
        ),
      ),
    ];
    yield [
      SetPreferredOccurrence(remote.id, remote.devices.last.id),
      MoveDevices(remote.id, {remote.devices.last.id: position}),
    ];
    yield [
      UpdateDevice(
        remote.id,
        remote.devices.last.copyWith(showReferences: false),
      ),
    ];
    yield [
      DeleteDevices(remote.id, {remote.devices.last.id}),
    ];
    yield [
      MoveDevices(remote.id, {remote.devices.first.id: position}),
    ];
    yield [SetMainFunction(remote.id, remote.devices[i % 2].id)];
  }
}
