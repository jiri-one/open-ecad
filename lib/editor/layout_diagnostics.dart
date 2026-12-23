import 'package:ecad_core/ecad_core.dart' show Languages;
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';
import '../services/document_layout.dart';

class CanvasDiagnostics extends StatefulWidget {
  CanvasDiagnostics(this.page)
    : super(key: ValueKey((page, Languages.current)));
  final DocumentPage page;

  @override
  State<CanvasDiagnostics> createState() => _CanvasDiagnosticsState();
}

class _CanvasDiagnosticsState extends State<CanvasDiagnostics> {
  List<String> _messages = const [];

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  Future<void> _prepare() async {
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted) return;
    final clock = Stopwatch()..start();
    for (final _ in widget.page.diagnosticSteps) {
      if (clock.elapsedMicroseconds < 1800) continue;
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      clock.reset();
    }
    final messages = widget.page.diagnostics;
    if (messages.isNotEmpty) setState(() => _messages = messages);
  }

  @override
  Widget build(BuildContext context) =>
      _messages.isEmpty
          ? const SizedBox.shrink()
          : LayoutDiagnostics(_messages);
}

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
              onPressed: () => showLayoutWarnings(context, messages),
            ),
          );
}

Future<void> showLayoutWarnings(
  BuildContext context,
  Iterable<String> messages,
) => showDialog<void>(
  context: context,
  builder: (context) {
    final list = messages.toList(growable: false);
    return AlertDialog(
      title: Text(l10n.layoutWarnings),
      content: SizedBox(
        width: 520,
        child: ListView.separated(
          shrinkWrap: true,
          itemCount: list.length,
          itemBuilder: (_, i) => Text(list[i]),
          separatorBuilder: (_, _) => const SizedBox(height: 12),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.close),
        ),
      ],
    );
  },
);
