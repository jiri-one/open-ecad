import '../l10n/language.dart';
import 'package:material_ui/material_ui.dart';

class LayoutDiagnostics extends StatelessWidget {
  const LayoutDiagnostics(this.messages, {super.key});
  final List<String> messages;

  @override
  Widget build(BuildContext context) =>
      messages.isEmpty
          ? const SizedBox.shrink()
          : Tooltip(
            message: messages.take(3).join('\n'),
            child: IconButton(
              tooltip: null,
              icon: const Icon(Icons.warning_amber_rounded),
              onPressed:
                  () => showDialog<void>(
                    context: context,
                    builder:
                        (context) => AlertDialog(
                          title: Text(l10n.layoutWarnings),
                          content: SizedBox(
                            width: 520,
                            child: ListView.separated(
                              shrinkWrap: true,
                              itemCount: messages.length,
                              itemBuilder: (_, i) => Text(messages[i]),
                              separatorBuilder:
                                  (_, _) => const SizedBox(height: 12),
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(l10n.close),
                            ),
                          ],
                        ),
                  ),
            ),
          );
}
