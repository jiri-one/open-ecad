import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import '../services/ecad_services.dart';
import '../services/keyboard_shortcuts.dart';
import '../widgets/sheet_types.dart';
import 'controller.dart';

Future<ConnectionCorner?> showCornerEditor(
  BuildContext context,
  ConnectionCorner corner,
) {
  var orientation = corner.orientation;
  return showDialog<ConnectionCorner>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder:
              (context, setState) => AlertDialog(
                title: Text(
                  corner.kind == JunctionKind.corner
                      ? l10n.editConnectionCorner
                      : l10n.editJunction,
                ),
                content: SizedBox(
                  width: 320,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        l10n.xYDragInTheDrawingTo(
                          localDecimal(corner.position.x.toString()),
                          localDecimal(corner.position.y.toString()),
                        ),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<CornerOrientation>(
                        itemHeight: null,
                        initialValue: orientation,
                        decoration: InputDecoration(
                          labelText: l10n.cornerOrientation,
                        ),
                        items: [
                          for (final value in CornerOrientation.values)
                            DropdownMenuItem(
                              value: value,
                              child: Text(corner.kind.glyph(value)),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            setState(() => orientation = value);
                          }
                        },
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                  FilledButton(
                    onPressed:
                        () => Navigator.pop(
                          context,
                          corner.copyWith(orientation: orientation),
                        ),
                    child: Text(l10n.save),
                  ),
                ],
              ),
        ),
  );
}

Future<Sheet?> showCrossingStyle(BuildContext context, Sheet sheet) {
  var style = sheet.jumpStyle;
  var wire = sheet.jumpWire;
  var dot = sheet.teeDot;
  return showDialog<Sheet>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, setState) {
            Widget choice<T extends Enum>(
              String label,
              T current,
              Map<T, String> values,
              ValueChanged<T> change,
            ) => DropdownButtonFormField<T>(
              decoration: InputDecoration(labelText: label),
              initialValue: current,
              isExpanded: true,
              items: [
                for (final entry in values.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value)),
              ],
              onChanged: (value) {
                if (value != null) setState(() => change(value));
              },
            );
            return AlertDialog(
              title: Text(l10n.crossingStyle),
              scrollable: true,
              content: SizedBox(
                width: 360,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    choice(l10n.jumpStyle, style, {
                      JumpStyle.none: l10n.jumpNone,
                      JumpStyle.gap: l10n.jumpGap,
                      JumpStyle.arc: l10n.jumpArc,
                      JumpStyle.bridge: l10n.jumpBridge,
                    }, (value) => style = value),
                    if (style != JumpStyle.none) ...[
                      const SizedBox(height: 12),
                      choice(l10n.jumpWire, wire, {
                        JumpWire.horizontal: l10n.horizontalWire,
                        JumpWire.vertical: l10n.verticalWire,
                      }, (value) => wire = value),
                    ],
                    const SizedBox(height: 12),
                    choice(l10n.teeDot, dot, {
                      TeeDot.none: l10n.dotNone,
                      TeeDot.normal: l10n.dotNormal,
                      TeeDot.large: l10n.dotLarge,
                    }, (value) => dot = value),
                    const SizedBox(height: 12),
                    Text(l10n.crossingAppearanceOnly),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                FilledButton(
                  onPressed:
                      () => Navigator.pop(
                        context,
                        style == sheet.jumpStyle &&
                                wire == sheet.jumpWire &&
                                dot == sheet.teeDot
                            ? null
                            : sheet.copyWith(
                              jumpStyle: style,
                              jumpWire: wire,
                              teeDot: dot,
                            ),
                      ),
                  child: Text(l10n.apply),
                ),
              ],
            );
          },
        ),
  );
}

Future<String?> editNameDialog(
  BuildContext context, {
  required String title,
  required String value,
}) async {
  final input = TextEditingController(text: value);
  final result = await showDialog<String>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 360,
            child: TextField(
              controller: input,
              autofocus: true,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(labelText: l10n.name),
              onSubmitted: (value) {
                if (value.trim().isNotEmpty) {
                  Navigator.pop(context, value.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.cancel),
            ),
            FilledButton(
              onPressed: () {
                if (input.text.trim().isNotEmpty) {
                  Navigator.pop(context, input.text.trim());
                }
              },
              child: Text(l10n.saveName),
            ),
          ],
        ),
  );
  // Text fields may stay mounted until the dialog route transition completes.
  Future<void>.delayed(const Duration(milliseconds: 400), input.dispose);
  return result;
}

class NewSheetRequest {
  const NewSheetRequest(this.type, this.name, {this.formStarter = false});
  final SheetType type;
  final String? name;
  final bool formStarter;
}

Future<NewSheetRequest?> showNewSheetDialog(
  BuildContext context, {
  String? documentLanguage,
  SheetType initialType = SheetType.multiLine,
}) => showDialog<NewSheetRequest>(
  context: context,
  builder: (context) => _NewSheetDialog(initialType, documentLanguage),
);

class _NewSheetDialog extends StatefulWidget {
  const _NewSheetDialog(this.initialType, this.documentLanguage);
  final String? documentLanguage;
  final SheetType initialType;
  @override
  State<_NewSheetDialog> createState() => _NewSheetDialogState();
}

class _NewSheetDialogState extends State<_NewSheetDialog> {
  late SheetType type =
      widget.initialType == SheetType.nailboard
          ? SheetType.multiLine
          : widget.initialType;
  late final name = TextEditingController(
      text: defaultSheetName(type, widget.documentLanguage),
    )
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: defaultSheetName(type, widget.documentLanguage).length,
    );
  bool formStarter = true;
  bool customName = false;

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void selectType(SheetType value) {
    setState(() {
      if (!customName || name.text.trim().isEmpty) {
        customName = false;
        name.value = TextEditingValue(
          text: defaultSheetName(value, widget.documentLanguage),
          selection: TextSelection(
            baseOffset: 0,
            extentOffset:
                defaultSheetName(value, widget.documentLanguage).length,
          ),
        );
      }
      type = value;
    });
  }

  void submit() {
    if (name.text.trim().isEmpty) return;
    Navigator.pop(
      context,
      NewSheetRequest(
        type,
        customName ? name.text.trim() : null,
        formStarter: type == SheetType.form && formStarter,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.newSheet),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.sheetTypeLabel,
              style: TextStyle(
                fontSize: 12,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 10),
            SheetTypeSelector(value: type, onChanged: selectType),
            const SizedBox(height: 14),
            TextField(
              controller: name,
              onChanged: (_) => customName = true,
              autofocus: true,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(labelText: l10n.sheetName),
              onSubmitted: (_) => submit(),
            ),
            if (type == SheetType.form)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: formStarter,
                onChanged:
                    (value) => setState(() => formStarter = value ?? false),
                title: Text(
                  l10n.insertBlankTable,
                  style: TextStyle(fontSize: 14),
                ),
                subtitle: Text(
                  l10n.genericHeaderAndRowsForManualEntry,
                  style: TextStyle(fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.cancel),
      ),
      FilledButton(onPressed: submit, child: Text(l10n.createSheet)),
    ],
  );
}

Future<bool> confirmDiscardAfterSaveError(
  BuildContext context,
  EditorController controller, {
  required Future<bool> Function() exportCopy,
}) async {
  final generation = controller.documentGeneration;
  final snapshot = controller.project;
  final choice = await showDialog<String>(
    context: context,
    builder:
        (context) => AlertDialog(
          title: Text(l10n.couldNotSaveProject),
          content: SingleChildScrollView(
            child: Text(
              l10n.autosaveFailedForContinueEditingOrCreate(snapshot.name),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l10n.continueEditing),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: Text(l10n.closeAnyway),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'copy'),
              child: Text(l10n.createACopyAndClose),
            ),
          ],
        ),
  );
  bool current() =>
      controller.isDocumentCurrent(generation) &&
      identical(controller.project, snapshot);
  if (!current()) return false;
  if (choice == 'copy') return await exportCopy() && current();
  return choice == 'discard';
}

Future<void> showAiSettings(
  BuildContext context,
  EditorController controller,
) async {
  await showDialog<void>(
    context: context,
    builder: (context) => _AiSettingsDialog(controller),
  );
}

class _AiSettingsDialog extends StatefulWidget {
  const _AiSettingsDialog(this.controller);
  final EditorController controller;
  @override
  State<_AiSettingsDialog> createState() => _AiSettingsDialogState();
}

class _AiSettingsDialogState extends State<_AiSettingsDialog> {
  late final url = TextEditingController(
    text: widget.controller.aiSettings.baseUrl,
  );
  late final model = TextEditingController(
    text: widget.controller.aiSettings.model,
  );
  late bool enabled = widget.controller.useOllama;
  String? error;
  @override
  void dispose() {
    url.dispose();
    model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.assistantConnection),
    content: SizedBox(
      width: 450,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n.localCommandsWorkWithoutAModelConnect,
              style: TextStyle(fontSize: 14, height: 1.35),
            ),
            const SizedBox(height: 18),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(
                l10n.useAnOllamaModel,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              subtitle: Text(
                l10n.theConnectionStartsWhenYouSendA,
                style: TextStyle(fontSize: 13),
              ),
              value: enabled,
              onChanged: (value) => setState(() => enabled = value),
            ),
            const SizedBox(height: 18),
            TextField(
              controller: url,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(
                labelText: l10n.serverAddress,
                hintText: 'http://localhost:11434',
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: model,
              cursorOpacityAnimates: false,
              decoration: InputDecoration(labelText: l10n.installedModelName),
            ),
            const SizedBox(height: 18),
            Text(
              l10n.theServerReceivesYourRequestSelectionAnd,
              style: TextStyle(fontSize: 13, height: 1.35),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  error!,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.cancel),
      ),
      FilledButton(
        onPressed: () {
          final settings = AiProviderSettings(
            baseUrl: url.text.trim(),
            model: model.text.trim(),
          );
          try {
            settings.validate();
          } on FormatException catch (exception) {
            setState(() => error = exception.message);
            return;
          }
          widget.controller.configureAi(settings, enabled: enabled);
          Navigator.pop(context);
        },
        child: Text(l10n.applySettings),
      ),
    ],
  );
}

typedef CopyOptions = ({int count, Vec2 step});

Future<CopyOptions?> showMultipleCopies(BuildContext context) {
  var count = '2', horizontal = '160', vertical = '0';
  String? error;
  return showDialog<CopyOptions>(
    context: context,
    builder:
        (context) => StatefulBuilder(
          builder: (context, setState) {
            void submit() {
              final copies = int.tryParse(count);
              final x = double.tryParse(horizontal.replaceAll(',', '.'));
              final y = double.tryParse(vertical.replaceAll(',', '.'));
              if (copies == null || copies < 1 || copies > 20) {
                setState(() => error = l10n.choose1To20Copies);
              } else if (x == null ||
                  y == null ||
                  !x.isFinite ||
                  !y.isFinite ||
                  x == 0 && y == 0) {
                setState(() => error = l10n.invalidCopyStep);
              } else {
                Navigator.pop(context, (count: copies, step: Vec2(x, y)));
              }
            }

            Widget number(
              String name,
              String initial,
              ValueChanged<String> change, {
              bool focus = false,
            }) => TextFormField(
              initialValue: initial,
              autofocus: focus,
              decoration: InputDecoration(labelText: name),
              keyboardType: TextInputType.numberWithOptions(
                decimal: !focus,
                signed: !focus,
              ),
              onChanged: change,
              onFieldSubmitted: (_) => submit(),
            );
            return AlertDialog(
              scrollable: true,
              title: Text(l10n.multipleCopies),
              content: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    number(
                      l10n.numberOfCopies,
                      count,
                      (value) => count = value,
                      focus: true,
                    ),
                    const SizedBox(height: 12),
                    number(
                      l10n.copyStepX,
                      horizontal,
                      (value) => horizontal = value,
                    ),
                    const SizedBox(height: 12),
                    number(
                      l10n.copyStepY,
                      vertical,
                      (value) => vertical = value,
                    ),
                    if (error != null)
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.cancel),
                ),
                FilledButton(onPressed: submit, child: Text(l10n.apply)),
              ],
            );
          },
        ),
  );
}

Future<void> showHelpDialog(
  BuildContext context, {
  KeyboardShortcuts shortcuts = const KeyboardShortcuts.defaults(),
}) => showDialog<void>(
  context: context,
  builder:
      (context) => AlertDialog(
        title: Text(l10n.openEcadControls),
        content: SizedBox(
          width: 540,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  l10n.drawing,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 10),
                Text(
                  l10n.doubleClickObjectOrLinkPropertiesScroll,
                  style: TextStyle(fontSize: 14, height: 1.35),
                ),
                SizedBox(height: 20),
                Text(
                  l10n.currentKeyboardShortcuts,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 10),
                Text(
                  [
                    for (final command in EditorCommand.values)
                      '${shortcuts.labelFor(command).isEmpty ? l10n.noShortcut : shortcuts.labelFor(command)} — ${command.label}',
                  ].join('\n'),
                  style: TextStyle(fontSize: 14, height: 1.35),
                ),
                SizedBox(height: 20),
                Text(
                  l10n.localCommands,
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                SizedBox(height: 10),
                Text(
                  l10n.addAMotorBranchInsertBreakerQf2,
                  style: TextStyle(fontSize: 14, height: 1.35),
                ),
                SizedBox(height: 20),
                Text(
                  l10n.prototype01OpenProjectFormatGpl,
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l10n.gotIt),
          ),
        ],
      ),
);
