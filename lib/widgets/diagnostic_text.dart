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
  return _label(
    diagnostic.text,
    [if (subject != null && subject.isNotEmpty) subject],
    page,
    diagnostic.deviceId ?? diagnostic.functionId ?? diagnostic.mechanicalId,
    diagnostic.portLabel,
    diagnostic.potential,
  );
}

LocalizedText findingLabel(ProjectResolver resolver, ProjectFinding finding) {
  String subject(Component component) {
    final name = resolver.fullDesignation(component);
    if (name.isNotEmpty) return name;
    return component.description.isEmpty ? component.id : component.description;
  }

  final key = finding.key;
  final component = resolver.components[finding.componentId];
  final subjects = [
    if (component != null) subject(component),
    if (resolver.components[key.relatedId] case final other?) subject(other),
    if (resolver.articles[key.articleId] case final article?) article.name,
  ];
  final sheet = resolver.sheets[finding.sheetId];
  final page = sheet == null ? null : fullPageDesignation(sheet);
  final id =
      finding.deviceId ??
      finding.wireId ??
      key.markerId ??
      (key.code == 'missing_symbol' ? key.relatedId : null);
  final terminal =
      component?.electrical?.terminalById(key.terminalId ?? '')?.designation;
  return _label(finding.text, subjects, page, id, terminal, finding.potential);
}

bool _includesAddress(CoreText text) =>
    text.parameters.containsKey('sheet') &&
    text.parameters.containsKey('objectId');

LocalizedText _label(
  CoreText text,
  List<String> subjects,
  String? page,
  String? id,
  String? terminal,
  NetPotential? potential,
) {
  return () {
    final includesAddress = _includesAddress(text);
    final address = [
      ...subjects,
      if (!includesAddress && page != null) l10n.sheetAddress(page),
      if (!includesAddress && id != null) id,
      if (terminal != null) l10n.terminalAddress(terminal),
    ];
    final message =
        address.isEmpty
            ? text.render()
            : '${address.join(' · ')}: ${text.render()}';
    if (potential == null) return message;
    return [
      message,
      for (final s in [
        potential.source,
        if (potential.conflict case final other?) other,
      ])
        '${s.name} · ${l10n.potentialSource(s.sheetId, s.markerId)} · ${l10n.net(s.linkId)}',
    ].join('\n');
  };
}
