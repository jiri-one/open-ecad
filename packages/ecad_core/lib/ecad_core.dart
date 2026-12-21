// SPDX-License-Identifier: GPL-3.0-or-later
library;

export 'src/assistant_actions.dart';
export 'src/article_catalog.dart';
export 'src/article_assignment.dart';
export 'src/article_relations.dart';
export 'src/action_plan.dart';
export 'src/action_placement.dart' show ActionPlacement;
export 'src/schematic_selection.dart'
    show
        BlockWiring,
        CableSelection,
        SchematicSelection,
        SchematicConnections,
        insertSchematicObjects,
        shiftSchematicObjects;
export 'src/cabinet_analysis.dart';
export 'src/cabinet_routing.dart';
export 'src/cabinet_totals.dart';
export 'src/catalog.dart';
export 'src/block_transform.dart';
export 'src/linked_blocks.dart' hide blockUpdateBatches;
export 'src/l10n/messages.dart';
export 'src/cable_assignments.dart';
export 'src/harness.dart';
export 'src/nailboard.dart';
export 'src/commands.dart';
export 'src/component_edits.dart' show ComponentRemoval;
export 'src/function_placement.dart';
export 'src/junctions.dart' show JunctionPlacement;
export 'src/continuations.dart';
export 'src/continuation_text.dart';
export 'src/demo.dart';
export 'src/device_numbering.dart';
export 'src/structure_suggestions.dart';
export 'src/device_properties.dart';
export 'src/property_table.dart';
export 'src/property_transfer.dart';
export 'src/wire_numbering.dart' hide followWireNumbers;
export 'src/wire_properties.dart';
export 'src/wiring_reports.dart';
export 'src/drawing_frames.dart';
export 'src/edit_history.dart';
export 'src/link_index.dart';
export 'src/link_report.dart';
export 'src/engine.dart' hide BlockUpdateDraft, prepareLineEdit;
export 'src/findings.dart';
export 'src/graphics.dart';
export 'src/frame_graphics.dart';
export 'src/model.dart' hide projectFileSizeBound;
export 'src/physical_connections.dart' hide joinPhysicalPaths;
export 'src/potentials.dart' hide reuseWirePotentials;
export 'src/printed_sheet.dart' hide reusePrintedReports;
export 'src/report_pagination.dart';
export 'src/project_queries.dart';
export 'src/project_templates.dart';
export 'src/read_tools.dart' show ProjectReadTools;
export 'src/routing.dart';
export 'src/search_text.dart';
export 'src/printed_text.dart';
export 'src/sheet_coordinates.dart';
export 'src/sheet_routing.dart' hide PasteWiringIndex;
export 'src/schematic_preview.dart';
export 'src/pin_snap.dart';
export 'src/pdf_glyphs.g.dart';
export 'src/print_text.dart'
    show
        PrintCluster,
        printClusters,
        printSource,
        drawingLineBreak,
        visibleDrawingText,
        printedGlyphText;
export 'src/pdf_glyph_check.dart' hide reuseDrawingChecks;
export 'src/symbol_replacement.dart'
    show symbolReplacements, symbolUpdate, SymbolReplacementPreview;
export 'src/sheet_templates.dart';
export 'src/sheet_organizer.dart';
export 'src/single_line.dart';
export 'src/structure_report.dart';
export 'src/validation.dart'
    hide diagnosticSnapshot, historyRevision, requireValidEdit;

export 'src/bom.dart' hide reuseReportData;
export 'src/resolver.dart' hide boundTerminals;

export 'src/autoconnect.dart';
export 'src/terminal_strips.dart';
export 'src/terminal_symbol_geometry.dart';
export 'src/wire_insertion.dart';
