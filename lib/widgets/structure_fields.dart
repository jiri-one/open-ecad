import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

class StructureFieldsController extends ChangeNotifier {
  StructureFieldsController(StructureContext value) {
    for (final path in value.paths) {
      final controller = TextEditingController(text: path.join('\n'));
      controller.addListener(notifyListeners);
      fields.add(controller);
    }
  }
  final fields = <TextEditingController>[];
  StructureContext get value {
    List<String> path(int index) =>
        fields[index].text
            .split('\n')
            .map((v) => v.trim())
            .where((v) => v.isNotEmpty)
            .toList();
    return StructureContext(
      functionPath: path(0),
      locationPath: path(1),
      productPath: path(2),
    );
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }
}

class StructureFields extends StatelessWidget {
  const StructureFields({
    super.key,
    required this.controller,
    this.manual,
    this.onManualChanged,
  });
  final Set<StructureAspect>? manual;
  final void Function(StructureAspect, bool)? onManualChanged;
  final StructureFieldsController controller;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final (index, label)
          in [
            l10n.functionDesignation,
            l10n.locationDesignation,
            l10n.productDesignation,
          ].indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  onChanged:
                      manual == null
                          ? null
                          : (_) => onManualChanged?.call(
                            StructureAspect.values[index],
                            true,
                          ),
                  controller: controller.fields[index],
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: label,
                    helper:
                        index == 2 ? Text(l10n.parentDeviceOrAssembly) : null,
                  ),
                ),
              ),
              if (manual != null)
                IconButton(
                  tooltip: l10n.areaManual,
                  isSelected: manual!.contains(StructureAspect.values[index]),
                  selectedIcon: const Icon(Icons.push_pin),
                  icon: const Icon(Icons.push_pin_outlined),
                  onPressed:
                      () => onManualChanged?.call(
                        StructureAspect.values[index],
                        !manual!.contains(StructureAspect.values[index]),
                      ),
                ),
            ],
          ),
        ),
      Text(l10n.oneLevelPerLineSlashesAndDots, style: TextStyle(fontSize: 13)),
    ],
  );
}
