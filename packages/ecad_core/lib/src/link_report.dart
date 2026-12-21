// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'link_index.dart';
import 'model.dart';
import 'physical_connections.dart';
import 'potentials.dart';
import 'resolver.dart';

final class LinkReport {
  LinkReport(EcadProject project)
    : links = LinkIndex(project),
      checks = ContactChecks(project);
  final LinkIndex links;
  final ContactChecks checks;

  Iterable<Map<String, Object>> bridges({String? stripId}) sync* {
    for (final chain in links.chains) {
      if (stripId != null && chain.stripId != stripId) continue;
      for (final (i, bridge) in chain.bridges.indexed) {
        Map<String, Object> end(BridgeEnd e) => {
          ...e.toJson(),
          'designation': links.address(e),
        };
        final id = bridge.a.terminalId;
        yield {
          'stripId': chain.stripId,
          'chain': chain.number,
          'position': i + 1,
          'kind': bridge.kind.name,
          'a': end(chain.ends[i]),
          'b': end(chain.ends[i + 1]),
          'protective': checks.protective(id),
          if (checks.potentials
                  .atTerminal(id)
                  ?.printedName(links.resolver.addresses)
              case final name?)
            'potential': name,
        };
      }
    }
  }

  late final _ends = _wireEnds();
  Map<String, int> _wireEnds() {
    final project = links.project;
    final ends = <String, int>{};
    final nodes = ConnectivityIndex.build(project).portNodes;
    for (final sheet in project.pages.where(project.analyses)) {
      for (final path in PhysicalConnections(sheet).connections) {
        for (final end in [path.from, path.to]) {
          final id = nodes[end]?.terminalId;
          if (id != null) ends.update(id, (n) => n + 1, ifAbsent: () => 1);
        }
      }
    }
    return ends;
  }

  int wireEnds(String terminalId) => _ends[terminalId] ?? 0;

  Iterable<Map<String, Object>> pins({String? componentId}) sync* {
    for (final c in links.connectors.values) {
      if (componentId != null && componentId != c.id) continue;
      final other = links.counterpart(c.id);
      final uses = links.resolver.functionsOf(c.id);
      final label = links.resolver.fullDesignation(c.component);
      for (final (i, pin) in c.pins.indexed) {
        final id = pin.terminal.id;
        final name = pin.terminal.designation;
        final mate = other?.pin(name);
        yield {
          'componentId': c.id,
          'designation': label,
          'kind': c.kind.name,
          'functionId': pin.function.id,
          'terminalId': id,
          'pin': name,
          'address': links.resolver.addresses.terminal(id),
          'position': i + 1,
          'wiringOccurrences': uses[i].wiringOccurrences,
          'referenceOccurrences': uses[i].referenceOccurrences,
          'wireEnds': wireEnds(id),
          'protective': checks.protective(id),
          if (other != null) 'counterpartId': other.id,
          if (mate != null) 'counterpartTerminalId': mate.terminal.id,
          if (checks.potentials
                  .atTerminal(id)
                  ?.printedName(links.resolver.addresses)
              case final value?)
            'potential': value,
        };
      }
    }
  }
}
