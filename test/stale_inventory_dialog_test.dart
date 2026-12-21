import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_ecad/app/controller.dart';
import 'package:open_ecad/l10n/language.dart';
import 'package:open_ecad/services/project_persistence.dart';
import 'package:open_ecad/widgets/inventory.dart';
import 'package:open_ecad/widgets/component_operations.dart';
import 'clipboard_service_test.dart' show capture, prepare;
import 'package:open_ecad/widgets/occurrence_dialog.dart';

EcadProject _project() => EcadProject(
  id: 'project',
  name: 'Synthetic',
  articles: const [
    Article(id: 'article', name: 'Part', unit: QuantityUnit.piece),
  ],
  components: const [
    Component(
      id: 'component',
      designation: '-A1',
      mountingSizeOverrideMm: DimensionsMm(width: 40, height: 40),
    ),
  ],
  mountingLayouts: [
    MountingLayout(id: 'layout', name: 'Panel', widthMm: 300, heightMm: 200),
  ],
  pages: [
    Sheet(
      id: 'sheet',
      name: 'Panel',
      number: '1',
      type: SheetType.cabinetLayout,
      mountingView: const MountingView(
        layoutId: 'layout',
        viewport: RectUnits(x: 50, y: 50, width: 900, height: 500),
      ),
    ),
  ],
);

class _Persistence extends ProjectPersistence {
  @override
  Future<LoadedProject> loadPath(String path) async =>
      LoadedProject(_project());
  @override
  Future<String> saveWorkingCopy(
    WorkingCopy copy, {
    EncodedProject? encoded,
  }) async => 'memory';
}

Component _protected(String id, String label) {
  final component =
      createBuiltinComponent(
        componentId: id,
        deviceId: 'view_$id',
        kind: DeviceKind.coil,
        designation: label,
        position: const Vec2(200, 200),
      ).component;
  return component.copyWith(
    designationProtected: true,
    designation: null,
    reference: ComponentReference(localDesignation: label),
  );
}

void main() {
  testWidgets(
    'the unused action confirms functions, article and protected designation',
    (tester) async {
      final p = _project().copyWith(
        components: [
          _protected('component', 'K7').copyWith(articleId: 'article'),
        ],
      );
      final app = EditorController(initialProject: p, autosaveEnabled: false);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      Future<void> tap(Finder item) async {
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      for (final cancel in [true, false]) {
        await tap(find.byType(PopupMenuButton<String>));
        await tap(find.text(l10n.deleteUnusedComponent));
        expect(app.project, same(p));
        expect(
          find.text(l10n.protectedDesignationNotice('-K7')),
          findsOneWidget,
        );
        expect(find.text(l10n.removedFunctionCount(1)), findsOneWidget);
        expect(
          find.text(l10n.removedArticleAssignment('Part')),
          findsOneWidget,
        );
        if (cancel) {
          await tap(find.text(l10n.cancel));
          expect(app.canUndo, isFalse);
        } else {
          await tap(
            find.widgetWithText(FilledButton, l10n.deleteWholeComponent),
          );
        }
      }
      expect(app.project.components, isEmpty);
      expect(app.project.articles, hasLength(1));
      expect(app.undoHistory, hasLength(1));
      app.undo();
      expect(app.project.sameContent(p), isTrue);
    },
  );

  testWidgets(
    'the transfer preview identifies protected source and target numbers',
    (tester) async {
      final source = _protected('a', 'K7'), target = _protected('b', 'K8');
      final p = _project().copyWith(components: [source, target]);
      final app = EditorController(initialProject: p, autosaveEnabled: false);
      addTearDown(app.dispose);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
      );
      showFunctionTransfer(
        tester.element(find.byType(InventoryPanel)),
        app,
        source,
        functionId: source.electrical!.functions.single.id,
      );
      await tester.pumpAndSettle();
      expect(find.text(l10n.protectedDesignationNotice('-K7')), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<Component>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('-K8 · b').last);
      await tester.pumpAndSettle();
      expect(find.text(l10n.protectedDesignationNotice('-K8')), findsOneWidget);
      await tester.tap(find.text(l10n.cancel));
      await tester.pumpAndSettle();
      expect(app.project, same(p));
    },
  );

  test('inventory and pasted copies have an independent, unlocked number', () {
    final seed = createBuiltinComponent(
      componentId: 'part',
      deviceId: 'dev',
      kind: DeviceKind.coil,
      designation: '-K7',
      position: const Vec2(120, 150),
    );
    final source = seed.component.copyWith(designationProtected: true);
    final p = EcadProject(
      id: 'p',
      name: 'P',
      components: [source],
      pages: [
        Sheet(id: 's', name: 'S', number: '1', devices: [seed.device]),
      ],
    );
    final app = EditorController(initialProject: p, autosaveEnabled: false);
    addTearDown(app.dispose);
    final inventory = app.duplicateInventoryComponent(source)!;
    final clipboard = prepare(capture(p, {'dev'}), p);
    final engine = ProjectEngine(p)
      ..execute(clipboard.commandsAt(const Vec2(450, 360)));
    for (final copy in [inventory, engine.project.components.last]) {
      expect(copy.designation, '-K1');
      expect(copy.designationProtected, isFalse);
      expect(copy.designationClass, source.designationClass);
    }
    expect(source.designationProtected, isTrue);
  });
  for (final surface in [false, true]) {
    testWidgets(
      'inventory protects a ${surface ? 'surface' : 'placement'} without a mounting view',
      (tester) async {
        final seed = _project();
        final project = seed.copyWith(
          pages: [Sheet(id: 'empty', name: 'Empty', number: '1')],
          mountingLayouts: [
            seed.mountingLayouts.single.copyWith(
              surfaceComponentId: surface ? 'component' : null,
              placements: [
                if (!surface)
                  const MountingPlacement(
                    id: 'mounted',
                    componentId: 'component',
                    centerMm: Vec2(50, 50),
                  ),
              ],
            ),
          ],
        );
        final app = EditorController(
          initialProject: project,
          persistence: _Persistence(),
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: InventoryPanel(app: app))),
        );
        expect(app.bom.components.single.hasRepresentation, isFalse);
        await tester.tap(find.byType(PopupMenuButton<String>));
        await tester.pumpAndSettle();
        await tester.tap(find.text(l10n.deleteUnusedComponent));
        await tester.pumpAndSettle();
        expect(app.status, l10n.componentStillUsedInADrawingMounting);
        expect(app.project, same(project));
      },
    );
  }

  for (final mounting in [false, true]) {
    testWidgets(
      'a pending ${mounting ? 'placement' : 'assignment'} cannot edit a replacement document',
      (tester) async {
        final app = EditorController(
          initialProject: _project(),
          persistence: _Persistence(),
        );
        addTearDown(app.dispose);
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder:
                  (context) => Scaffold(
                    body: TextButton(
                      onPressed: () {
                        if (mounting) {
                          showMountPlacementDialog(
                            context,
                            app,
                            component: app.project.components.single,
                          );
                        } else {
                          assignArticle(
                            context,
                            app,
                            app.project.articles.single,
                          );
                        }
                      },
                      child: const Text('Open'),
                    ),
                  ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        if (!mounting) {
          await tester.tap(find.byType(DropdownButtonFormField<String>));
          await tester.pumpAndSettle();
          await tester.tap(find.text('-A1').last);
          await tester.pumpAndSettle();
        }
        expect(await app.openProject(path: 'replacement'), isTrue);
        await tester.pump();
        final replacement = app.project;
        await tester.tap(
          find.widgetWithText(FilledButton, mounting ? 'Umístit' : 'Uložit'),
        );
        await tester.pumpAndSettle();
        expect(app.project, same(replacement));
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Zrušit'));
        await tester.pumpAndSettle();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  }
}
