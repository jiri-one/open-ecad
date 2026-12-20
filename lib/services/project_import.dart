// SPDX-License-Identifier: GPL-3.0-or-later
import '../l10n/language.dart';
import 'dart:async';

import 'package:ecad_core/ecad_core.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import 'pdf_conversion.dart';
import 'pdf_import.dart';
import 'pdf_frame_import.dart';
import 'project_persistence.dart';

EcadProject decodeImportedPdf(PdfConversion converted) {
  final project = ProjectPersistence().decode(converted.projectJson);
  return project.copyWith(
    documentLanguage: Languages.current,
    description: l10n.pdfProjectDescription,
    pages: [
      for (final page in project.pages)
        if (converted.generatedPageNames.contains(page.sourcePage))
          page.copyWith(nameSource: SheetNameSource.pdfPage)
        else
          page,
    ],
  );
}

typedef _ImportedPdf = ({EcadProject? project, List<LocalizedText> warnings});

class ProjectImportService {
  List<LocalizedText> warningMessages = const [];
  List<String> get warnings => [for (final render in warningMessages) render()];
  Future<void>? _conversion;

  ProjectImportService get source => this;

  ProjectImportService reviewNextImport(
    PdfImportReview review, {
    required bool Function() isCurrent,
    List<FrameTemplate> reusableTemplates = const [],
  }) => _ReviewedProjectImportService(source, () async {
    final converted = await source._importWithWarnings(isCurrent);
    if (converted.project == null || !isCurrent()) {
      return (project: null, warnings: converted.warnings);
    }
    final accepted = await review(
      PdfImportReviewRequest(
        project: converted.project!,
        warnings: [for (final render in converted.warnings) render()],
        reusableTemplates: reusableTemplates,
        isCurrent: isCurrent,
      ),
    );
    return (
      project: isCurrent() ? accepted : null,
      warnings: converted.warnings,
    );
  });

  Future<_ImportedPdf> _importWithWarnings(bool Function() isCurrent) async {
    final previous = _conversion;
    final done = Completer<void>();
    _conversion = done.future;
    try {
      if (previous != null) await previous;
      if (!isCurrent()) {
        return (project: null, warnings: const <LocalizedText>[]);
      }
      // Shared importers must not mix one conversion's warnings with another.
      final project = await importPdf();
      return (
        project: project,
        warnings: List<LocalizedText>.unmodifiable(warningMessages),
      );
    } finally {
      done.complete();
      if (identical(_conversion, done.future)) _conversion = null;
    }
  }

  Future<EcadProject?> importPdf() async {
    warningMessages = const [];
    if (kIsWeb) {
      final converted = await convertPdfToProject('');
      warningMessages = converted.warningMessages;
      return computeLocalized(decodeImportedPdf, converted);
    }
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(
          label: 'PDF',
          extensions: ['pdf'],
          mimeTypes: ['application/pdf'],
        ),
      ],
    );
    if (file == null) return null;
    if (await file.length() > ProjectLimits.maxFileBytes) {
      throw LocalizedFormatException(() => l10n.pdfExceedsThe128MibLimit);
    }
    final converted = await convertPdfToProject(file.path);
    warningMessages = converted.warningMessages;
    return computeLocalized(decodeImportedPdf, converted);
  }
}

class _ReviewedProjectImportService extends ProjectImportService {
  _ReviewedProjectImportService(this.source, this._review);

  @override
  final ProjectImportService source;
  Future<_ImportedPdf> Function()? _review;

  @override
  Future<EcadProject?> importPdf() async {
    final review = _review;
    _review = null;
    final result =
        await (review?.call() ?? source._importWithWarnings(() => true));
    warningMessages = result.warnings;
    return result.project;
  }
}
