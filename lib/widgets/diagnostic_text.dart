import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';

String diagnosticText(EcadProject project, Diagnostic diagnostic) {
  final component = project.componentById(diagnostic.componentId ?? '');
  final article = project.articleById(diagnostic.articleId ?? '');
  final subject =
      (component == null
          ? null
          : ProjectResolver(project).fullDesignation(component)) ??
      (component?.description.isNotEmpty == true
          ? component!.description
          : null) ??
      article?.name;
  final text = diagnostic.message;
  final address = [
    if (subject != null && subject.isNotEmpty) subject,
    if (diagnostic.sheetId case final id?)
      l10n.sheetAddress(
        project.sheetById(id) == null
            ? id
            : fullPageDesignation(project.sheetById(id)!),
      ),
    if (diagnostic.deviceId case final id?) id,
    if (diagnostic.portLabel case final label?) l10n.terminalAddress(label),
  ];
  return address.isEmpty ? text : '${address.join(' · ')}: $text';
}
