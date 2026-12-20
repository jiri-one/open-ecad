// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart' show PortSide, SymbolTransform;
import 'package:ecad_core/terminal_symbol_geometry.dart';
import 'package:material_ui/material_ui.dart';

import '../editor/terminal_symbol_painter.dart';

Future<Set<PortSide>?> showTerminalSymbolDialog(
  BuildContext context, {
  Set<PortSide> initialSides = const {PortSide.top, PortSide.bottom},
  int quarterTurns = 0,
  bool mirrored = false,
  double radius = TerminalSymbolGeometry.defaultRadius,
  double portDistance = TerminalSymbolGeometry.defaultPortDistance,
  String? title,
  Widget? stripSelector,
}) => showDialog<Set<PortSide>>(
  context: context,
  builder:
      (context) => TerminalSymbolDialog(
        initialSides: initialSides,
        quarterTurns: quarterTurns,
        mirrored: mirrored,
        radius: radius,
        portDistance: portDistance,
        title: title,
        stripSelector: stripSelector,
      ),
);

class TerminalSymbolDialog extends StatefulWidget {
  const TerminalSymbolDialog({
    super.key,
    this.initialSides = const {PortSide.top, PortSide.bottom},
    this.quarterTurns = 0,
    this.mirrored = false,
    this.radius = TerminalSymbolGeometry.defaultRadius,
    this.portDistance = TerminalSymbolGeometry.defaultPortDistance,
    this.title,
    this.stripSelector,
  });

  final Set<PortSide> initialSides;
  final int quarterTurns;
  final bool mirrored;
  final double radius;
  final double portDistance;
  final String? title;
  final Widget? stripSelector;

  @override
  State<TerminalSymbolDialog> createState() => _TerminalSymbolDialogState();
}

class _TerminalSymbolDialogState extends State<TerminalSymbolDialog> {
  late final Set<PortSide> _sides = {...widget.initialSides};
  SymbolTransform get _transform => SymbolTransform(
    rotation: widget.quarterTurns * 90.0,
    mirrored: widget.mirrored,
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final worldSides = TerminalSymbolGeometry.sideOrder.where(
      (side) => _sides.contains(_transform.localSide(side)),
    );
    return AlertDialog(
      title: Text(widget.title ?? l10n.terminalSymbol),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.stripSelector case final selector?) ...[
                selector,
                const SizedBox(height: 16),
              ],
              Text(l10n.selectOneToFourTerminalDirections),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final worldSide in TerminalSymbolGeometry.sideOrder)
                    _directionChoice(worldSide),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 112,
                child: Center(
                  child:
                      _sides.isEmpty
                          ? Text(l10n.noTerminals)
                          : TerminalSymbolPreview(
                            key: const ValueKey('terminal-symbol-preview'),
                            geometry: TerminalSymbolGeometry(
                              sides: _sides,
                              radius: widget.radius,
                              portDistance: widget.portDistance,
                              quarterTurns: widget.quarterTurns,
                              mirrored: widget.mirrored,
                            ),
                            size: const Size(100, 100),
                            semanticLabel: l10n.preview(
                              worldSides.map(_sideLabel).join(', '),
                            ),
                          ),
                ),
              ),
              if (_sides.isEmpty)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    l10n.selectAtLeastOneDirection,
                    style: TextStyle(color: colors.error),
                  ),
                )
              else
                Text(l10n.directionsApplyToThisTerminalOccurrence),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed:
              _sides.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(
                    Set<PortSide>.unmodifiable(
                      TerminalSymbolGeometry.sideOrder.where(_sides.contains),
                    ),
                  ),
          child: Text(l10n.save),
        ),
      ],
    );
  }

  Widget _directionChoice(PortSide worldSide) {
    final localSide = _transform.localSide(worldSide);
    return FilterChip(
      key: ValueKey('terminal-symbol-side-${worldSide.name}'),
      label: Text(_sideLabel(worldSide)),
      avatar: ExcludeSemantics(
        child: TerminalSymbolPreview(
          geometry: TerminalSymbolGeometry(
            sides: {worldSide},
            radius: widget.radius,
            portDistance: widget.portDistance,
          ),
          size: const Size(24, 24),
          padding: 2,
        ),
      ),
      selected: _sides.contains(localSide),
      onSelected:
          (selected) => setState(() {
            if (selected) {
              _sides.add(localSide);
            } else {
              _sides.remove(localSide);
            }
          }),
    );
  }
}

String _sideLabel(PortSide side) => switch (side) {
  PortSide.top => l10n.up,
  PortSide.right => l10n.toRight,
  PortSide.bottom => l10n.down,
  PortSide.left => l10n.toLeft,
};
