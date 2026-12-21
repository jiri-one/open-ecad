import '../l10n/language.dart';
import 'package:material_ui/material_ui.dart';

class LayoutDiagnostics extends StatelessWidget {
  const LayoutDiagnostics(this.messages, {super.key});
  final Iterable<String> messages;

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
                          scrollable: true,
                          title: Text(l10n.layoutWarnings),
                          content: Text(messages.join('\n\n')),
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
