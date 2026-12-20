import '../l10n/language.dart';
import 'package:ecad_core/ecad_core.dart';

String diagnosticText(EcadProject project, Diagnostic diagnostic) =>
    diagnosticLabel(project, diagnostic)();

LocalizedText diagnosticLabel(EcadProject project, Diagnostic diagnostic) {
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
  final sheet = project.sheetById(diagnostic.sheetId ?? '');
  final page = sheet == null ? diagnostic.sheetId : fullPageDesignation(sheet);
  return () {
    final address = [
      if (subject != null && subject.isNotEmpty) subject,
      if (page != null) l10n.sheetAddress(page),
      if (diagnostic.deviceId case final id?) id,
      if (diagnostic.portLabel case final label?) l10n.terminalAddress(label),
    ];
    return address.isEmpty
        ? diagnostic.message
        : '${address.join(' · ')}: ${diagnostic.message}';
  };
}
