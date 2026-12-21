// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// OpenECraft 7161e099a33c281091e9a100e5ff5dd0612219a3 (MIT), see THIRD_PARTY_NOTICES.md.
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'autoconnect.dart';
import 'graphics.dart';
import 'model.dart';
import 'printed_text.dart';
import 'project_ids.dart';

sealed class EcadCommand {
  const EcadCommand();
  Map<String, Object?> toJson();

  static EcadCommand fromJson(Object? value) {
    final map = jsonObject(value, Msg.schemaCommand);
    final type = jsonString(map, 'type', max: 40);
    String? copyGroup() =>
        map.containsKey('copyGroup')
            ? jsonString(map, 'copyGroup', max: 128)
            : null;
    String sheetId() => jsonString(map, 'sheetId', max: 128);
    void fields(Set<String> names) =>
        jsonObject(value, Msg.schemaCommand, allowed: {'type', ...names});
    switch (type) {
      case 'renumberWires':
        fields({'projectId', 'baseRevision', 'series', 'fixed'});
        FixedWireNumber pin(Object? item) {
          final row = jsonObject(
            item,
            Msg.schemaFixedWireNumber,
            allowed: const {'wireId', 'number'},
          );
          return (
            wireId: jsonString(row, 'wireId', max: 533),
            number: jsonString(row, 'number', max: 128),
          );
        }
        return RenumberWires(
          projectId: jsonString(map, 'projectId', max: 128),
          baseRevision: jsonInteger(map, 'baseRevision'),
          series: WireNumberSeries.fromJson(map['series']),
          fixed: jsonList(map, 'fixed', max: 1000).map(pin),
        );
      case 'setWireNumberVisibility':
        fields({'visible'});
        return SetWireNumberVisibility(jsonBool(map, 'visible'));
      case 'moveWireNumber':
        fields({'wireId', 'offset'});
        return MoveWireNumber(
          jsonString(map, 'wireId', max: 533),
          map.containsKey('offset') && map['offset'] == null
              ? null
              : Vec2.fromJson(map['offset']),
        );
      case 'clearWireNumbers':
        fields({});
        return const ClearWireNumbers();
      case 'endWireMove':
        fields({});
        return const EndWireMove();
      case 'numberPastedWires':
        fields({});
        return const NumberPastedWires();
      case 'defineBlock':
        fields({'definition', 'basedOn', 'historical'});
        return DefineBlock(
          BlockDefinition.fromJson(map['definition']),
          historical: jsonBool(map, 'historical', fallback: false),
          basedOn:
              map.containsKey('basedOn')
                  ? jsonString(map, 'basedOn', max: 128)
                  : null,
        );
      case 'linkBlock':
        fields({'sheetId', 'instance'});
        return LinkBlock(sheetId(), BlockInstance.fromJson(map['instance']));
      case 'detachBlock':
        fields({'sheetId', 'instanceId'});
        return DetachBlock(sheetId(), jsonString(map, 'instanceId', max: 128));
      case 'deleteBlock':
        fields({'variantId', 'detach'});
        return DeleteBlock(
          jsonString(map, 'variantId', max: 128),
          detach: jsonBool(map, 'detach', fallback: false),
        );
      case 'insertBlock':
        fields({
          'sheetId',
          'revisionId',
          'position',
          'values',
          'mirrored',
          'rotation',
        });
        return InsertBlock(
          sheetId(),
          jsonString(map, 'revisionId', max: 128),
          SymbolTransform(
            origin: Vec2.fromJson(map['position']),
            rotation: jsonNumber(map, 'rotation', fallback: 0),
            mirrored: jsonBool(map, 'mirrored', fallback: false),
          ),
          values: blockValues(map['values'] ?? const {}),
        );
      case 'updateBlock':
        fields({'instances', 'values', 'ports', 'defaults', 'restoreText'});
        return UpdateBlock(
          jsonList(
            map,
            'instances',
            max: ProjectLimits.maxDevices,
          ).map((id) => jsonString({'id': id}, 'id', max: 128)),
          values: blockValues(map['values'] ?? const {}),
          restoreText:
              jsonList(
                map,
                'restoreText',
                max: ProjectLimits.maxTerminalReferences,
                optional: true,
              ).map((id) => jsonString({'id': id}, 'id', max: 128)).toSet(),
          defaults:
              jsonList(
                map,
                'defaults',
                max: 128,
                optional: true,
              ).map((id) => jsonString({'id': id}, 'id', max: 128)).toSet(),
          ports: jsonStringMap(
            map['ports'] ?? const {},
            ProjectLimits.maxPorts,
          ),
        );
      case 'saveBlock':
        fields({'sheetId', 'instanceId', 'members'});
        return SaveBlock(
          sheetId(),
          jsonString(map, 'instanceId', max: 128),
          members:
              jsonList(
                map,
                'members',
                max: ProjectLimits.maxDevices,
                optional: true,
              ).map((id) => jsonString({'id': id}, 'id', max: 128)).toSet(),
        );
      case 'defineSheetProfile':
        fields({'profile'});
        return DefineSheetProfile(SheetProfile.fromJson(map['profile']));
      case 'deleteSheetProfile':
        fields({'profileId'});
        return DeleteSheetProfile(jsonString(map, 'profileId', max: 128));
      case 'assignSheetProfile':
        fields({'sheetId', 'profileId'});
        return AssignSheetProfile(
          sheetId(),
          jsonString(map, 'profileId', max: 128),
        );
      case 'addSheetTemplate':
        fields({'template'});
        return AddSheetTemplate(SheetTemplate.fromJson(map['template']));
      case 'deleteSheetTemplate':
        fields({'templateId'});
        return DeleteSheetTemplate(jsonString(map, 'templateId', max: 128));
      case 'addFrameTemplate':
        fields({'template'});
        return AddFrameTemplate(FrameTemplate.fromJson(map['template']));
      case 'updateFrameTemplate':
        fields({'template'});
        return UpdateFrameTemplate(FrameTemplate.fromJson(map['template']));
      case 'deleteFrameTemplate':
        fields({'templateId'});
        return DeleteFrameTemplate(jsonString(map, 'templateId', max: 128));
      case 'setDocumentLanguage':
        fields({'language'});
        return SetDocumentLanguage(jsonString(map, 'language', max: 8));
      case 'setProjectFrame':
        fields({'choice'});
        return SetProjectFrame(FrameChoice.fromJson(map['choice']));
      case 'setSheetFrame':
        fields({'sheetId', 'choice'});
        return SetSheetFrame(sheetId(), FrameChoice.fromJson(map['choice']));
      case 'setProjectDocumentFields':
        fields({'fields'});
        return SetProjectDocumentFields(decodeDocumentFields(map['fields']));
      case 'setSheetDocumentFields':
        fields({'sheetId', 'fields'});
        return SetSheetDocumentFields(
          sheetId(),
          decodeDocumentFields(map['fields']),
        );
      case 'setPropertyBook':
        fields({'book'});
        return SetPropertyBook(PropertyBook.fromJson(map['book']));
      case 'writeProperty':
        fields({'propertyId', 'scope', 'objectId', 'sheetId', 'value'});
        return WriteProperty(
          jsonString(map, 'propertyId', max: 128),
          PropertyTarget.fromJson(map),
          map.containsKey('value') ? decodePropertyValue(map['value']) : null,
        );
      case 'setCaptionOverride':
        fields({'sheetId', 'deviceId', 'layout'});
        return SetCaptionOverride(
          sheetId(),
          jsonString(map, 'deviceId', max: 128),
          map.containsKey('layout')
              ? CaptionLayout.fromJson(map['layout'])
              : null,
        );
      case 'applyStructureSuggestions':
        fields({'sheetId', 'choices'});
        return ApplyStructureSuggestions(sheetId(), {
          for (final row in jsonList(
            map,
            'choices',
            max: ProjectLimits.maxDevices * 3,
          ).map(
            (v) => jsonObject(
              v,
              Msg.invalidStructureArea,
              allowed: const {'componentId', 'aspect', 'areaId'},
            ),
          ))
            (
              jsonString(row, 'componentId', max: 128),
              jsonEnum(row, 'aspect', StructureAspect.values),
            ): jsonString(row, 'areaId', max: 128),
        });
      case 'moveStructureBranch':
      case 'renameStructureBranch':
        fields({'aspect', 'prefix', 'replacement'});
        final aspects = StructureAspect.values.where(
          (aspect) => aspect.name == jsonString(map, 'aspect', max: 16),
        );
        if (aspects.isEmpty) {
          throw const EcadException(
            Msg.unknownStructureAspect,
            code: 'invalid_command',
          );
        }
        List<String> path(String key) =>
            jsonList(
              map,
              key,
              max: 16,
            ).map((v) => jsonString({'value': v}, 'value', max: 64)).toList();
        if (type == 'moveStructureBranch')
          return MoveStructureBranch(
            aspects.single,
            path('prefix'),
            path('replacement'),
          );
        return RenameStructureBranch(
          aspects.single,
          path('prefix'),
          path('replacement'),
        );
      case 'addTerminalBridge':
        fields({'bridge'});
        return AddTerminalBridge(TerminalBridge.fromJson(map['bridge']));
      case 'removeTerminalBridge':
        fields({'bridge'});
        return RemoveTerminalBridge(TerminalBridge.fromJson(map['bridge']));
      case 'bypassBridgeMember':
        fields({'end'});
        return BypassBridgeMember(BridgeEnd.fromJson(map['end']));
      case 'pairConnectors':
        fields({'pair'});
        return PairConnectors(ConnectorPair.fromJson(map['pair']));
      case 'unpairConnector':
        fields({'componentId'});
        return UnpairConnector(jsonString(map, 'componentId', max: 128));
      case 'addHarness':
        fields({'harness'});
        return AddHarness(WireHarness.fromJson(map['harness']));
      case 'updateHarness':
        fields({'harness'});
        return UpdateHarness(WireHarness.fromJson(map['harness']));
      case 'deleteHarness':
        fields({'harnessId'});
        return DeleteHarness(jsonString(map, 'harnessId', max: 128));
      case 'addTerminalStrip':
        fields({'strip'});
        return AddTerminalStrip(TerminalStrip.fromJson(map['strip']));
      case 'updateTerminalStrip':
        fields({'strip'});
        return UpdateTerminalStrip(TerminalStrip.fromJson(map['strip']));
      case 'arrangeTerminals':
        fields({'projectId', 'baseRevision', 'stripId', 'assignments'});
        return ArrangeTerminals(
          projectId: jsonString(map, 'projectId', max: 128),
          baseRevision: jsonInteger(map, 'baseRevision'),
          stripId: jsonString(map, 'stripId', max: 128),
          assignments: jsonList(
            map,
            'assignments',
            max: ProjectLimits.maxComponents,
          ).map((value) {
            final row = jsonObject(
              value,
              Msg.schemaCommand,
              allowed: const {'componentId', 'number', 'order'},
            );
            return (
              componentId: jsonString(row, 'componentId', max: 128),
              number: jsonString(row, 'number', max: 64),
              order:
                  row.containsKey('order') ? jsonInteger(row, 'order') : null,
            );
          }),
        );
      case 'addArticle':
        fields({'article'});
        return AddArticle(Article.fromJson(map['article']));
      case 'addArticles':
        fields({'articles'});
        return AddArticles(
          jsonList(
            map,
            'articles',
            max: ProjectLimits.maxArticles,
          ).map(Article.fromJson),
        );
      case 'updateArticle':
        fields({'article'});
        return UpdateArticle(Article.fromJson(map['article']));
      case 'deleteArticle':
        fields({'articleId'});
        return DeleteArticle(jsonString(map, 'articleId', max: 128));
      case 'addComponent':
        fields({'component'});
        return AddComponent(Component.fromJson(map['component']));
      case 'setDesignationProfile':
        fields({'profile'});
        return SetDesignationProfile(
          DesignationProfile.fromJson(map['profile']),
        );
      case 'renumberDevices':
        fields({
          'projectId',
          'baseRevision',
          'assignments',
          'start',
          'step',
          'convertProfile',
          'aboveMaximum',
        });
        return RenumberDevices(
          convertProfile: jsonBool(map, 'convertProfile', fallback: false),
          aboveMaximum: jsonBool(map, 'aboveMaximum', fallback: false),
          projectId: jsonString(map, 'projectId', max: 128),
          baseRevision: jsonInteger(map, 'baseRevision'),
          assignments: jsonList(
            map,
            'assignments',
            max: ProjectLimits.maxComponents,
          ).map((value) {
            final row = jsonObject(
              value,
              Msg.schemaCommand,
              allowed: const {'componentId', 'before', 'after'},
            );
            return (
              componentId: jsonString(row, 'componentId', max: 128),
              before: jsonString(row, 'before', max: 4096),
              localDesignation: jsonString(row, 'after', max: 64),
            );
          }),
          start: jsonInteger(map, 'start'),
          step: jsonInteger(map, 'step'),
        );
      case 'updateComponent':
        fields({'component'});
        return UpdateComponent(Component.fromJson(map['component']));
      case 'removeWholeComponent':
        fields({'projectId', 'baseRevision', 'componentId'});
        return RemoveWholeComponent(
          jsonString(map, 'projectId', max: 128),
          jsonInteger(map, 'baseRevision'),
          jsonString(map, 'componentId', max: 128),
        );
      case 'transferFunction':
        fields({
          'projectId',
          'baseRevision',
          'componentId',
          'functionId',
          'targetId',
          'terminals',
        });
        return TransferFunction(
          jsonString(map, 'projectId', max: 128),
          jsonInteger(map, 'baseRevision'),
          jsonString(map, 'componentId', max: 128),
          functionId: jsonString(map, 'functionId', max: 128),
          targetId: jsonString(map, 'targetId', max: 128),
          terminals: jsonStringMap(map['terminals'], 256),
        );
      case 'deleteComponent':
        fields({'componentId'});
        return DeleteComponent(jsonString(map, 'componentId', max: 128));
      case 'setWiringPriority':
        fields({'priority'});
        return SetWiringPriority(
          jsonEnum(map, 'priority', WiringPriority.values),
        );
      case 'setContinuationFormat':
        fields({'format'});
        return SetContinuationFormat(jsonString(map, 'format', max: 200));
      case 'addContinuationLink':
        fields({'link'});
        return AddContinuationLink(ContinuationLink.fromJson(map['link']));
      case 'updateContinuationLink':
        fields({'link'});
        return UpdateContinuationLink(ContinuationLink.fromJson(map['link']));
      case 'deleteContinuationLink':
        fields({'linkId'});
        return DeleteContinuationLink(jsonString(map, 'linkId', max: 128));
      case 'addMountingLayout':
        fields({'layout'});
        return AddMountingLayout(MountingLayout.fromJson(map['layout']));
      case 'updateMountingLayout':
        fields({'layout', 'detachRemovedRails'});
        return UpdateMountingLayout(
          MountingLayout.fromJson(map['layout']),
          detachRemovedRails: jsonBool(
            map,
            'detachRemovedRails',
            fallback: false,
          ),
        );
      case 'deleteMountingLayout':
        fields({'layoutId'});
        return DeleteMountingLayout(jsonString(map, 'layoutId', max: 128));
      case 'addContinuationMarker':
        fields({'copyGroup', 'marker', 'sheetId'});
        return AddContinuationMarker(
          sheetId(),
          ContinuationMarker.fromJson(map['marker']),
          copyGroup: copyGroup(),
        );
      case 'updateContinuationMarker':
        fields({'marker', 'sheetId'});
        return UpdateContinuationMarker(
          sheetId(),
          ContinuationMarker.fromJson(map['marker']),
        );
      case 'deleteContinuationMarker':
        fields({'markerId', 'sheetId'});
        return DeleteContinuationMarker(
          sheetId(),
          jsonString(map, 'markerId', max: 128),
        );
      case 'updateSheet':
        fields({'sheet', 'splitWireIds'});
        final sheet = Sheet.fromJson(map['sheet']);
        final ids = jsonObject(
          map['splitWireIds'] ?? const <String, Object?>{},
          Msg.schemaSplitWireIds,
          allowed: sheet.corners.map((c) => c.id).toSet(),
        );
        return UpdateSheet(
          sheet,
          splitWireIds: {
            for (final corner in sheet.corners)
              corner.id: jsonString(ids, corner.id, max: 128),
          },
        );
      case 'updateWire':
        fields({'wire', 'sheetId'});
        return UpdateWire(sheetId(), Wire.fromJson(map['wire']));
      case 'setSheetLocked':
        fields({'sheetId', 'locked'});
        return SetSheetLocked(sheetId(), jsonBool(map, 'locked'));
      case 'deleteSheet':
        fields({'sheetId'});
        return DeleteSheet(sheetId());
      case 'arrangeSheets':
        fields({'separator', 'sections', 'order'});
        return ArrangeSheets(
          jsonList(
            map,
            'sections',
            max: ProjectLimits.maxPages,
          ).map(SheetSection.fromJson),
          jsonString(map, 'separator', max: 1),
          jsonList(map, 'order', max: ProjectLimits.maxPages).map((value) {
            final row = jsonObject(
              value,
              Msg.schemaSheetPosition,
              allowed: const {'id', 'sectionId', 'number'},
            );
            return (
              id: jsonString(row, 'id', max: 128),
              sectionId: jsonString(row, 'sectionId', max: 128),
              number: jsonString(row, 'number', max: 32),
            );
          }),
        );
      case 'reorderSheets':
        fields({'ids'});
        return ReorderSheets(
          jsonList(
            map,
            'ids',
            max: ProjectLimits.maxPages,
          ).map((v) => jsonString({'id': v}, 'id', max: 128)).toList(),
        );
      case 'setProjectDescription':
        fields({'description'});
        return SetProjectDescription(jsonString(map, 'description', max: 8192));

      case 'addDevice':
        fields({'copyGroup', 'sheetId', 'device'});
        return AddDevice(
          sheetId(),
          Device.fromJson(map['device']),
          copyGroup: copyGroup(),
        );
      case 'moveDevices':
        fields({'sheetId', 'positions'});
        final positions = jsonObject(map['positions'], Msg.schemaPositions);
        if (positions.isEmpty || positions.length > ProjectLimits.maxDevices) {
          throw const EcadException(
            Msg.moveRequires120000DevicePositions,
            code: 'limit_exceeded',
          );
        }
        return MoveDevices(
          sheetId(),
          positions.map(
            (id, point) => MapEntry(
              jsonString({'id': id}, 'id', max: 128),
              Vec2.fromJson(point),
            ),
          ),
        );
      case 'updateDevice':
        fields({'sheetId', 'device'});
        return UpdateDevice(sheetId(), Device.fromJson(map['device']));
      case 'installSymbol':
        fields({'symbol', 'conflict'});
        return InstallSymbol(
          CustomSymbol.fromJson(map['symbol']),
          conflict:
              map['conflict'] == null
                  ? null
                  : jsonEnum(map, 'conflict', LibraryConflict.values),
        );
      case 'removeSymbol':
        fields({'key'});
        return RemoveSymbol(jsonString(map, 'key', max: 128));
      case 'moveSymbolLibrary':
        fields({'library', 'index'});
        return MoveSymbolLibrary(
          jsonString(map, 'library', max: 128),
          jsonInteger(map, 'index', max: ProjectLimits.maxDevices),
        );
      case 'moveSymbol':
        fields({'key', 'index'});
        return MoveSymbol(
          jsonString(map, 'key', max: 128),
          jsonInteger(map, 'index', max: ProjectLimits.maxDevices),
        );
      case 'replaceSymbols':
        fields({'sheetId', 'ids', 'kind', 'wirePrefix', 'snapshot', 'ports'});
        return ReplaceSymbols(
          sheetId(),
          jsonList(
            map,
            'ids',
            max: ProjectLimits.maxDevices,
          ).map((id) => jsonString({'id': id}, 'id', max: 128)),
          jsonEnum(map, 'kind', DeviceKind.values),
          wirePrefix: jsonString(map, 'wirePrefix', max: 100),
          snapshot:
              map['snapshot'] == null
                  ? null
                  : CustomSymbol.fromJson(map['snapshot']),
          ports:
              map.containsKey('ports')
                  ? jsonStringMap(map['ports'], 256)
                  : const {},
        );
      case 'mirrorDevices':
        fields({'sheetId', 'ids'});
        final ids = jsonList(
          map,
          'ids',
          max: ProjectLimits.maxDevices,
        ).map((id) => jsonString({'id': id}, 'id', max: 128));
        return MirrorDevices(sheetId(), ids);
      case 'setReferenceSettings':
        fields({'settings'});
        return SetReferenceSettings(
          ReferenceSettings.fromJson(map['settings']),
        );
      case 'setReferenceOverrides':
        fields({
          'componentId',
          'functionId',
          'componentText',
          'functionText',
          'automaticContactImages',
        });
        bool? flag(String key) =>
            map.containsKey(key) ? jsonBool(map, key) : null;
        return SetReferenceOverrides(
          jsonString(map, 'componentId', max: 128),
          jsonString(map, 'functionId', max: 128),
          componentText: flag('componentText'),
          functionText: flag('functionText'),
          automaticContactImages: flag('automaticContactImages'),
        );
      case 'setPreferredOccurrence':
        fields({'sheetId', 'deviceId'});
        return SetPreferredOccurrence(
          sheetId(),
          jsonString(map, 'deviceId', max: 128),
        );
      case 'setMainFunction':
        fields({'sheetId', 'deviceId'});
        return SetMainFunction(
          sheetId(),
          jsonString(map, 'deviceId', max: 128),
        );
      case 'updateDevices':
        fields({'sheetId', 'devices'});
        final devices =
            jsonList(
              map,
              'devices',
              max: ProjectLimits.maxDevices,
            ).map(Device.fromJson).toList();
        if (devices.isEmpty ||
            devices.map((device) => device.id).toSet().length !=
                devices.length) {
          throw const EcadException(
            Msg.updateRequiresDistinctDeviceIds,
            code: 'invalid_command',
          );
        }
        return UpdateDevices(sheetId(), devices);
      case 'deleteDevices':
        fields({'sheetId', 'ids'});
        final rawIds = jsonList(map, 'ids', max: ProjectLimits.maxDevices);
        final ids =
            rawIds.map((id) => jsonString({'id': id}, 'id', max: 128)).toSet();
        if (ids.isEmpty || ids.length != rawIds.length) {
          throw const EcadException(
            Msg.deleteRequiresDistinctDeviceIds,
            code: 'invalid_command',
          );
        }
        return DeleteDevices(sheetId(), ids);
      case 'refreshLineView':
        fields({
          'projectId',
          'baseRevision',
          'sourceFingerprint',
          'sheetId',
          'sourceId',
          'before',
          'added',
          'updated',
          'removed',
        });
        Iterable<DrawingElement> lines(String key) => jsonList(
          map,
          key,
          max: ProjectLimits.maxGraphics,
        ).map(DrawingElement.fromJson);
        return RefreshLineView._(
          projectId: jsonString(map, 'projectId', max: 128),
          baseRevision: jsonInteger(map, 'baseRevision'),
          fingerprint: jsonString(map, 'sourceFingerprint', max: 64),
          sheetId: sheetId(),
          sourceId: jsonString(map, 'sourceId', max: 128),
          before: lines('before'),
          added: lines('added'),
          updated: lines('updated'),
          removed: jsonList(
            map,
            'removed',
            max: ProjectLimits.maxGraphics,
          ).map((id) => jsonString({'id': id}, 'id', max: 128)),
        );
      case 'addGraphics':
        fields({'sheetId', 'graphics'});
        final graphics = jsonList(
          map,
          'graphics',
          max: ProjectLimits.maxGraphics,
        );
        if (graphics.isEmpty) {
          throw const EcadException(
            Msg.addRequiresAtLeastOneDrawingElement,
            code: 'invalid_command',
          );
        }
        return AddGraphics(
          sheetId(),
          graphics.map(DrawingElement.fromJson).toList(),
        );
      case 'updateGraphic':
        fields({'sheetId', 'graphic'});
        return UpdateGraphic(
          sheetId(),
          DrawingElement.fromJson(map['graphic']),
        );
      case 'updateGraphics':
        fields({'sheetId', 'graphics'});
        final graphics =
            jsonList(
              map,
              'graphics',
              max: ProjectLimits.maxGraphics,
            ).map(DrawingElement.fromJson).toList();
        if (graphics.isEmpty ||
            graphics.map((graphic) => graphic.id).toSet().length !=
                graphics.length) {
          throw const EcadException(
            Msg.updateRequiresDistinctDrawingElementIds,
            code: 'invalid_command',
          );
        }
        return UpdateGraphics(sheetId(), graphics);
      case 'moveGraphics':
        fields({'sheetId', 'positions'});
        final positions = jsonObject(map['positions'], Msg.schemaPositions);
        if (positions.isEmpty || positions.length > ProjectLimits.maxGraphics) {
          throw const EcadException(
            Msg.moveRequiresABoundedNonemptySetOf,
            code: 'limit_exceeded',
          );
        }
        return MoveGraphics(
          sheetId(),
          positions.map(
            (id, point) => MapEntry(
              jsonString({'id': id}, 'id', max: 128),
              Vec2.fromJson(point),
            ),
          ),
        );
      case 'deleteGraphics':
        fields({'sheetId', 'ids'});
        final rawIds = jsonList(map, 'ids', max: ProjectLimits.maxGraphics);
        final ids =
            rawIds.map((id) => jsonString({'id': id}, 'id', max: 128)).toSet();
        if (ids.isEmpty || ids.length != rawIds.length) {
          throw const EcadException(
            Msg.deleteRequiresDistinctDrawingElementIds,
            code: 'invalid_command',
          );
        }
        return DeleteGraphics(sheetId(), ids);
      case 'insertJunction':
        fields({'sheetId', 'corner', 'targets', 'confirmation'});
        final targets = <String, String>{};
        for (final item in jsonList(map, 'targets', max: 2)) {
          final target = jsonObject(
            item,
            Msg.schemaWire,
            allowed: const {'wireId', 'splitWireId'},
          );
          final id = jsonString(target, 'wireId', max: 1024);
          if (targets.containsKey(id))
            throw const EcadException(
              Msg.invalidJunction,
              code: 'invalid_junction',
            );
          targets[id] = jsonString(target, 'splitWireId', max: 128);
        }
        return InsertJunction(
          sheetId(),
          ConnectionCorner.fromJson(map['corner']),
          targets: targets,
          confirmation: jsonString(map, 'confirmation', max: 64),
        );
      case 'addConnectionCorner':
        fields({'copyGroup', 'sheetId', 'corner', 'splitWireId'});
        return AddConnectionCorner(
          sheetId(),
          ConnectionCorner.fromJson(map['corner']),
          splitWireId: jsonString(map, 'splitWireId', max: 128),
          copyGroup: copyGroup(),
        );
      case 'updateConnectionCorner':
        fields({'sheetId', 'corner', 'splitWireId'});
        return UpdateConnectionCorner(
          sheetId(),
          ConnectionCorner.fromJson(map['corner']),
          splitWireId: jsonString(map, 'splitWireId', max: 128),
        );
      case 'deleteConnectionCorner':
        fields({'sheetId', 'cornerId'});
        return DeleteConnectionCorner(
          sheetId(),
          jsonString(map, 'cornerId', max: 128),
        );
      case 'moveIntoWire':
        fields({
          'confirmation',
          'projectId',
          'revision',
          'sheetId',
          'deviceId',
          'position',
          'quarterTurns',
          'wireId',
          'from',
          'to',
          'path',
          'waypoints',
          'segment',
          'entryPort',
          'exitPort',
          'firstWireId',
          'secondWireId',
        });
        return MoveIntoWire(
          WireMoveTarget(
            confirmation: jsonString(map, 'confirmation', max: 64),
            projectId: jsonString(map, 'projectId', max: 128),
            revision: jsonInteger(map, 'revision'),
            sheetId: sheetId(),
            deviceId: jsonString(map, 'deviceId', max: 128),
            position: Vec2.fromJson(map['position']),
            quarterTurns: jsonInteger(map, 'quarterTurns', max: 3),
            wireId: jsonString(map, 'wireId', max: 1024),
            from: WireEndpoint.fromJson(map['from']),
            to: WireEndpoint.fromJson(map['to']),
            path: jsonList(
              map,
              'path',
              max: ProjectLimits.maxPathSegments + 1,
            ).map(Vec2.fromJson),
            waypoints: jsonList(
              map,
              'waypoints',
              max: ProjectLimits.maxWaypoints,
            ).map(Vec2.fromJson),
            segment: jsonInteger(
              map,
              'segment',
              max: ProjectLimits.maxPathSegments,
            ),
            entryPort: jsonString(map, 'entryPort', max: 128),
            exitPort: jsonString(map, 'exitPort', max: 128),
          ),
          firstWireId: jsonString(map, 'firstWireId', max: 128),
          secondWireId: jsonString(map, 'secondWireId', max: 128),
        );
      case 'insertIntoWire':
        fields({
          'sheetId',
          'from',
          'to',
          'device',
          'firstWireId',
          'secondWireId',
        });
        return InsertIntoWire(
          sheetId(),
          from: WireEndpoint.fromJson(map['from']),
          to: WireEndpoint.fromJson(map['to']),
          device: Device.fromJson(map['device']),
          firstWireId: jsonString(map, 'firstWireId', max: 128),
          secondWireId: jsonString(map, 'secondWireId', max: 128),
        );
      case 'connect':
        fields({'sheetId', 'wireId', 'from', 'to', 'via'});
        return Connect(
          sheetId(),
          wireId: jsonString(map, 'wireId', max: 128),
          from: WireEndpoint.fromJson(map['from']),
          to: WireEndpoint.fromJson(map['to']),
          via:
              jsonList(
                map,
                'via',
                max: ProjectLimits.maxWaypoints,
                optional: true,
              ).map(Vec2.fromJson).toList(),
        );
      case 'addWire':
        fields({'sheetId', 'wire'});
        return AddWire(sheetId(), Wire.fromJson(map['wire']));
      case 'deleteWire':
        fields({'sheetId', 'wireId'});
        return DeleteWire(sheetId(), jsonString(map, 'wireId', max: 128));
      case 'deleteWiring':
        fields({'sheetId', 'wireIds', 'cornerIds', 'markerIds'});
        Set<String> readIds(String key, int limit) {
          final values = jsonList(map, key, max: limit, optional: true);
          final ids = {
            for (final id in values) jsonString({'id': id}, 'id', max: 128),
          };
          if (ids.length != values.length) throw DeleteWiring._invalid;
          return ids;
        }
        return DeleteWiring(
          sheetId(),
          wireIds: readIds('wireIds', ProjectLimits.maxWires),
          cornerIds: readIds('cornerIds', ProjectLimits.maxDevices),
          markerIds: readIds('markerIds', ProjectLimits.maxDevices),
        );
      case 'addSheet':
        fields({
          'sheet',
          'copied',
          'articles',
          'components',
          'electricalLinks',
          'terminalStrips',
          'continuationLinks',
        });
        List<Object?> items(String key, int limit) =>
            jsonList(map, key, max: limit, optional: true);
        return AddSheet(
          Sheet.fromJson(map['sheet']),
          copied: jsonBool(map, 'copied', fallback: false),
          articles: items(
            'articles',
            ProjectLimits.maxArticles,
          ).map(Article.fromJson),
          components: items(
            'components',
            ProjectLimits.maxComponents,
          ).map(Component.fromJson),
          electricalLinks:
              map.containsKey('electricalLinks')
                  ? ElectricalLinks.fromJson(map['electricalLinks'])
                  : const ElectricalLinks.empty(),
          terminalStrips: items(
            'terminalStrips',
            ProjectLimits.maxComponents,
          ).map(TerminalStrip.fromJson),
          continuationLinks: items(
            'continuationLinks',
            ProjectLimits.maxDevices,
          ).map(ContinuationLink.fromJson),
        );
      case 'renameSheet':
        fields({'sheetId', 'name'});
        return RenameSheet(sheetId(), jsonString(map, 'name', max: 200));
      case 'setSheetType':
        fields({'sheetId', 'sheetType'});
        return SetSheetType(sheetId(), jsonSheetType(map, 'sheetType'));
      case 'renameProject':
        fields({'name'});
        return RenameProject(jsonString(map, 'name', max: 200));
      default:
        throw EcadException(
          Msg.unknownCommandType(type),
          code: 'invalid_command',
        );
    }
  }
}

sealed class PropertyEdit extends EcadCommand {
  const PropertyEdit();
}

final class SetPropertyBook extends PropertyEdit {
  const SetPropertyBook(this.book);
  final PropertyBook book;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setPropertyBook',
    'book': book.toJson(),
  };
}

typedef PropertyTargetKey = (PropertyScope, String, String?);

final class PropertyTarget {
  const PropertyTarget(this.scope, this.objectId, {this.sheetId});
  final PropertyScope scope;
  final String objectId;
  final String? sheetId;
  PropertyTargetKey get key => (scope, objectId, sheetId);
  Map<String, Object?> toJson() => {
    'scope': scope.name,
    'objectId': objectId,
    if (sheetId != null) 'sheetId': sheetId,
  };
  factory PropertyTarget.fromJson(Map<String, Object?> m) => PropertyTarget(
    jsonEnum(m, 'scope', PropertyScope.values),
    jsonString(m, 'objectId', max: 128),
    sheetId:
        m.containsKey('sheetId') ? jsonString(m, 'sheetId', max: 128) : null,
  );
}

final class WriteProperty extends PropertyEdit {
  const WriteProperty(this.propertyId, this.target, this.value);
  final String propertyId;
  final PropertyTarget target;
  final Object? value;
  @override
  Map<String, Object?> toJson() => {
    'type': 'writeProperty',
    'propertyId': propertyId,
    ...target.toJson(),
    if (value != null) 'value': encodePropertyValue(value!),
  };
}

final class SetCaptionOverride extends PropertyEdit {
  const SetCaptionOverride(this.sheetId, this.deviceId, this.layout);
  final String sheetId, deviceId;
  final CaptionLayout? layout;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setCaptionOverride',
    'sheetId': sheetId,
    'deviceId': deviceId,
    if (layout != null) 'layout': layout!.toJson(),
  };
}

final class ApplyStructureSuggestions extends EcadCommand {
  ApplyStructureSuggestions(
    this.sheetId, [
    Map<(String, StructureAspect), String> choices = const {},
  ]) : choices = Map.unmodifiable(choices);
  final String sheetId;
  final Map<(String, StructureAspect), String> choices;
  @override
  Map<String, Object?> toJson() => {
    'type': 'applyStructureSuggestions',
    'sheetId': sheetId,
    'choices': [
      for (final e in choices.entries)
        {'componentId': e.key.$1, 'aspect': e.key.$2.name, 'areaId': e.value},
    ],
  };
}

final class RenameStructureBranch extends StructureBranchEdit {
  RenameStructureBranch(super.aspect, super.prefix, super.replacement);
}

final class MoveStructureBranch extends StructureBranchEdit {
  MoveStructureBranch(super.aspect, super.prefix, super.replacement);
}

sealed class StructureBranchEdit extends EcadCommand {
  StructureBranchEdit(
    this.aspect,
    List<String> prefix,
    List<String> replacement,
  ) : prefix = List.unmodifiable(prefix),
      replacement = List.unmodifiable(replacement);
  final StructureAspect aspect;
  final List<String> prefix, replacement;
  @override
  Map<String, Object?> toJson() => {
    'type':
        this is MoveStructureBranch
            ? 'moveStructureBranch'
            : 'renameStructureBranch',
    'aspect': aspect.name,
    'prefix': prefix,
    'replacement': replacement,
  };
}

final class AddTerminalBridge extends EcadCommand {
  const AddTerminalBridge(this.bridge);
  final TerminalBridge bridge;
  @override
  Map<String, Object> toJson() => {
    'type': 'addTerminalBridge',
    'bridge': bridge.toJson(),
  };
}

final class RemoveTerminalBridge extends EcadCommand {
  const RemoveTerminalBridge(this.bridge);
  final TerminalBridge bridge;
  @override
  Map<String, Object> toJson() => {
    'type': 'removeTerminalBridge',
    'bridge': bridge.toJson(),
  };
}

final class BypassBridgeMember extends EcadCommand {
  const BypassBridgeMember(this.end);
  final BridgeEnd end;
  @override
  Map<String, Object> toJson() => {
    'type': 'bypassBridgeMember',
    'end': end.toJson(),
  };
}

final class PairConnectors extends EcadCommand {
  const PairConnectors(this.pair);
  final ConnectorPair pair;
  @override
  Map<String, Object> toJson() => {
    'type': 'pairConnectors',
    'pair': pair.toJson(),
  };
}

final class UnpairConnector extends EcadCommand {
  const UnpairConnector(this.componentId);
  final String componentId;
  @override
  Map<String, Object> toJson() => {
    'type': 'unpairConnector',
    'componentId': componentId,
  };
}

final class AddHarness extends EcadCommand {
  const AddHarness(this.harness);
  final WireHarness harness;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addHarness',
    'harness': harness.toJson(),
  };
}

final class UpdateHarness extends EcadCommand {
  const UpdateHarness(this.harness);
  final WireHarness harness;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateHarness',
    'harness': harness.toJson(),
  };
}

final class DeleteHarness extends EcadCommand {
  const DeleteHarness(this.harnessId);
  final String harnessId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteHarness',
    'harnessId': harnessId,
  };
}

class AddTerminalStrip extends EcadCommand {
  const AddTerminalStrip(this.strip);
  final TerminalStrip strip;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addTerminalStrip',
    'strip': strip.toJson(),
  };
}

class UpdateTerminalStrip extends EcadCommand {
  const UpdateTerminalStrip(this.strip);
  final TerminalStrip strip;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateTerminalStrip',
    'strip': strip.toJson(),
  };
}

class AddDevice extends EcadCommand {
  const AddDevice(this.sheetId, this.device, {this.copyGroup});
  final String sheetId;
  final String? copyGroup;
  final Device device;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addDevice',
    'sheetId': sheetId,
    if (copyGroup != null) 'copyGroup': copyGroup,
    'device': device.toJson(),
  };
}

class MoveDevices extends EcadCommand {
  MoveDevices(this.sheetId, Map<String, Vec2> positions)
    : positions = Map.unmodifiable(positions);
  final String sheetId;
  final Map<String, Vec2> positions;
  @override
  Map<String, Object?> toJson() => {
    'type': 'moveDevices',
    'sheetId': sheetId,
    'positions': positions.map((id, point) => MapEntry(id, point.toJson())),
  };
}

enum LibraryConflict { keep, replace }

final class InstallSymbol extends EcadCommand {
  const InstallSymbol(this.symbol, {this.conflict});
  final CustomSymbol symbol;
  final LibraryConflict? conflict;
  @override
  Map<String, Object?> toJson() => {
    'type': 'installSymbol',
    'symbol': symbol.toJson(),
    if (conflict != null) 'conflict': conflict!.name,
  };
}

final class RemoveSymbol extends EcadCommand {
  const RemoveSymbol(this.key);
  final String key;
  @override
  Map<String, Object?> toJson() => {'type': 'removeSymbol', 'key': key};
}

final class MoveSymbolLibrary extends EcadCommand {
  const MoveSymbolLibrary(this.library, this.index);
  final String library;
  final int index;
  @override
  Map<String, Object?> toJson() => {
    'type': 'moveSymbolLibrary',
    'library': library,
    'index': index,
  };
}

final class MoveSymbol extends EcadCommand {
  const MoveSymbol(this.key, this.index);
  final String key;
  final int index;
  @override
  Map<String, Object?> toJson() => {
    'type': 'moveSymbol',
    'key': key,
    'index': index,
  };
}

class ReplaceSymbols extends EcadCommand {
  ReplaceSymbols(
    this.sheetId,
    Iterable<String> ids,
    this.kind, {
    this.snapshot,
    Map<String, String> ports = const {},
    String? wirePrefix,
  }) : ports = Map.unmodifiable(ports),
       ids = List.unmodifiable(ids),
       wirePrefix = wirePrefix ?? newId('wire') {
    if (this.ids.isEmpty ||
        this.ids.toSet().length != this.ids.length ||
        this.ids.length > ProjectLimits.maxDevices) {
      throw const EcadException(
        Msg.updateRequiresDistinctDeviceIds,
        code: 'invalid_command',
      );
    }
    if (this.wirePrefix.length > 100 ||
        !ProjectLimits.identifier.hasMatch(this.wirePrefix)) {
      throw EcadException(
        Msg.invalidIdentifier(this.wirePrefix),
        code: 'invalid_id',
      );
    }
  }
  final String sheetId;
  final List<String> ids;
  final DeviceKind kind;
  final CustomSymbol? snapshot;
  final Map<String, String> ports;
  final String wirePrefix;

  @override
  Map<String, Object?> toJson() => {
    'type': 'replaceSymbols',
    'sheetId': sheetId,
    'ids': ids,
    'kind': kind.name,
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
    if (ports.isNotEmpty) 'ports': ports,
    'wirePrefix': wirePrefix,
  };
}

class MirrorDevices extends EcadCommand {
  MirrorDevices(this.sheetId, Iterable<String> ids)
    : ids = List.unmodifiable(ids) {
    if (this.ids.isEmpty || this.ids.toSet().length != this.ids.length) {
      throw const EcadException(
        Msg.updateRequiresDistinctDeviceIds,
        code: 'invalid_command',
      );
    }
  }
  final String sheetId;
  final List<String> ids;
  @override
  Map<String, Object?> toJson() => {
    'type': 'mirrorDevices',
    'sheetId': sheetId,
    'ids': ids,
  };
}

class SetReferenceSettings extends EcadCommand {
  const SetReferenceSettings(this.settings);
  final ReferenceSettings settings;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setReferenceSettings',
    'settings': settings.toJson(),
  };
}

class SetReferenceOverrides extends EcadCommand {
  const SetReferenceOverrides(
    this.componentId,
    this.functionId, {
    this.componentText,
    this.functionText,
    this.automaticContactImages,
  });
  final String componentId, functionId;
  final bool? componentText, functionText, automaticContactImages;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setReferenceOverrides',
    'componentId': componentId,
    'functionId': functionId,
    if (componentText != null) 'componentText': componentText,
    if (functionText != null) 'functionText': functionText,
    if (automaticContactImages != null)
      'automaticContactImages': automaticContactImages,
  };
}

class SetPreferredOccurrence extends EcadCommand {
  const SetPreferredOccurrence(this.sheetId, this.deviceId);
  final String sheetId;
  final String deviceId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setPreferredOccurrence',
    'sheetId': sheetId,
    'deviceId': deviceId,
  };
}

class SetMainFunction extends EcadCommand {
  const SetMainFunction(this.sheetId, this.deviceId);
  final String sheetId;
  final String deviceId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setMainFunction',
    'sheetId': sheetId,
    'deviceId': deviceId,
  };
}

class UpdateDevice extends EcadCommand {
  const UpdateDevice(this.sheetId, this.device);
  final String sheetId;
  final Device device;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateDevice',
    'sheetId': sheetId,
    'device': device.toJson(),
  };
}

/// Replaces many existing devices in one step, such as a rotated selection.
class UpdateDevices extends EcadCommand {
  UpdateDevices(this.sheetId, List<Device> devices)
    : devices = List.unmodifiable(devices);
  final String sheetId;
  final List<Device> devices;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateDevices',
    'sheetId': sheetId,
    'devices': devices.map((device) => device.toJson()).toList(),
  };
}

class DeleteDevices extends EcadCommand {
  DeleteDevices(this.sheetId, Set<String> ids) : ids = Set.unmodifiable(ids);
  final String sheetId;
  final Set<String> ids;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteDevices',
    'sheetId': sheetId,
    'ids': ids.toList(),
  };
}

class AddWire extends EcadCommand {
  const AddWire(this.sheetId, this.wire);
  final String sheetId;
  final Wire wire;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addWire',
    'sheetId': sheetId,
    'wire': wire.toJson(),
  };
}

class WireMoveTarget {
  WireMoveTarget({
    required this.confirmation,
    required this.projectId,
    required this.revision,
    required this.sheetId,
    required this.deviceId,
    required this.position,
    required this.quarterTurns,
    required this.wireId,
    required this.from,
    required this.to,
    required Iterable<Vec2> path,
    required Iterable<Vec2> waypoints,
    required this.segment,
    required this.entryPort,
    required this.exitPort,
  }) : path = List.unmodifiable(path),
       waypoints = List.unmodifiable(waypoints);

  final String confirmation;
  final String projectId, sheetId, deviceId, wireId;
  final int revision;
  final Vec2 position;
  final int quarterTurns;
  final WireEndpoint from, to;
  final List<Vec2> path, waypoints;
  final int segment;
  final String entryPort, exitPort;

  bool matches(WireMoveTarget? other) {
    bool samePoints(List<Vec2> a, List<Vec2> b) =>
        a.length == b.length && a.indexed.every((p) => p.$2 == b[p.$1]);
    return other != null &&
        confirmation == other.confirmation &&
        projectId == other.projectId &&
        revision == other.revision &&
        sheetId == other.sheetId &&
        deviceId == other.deviceId &&
        position == other.position &&
        quarterTurns == other.quarterTurns &&
        wireId == other.wireId &&
        from == other.from &&
        to == other.to &&
        entryPort == other.entryPort &&
        exitPort == other.exitPort &&
        segment == other.segment &&
        samePoints(path, other.path) &&
        samePoints(waypoints, other.waypoints);
  }
}

class MoveIntoWire extends EcadCommand {
  MoveIntoWire(this.target, {String? firstWireId, String? secondWireId})
    : firstWireId = firstWireId ?? newId('wire'),
      secondWireId = secondWireId ?? newId('wire');

  final WireMoveTarget target;
  final String firstWireId, secondWireId;

  @override
  Map<String, Object?> toJson() => {
    'type': 'moveIntoWire',
    'confirmation': target.confirmation,
    'projectId': target.projectId,
    'revision': target.revision,
    'sheetId': target.sheetId,
    'deviceId': target.deviceId,
    'position': target.position.toJson(),
    'quarterTurns': target.quarterTurns,
    'wireId': target.wireId,
    'from': target.from.toJson(),
    'to': target.to.toJson(),
    'path': target.path.map((p) => p.toJson()).toList(),
    'waypoints': target.waypoints.map((p) => p.toJson()).toList(),
    'segment': target.segment,
    'entryPort': target.entryPort,
    'exitPort': target.exitPort,
    'firstWireId': firstWireId,
    'secondWireId': secondWireId,
  };
}

class InsertIntoWire extends EcadCommand {
  InsertIntoWire(
    this.sheetId, {
    required this.from,
    required this.to,
    required this.device,
    String? firstWireId,
    String? secondWireId,
  }) : firstWireId = firstWireId ?? newId('wire'),
       secondWireId = secondWireId ?? newId('wire');
  final String sheetId;
  final WireEndpoint from, to;
  final Device device;
  final String firstWireId, secondWireId;

  @override
  Map<String, Object?> toJson() => {
    'type': 'insertIntoWire',
    'sheetId': sheetId,
    'from': from.toJson(),
    'to': to.toJson(),
    'device': device.toJson(),
    'firstWireId': firstWireId,
    'secondWireId': secondWireId,
  };
}

class Connect extends AddWire {
  factory Connect.fromAutomatic(EcadProject project, Sheet sheet, Wire wire) {
    if (!identical(project.sheetById(sheet.id), sheet) ||
        !AutoConnect.automaticWires(sheet).contains(wire)) {
      throw const EcadException(
        Msg.schematicPreviewChanged,
        code: 'stale_preview',
      );
    }
    final base = 'wire_${sha256.convert(utf8.encode(wire.id))}';
    final used = projectIds(project).toSet();
    var id = base;
    for (var suffix = 2; used.contains(id); suffix++) {
      id = '${base}_$suffix';
    }
    return Connect(sheet.id, from: wire.from, to: wire.to, wireId: id);
  }

  Connect(
    String sheetId, {
    required WireEndpoint from,
    required WireEndpoint to,
    List<Vec2> via = const [],
    String? wireId,
  }) : super(
         sheetId,
         Wire(id: wireId ?? newId('wire'), from: from, to: to, waypoints: via),
       );

  @override
  Map<String, Object?> toJson() => {
    'type': 'connect',
    'sheetId': sheetId,
    'wireId': wire.id,
    'from': wire.from.toJson(),
    'to': wire.to.toJson(),
    if (wire.waypoints.isNotEmpty)
      'via': wire.waypoints.map((p) => p.toJson()).toList(),
  };
}

final class RefreshLineView extends EcadCommand {
  RefreshLineView({
    required EcadProject project,
    required String sheetId,
    required String sourceId,
    required Iterable<DrawingElement> before,
    required Iterable<DrawingElement> added,
    required Iterable<DrawingElement> updated,
    required Iterable<String> removed,
  }) : this._(
         projectId: project.id,
         baseRevision: project.revision,
         project: project,
         sheetId: sheetId,
         sourceId: sourceId,
         before: before,
         added: added,
         updated: updated,
         removed: removed,
       );

  RefreshLineView._({
    required this.projectId,
    required this.baseRevision,
    required this.sheetId,
    required this.sourceId,
    EcadProject? project,
    String? fingerprint,
    required Iterable<DrawingElement> before,
    required Iterable<DrawingElement> added,
    required Iterable<DrawingElement> updated,
    required Iterable<String> removed,
  }) : _project = project,
       _stored = fingerprint,
       before = List.unmodifiable(before),
       added = List.unmodifiable(added),
       updated = List.unmodifiable(updated),
       removed = List.unmodifiable(removed);

  final String projectId, sheetId, sourceId;
  final int baseRevision;
  final List<DrawingElement> before, added, updated;
  final List<String> removed;
  final EcadProject? _project;
  final String? _stored;

  // Only an exported transaction loses the identity of the immutable snapshot.
  late final String sourceFingerprint = _stored ?? _fingerprint(_project!);

  static String _fingerprint(EcadProject project) {
    late Digest result;
    final sink = sha256.startChunkedConversion(
      ChunkedConversionSink<Digest>.withCallback(
        (chunks) => result = chunks.single,
      ),
    );
    JsonUtf8Encoder().startChunkedConversion(sink)
      ..add(canonicalJson(project.toJson()))
      ..close();
    return result.toString();
  }

  bool matchesSource(EcadProject project) =>
      identical(_project, project) ||
      sourceFingerprint == _fingerprint(project);

  bool matchesLine(int index, DrawingElement line) =>
      identical(before[index], line) ||
      jsonEncode(before[index]) == jsonEncode(line);

  int get count => added.length + updated.length + removed.length;

  @override
  Map<String, Object?> toJson() => {
    'type': 'refreshLineView',
    'projectId': projectId,
    'baseRevision': baseRevision,
    'sourceFingerprint': sourceFingerprint,
    'sheetId': sheetId,
    'sourceId': sourceId,
    'before': [for (final g in before) g.toJson()],
    'added': [for (final g in added) g.toJson()],
    'updated': [for (final g in updated) g.toJson()],
    'removed': removed,
  };
}

class AddGraphics extends EcadCommand {
  AddGraphics(this.sheetId, List<DrawingElement> graphics)
    : graphics = List.unmodifiable(graphics);
  final String sheetId;
  final List<DrawingElement> graphics;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addGraphics',
    'sheetId': sheetId,
    'graphics': graphics.map((graphic) => graphic.toJson()).toList(),
  };
}

class UpdateGraphic extends EcadCommand {
  const UpdateGraphic(this.sheetId, this.graphic);
  final String sheetId;
  final DrawingElement graphic;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateGraphic',
    'sheetId': sheetId,
    'graphic': graphic.toJson(),
  };
}

class MoveGraphics extends EcadCommand {
  MoveGraphics(this.sheetId, Map<String, Vec2> positions)
    : positions = Map.unmodifiable(positions);
  final String sheetId;
  final Map<String, Vec2> positions;
  @override
  Map<String, Object?> toJson() => {
    'type': 'moveGraphics',
    'sheetId': sheetId,
    'positions': positions.map((id, point) => MapEntry(id, point.toJson())),
  };
}

/// Replaces many existing graphics without changing their drawing order.
class UpdateGraphics extends EcadCommand {
  UpdateGraphics(this.sheetId, List<DrawingElement> graphics)
    : graphics = List.unmodifiable(graphics);
  final String sheetId;
  final List<DrawingElement> graphics;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateGraphics',
    'sheetId': sheetId,
    'graphics': graphics.map((graphic) => graphic.toJson()).toList(),
  };
}

class DeleteGraphics extends EcadCommand {
  DeleteGraphics(this.sheetId, Set<String> ids) : ids = Set.unmodifiable(ids);
  final String sheetId;
  final Set<String> ids;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteGraphics',
    'sheetId': sheetId,
    'ids': ids.toList(),
  };
}

class DeleteWire extends EcadCommand {
  const DeleteWire(this.sheetId, this.wireId);
  final String sheetId;
  final String wireId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteWire',
    'sheetId': sheetId,
    'wireId': wireId,
  };
}

class DeleteWiring extends EcadCommand {
  DeleteWiring(
    this.sheetId, {
    Set<String> wireIds = const {},
    Set<String> cornerIds = const {},
    Set<String> markerIds = const {},
  }) : wireIds = Set.unmodifiable(wireIds),
       cornerIds = Set.unmodifiable(cornerIds),
       markerIds = Set.unmodifiable(markerIds) {
    final count = wireIds.length + cornerIds.length + markerIds.length;
    if (count == 0 ||
        wireIds.length > ProjectLimits.maxWires ||
        cornerIds.length > ProjectLimits.maxDevices ||
        markerIds.length > ProjectLimits.maxDevices ||
        {...wireIds, ...cornerIds, ...markerIds}.length != count) {
      throw _invalid;
    }
  }
  static const _invalid = EcadException(
    Msg.invalidWiringSelection,
    code: 'invalid_command',
  );
  final String sheetId;
  final Set<String> wireIds, cornerIds, markerIds;

  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteWiring',
    'sheetId': sheetId,
    if (wireIds.isNotEmpty) 'wireIds': wireIds.toList(),
    if (cornerIds.isNotEmpty) 'cornerIds': cornerIds.toList(),
    if (markerIds.isNotEmpty) 'markerIds': markerIds.toList(),
  };
}

class AddSheet extends EcadCommand {
  AddSheet(
    this.sheet, {
    this.copied = false,
    Iterable<Article> articles = const [],
    Iterable<Component> components = const [],
    this.electricalLinks = const ElectricalLinks.empty(),
    Iterable<TerminalStrip> terminalStrips = const [],
    Iterable<ContinuationLink> continuationLinks = const [],
  }) : articles = List.unmodifiable(articles),
       components = List.unmodifiable(components),
       terminalStrips = List.unmodifiable(terminalStrips),
       continuationLinks = List.unmodifiable(continuationLinks);

  final Sheet sheet;
  final bool copied;
  final List<Article> articles;
  final List<Component> components;
  final ElectricalLinks electricalLinks;
  final List<TerminalStrip> terminalStrips;
  final List<ContinuationLink> continuationLinks;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addSheet',
    'sheet': sheet.toJson(),
    if (copied) 'copied': true,
    if (articles.isNotEmpty)
      'articles': articles.map((a) => a.toJson()).toList(),
    if (components.isNotEmpty)
      'components': components.map((c) => c.toJson()).toList(),
    if (!electricalLinks.isEmpty) 'electricalLinks': electricalLinks.toJson(),
    if (terminalStrips.isNotEmpty)
      'terminalStrips': terminalStrips.map((s) => s.toJson()).toList(),
    if (continuationLinks.isNotEmpty)
      'continuationLinks': continuationLinks.map((l) => l.toJson()).toList(),
  };
}

class RenameSheet extends EcadCommand {
  const RenameSheet(this.sheetId, this.name);
  final String sheetId;
  final String name;
  @override
  Map<String, Object?> toJson() => {
    'type': 'renameSheet',
    'sheetId': sheetId,
    'name': name,
  };
}

class SetSheetType extends EcadCommand {
  const SetSheetType(this.sheetId, this.sheetType);
  final String sheetId;
  final SheetType sheetType;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setSheetType',
    'sheetId': sheetId,
    'sheetType': sheetType.name,
  };
}

class RenameProject extends EcadCommand {
  const RenameProject(this.name);
  final String name;
  @override
  Map<String, Object?> toJson() => {'type': 'renameProject', 'name': name};
}

List<EcadCommand> decodeCommands(Object? value) {
  if (value is! List ||
      value.isEmpty ||
      value.length > ProjectLimits.maxCommands) {
    throw const EcadException(
      Msg.commandBatchMustContain11000Commands,
      code: 'limit_exceeded',
    );
  }
  return List.unmodifiable(value.map(EcadCommand.fromJson));
}

class AddArticle extends EcadCommand {
  const AddArticle(this.article);
  final Article article;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addArticle',
    'article': article.toJson(),
  };
}

class AddArticles extends EcadCommand {
  AddArticles(Iterable<Article> values) : articles = List.unmodifiable(values) {
    if (articles.isEmpty || articles.length > ProjectLimits.maxArticles) {
      throw const EcadException(
        Msg.projectExceedsDomainCollectionLimits,
        code: 'limit_exceeded',
      );
    }
  }

  final List<Article> articles;

  @override
  Map<String, Object?> toJson() => {
    'type': 'addArticles',
    'articles': articles.map((item) => item.toJson()).toList(),
  };
}

class UpdateArticle extends EcadCommand {
  const UpdateArticle(this.article);
  final Article article;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateArticle',
    'article': article.toJson(),
  };
}

class DeleteArticle extends EcadCommand {
  const DeleteArticle(this.articleId);
  final String articleId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteArticle',
    'articleId': articleId,
  };
}

class AddComponent extends EcadCommand {
  const AddComponent(this.component);
  final Component component;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addComponent',
    'component': component.toJson(),
  };
}

typedef TerminalPosition = ({String componentId, String number, int? order});

final class ArrangeTerminals extends EcadCommand {
  ArrangeTerminals({
    required this.projectId,
    required this.baseRevision,
    required this.stripId,
    required Iterable<TerminalPosition> assignments,
  }) : assignments = List.unmodifiable(assignments);

  final String projectId, stripId;
  final int baseRevision;
  final List<TerminalPosition> assignments;

  @override
  Map<String, Object?> toJson() => {
    'type': 'arrangeTerminals',
    'projectId': projectId,
    'baseRevision': baseRevision,
    'stripId': stripId,
    'assignments': [
      for (final a in assignments)
        {
          'componentId': a.componentId,
          'number': a.number,
          if (a.order != null) 'order': a.order,
        },
    ],
  };
}

typedef DeviceNumberAssignment =
    ({String componentId, String before, String localDesignation});

final class SetDesignationProfile extends EcadCommand {
  const SetDesignationProfile(this.profile);
  final DesignationProfile profile;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setDesignationProfile',
    'profile': profile.toJson(),
  };
}

final class RenumberWires extends EcadCommand {
  RenumberWires({
    required this.projectId,
    required this.baseRevision,
    required this.series,
    required Iterable<FixedWireNumber> fixed,
  }) : fixed = List.unmodifiable([
         for (final pin in fixed)
           (wireId: pin.wireId, number: printedIdentifier(pin.number)),
       ]);
  final String projectId;
  final int baseRevision;
  final WireNumberSeries series;
  final List<FixedWireNumber> fixed;
  @override
  Map<String, Object> toJson() => {
    'type': 'renumberWires',
    'projectId': projectId,
    'baseRevision': baseRevision,
    'series': series.toJson(),
    'fixed': [
      for (final f in fixed) {'wireId': f.wireId, 'number': f.number},
    ],
  };
}

final class SetWireNumberVisibility extends EcadCommand {
  const SetWireNumberVisibility(this.visible);
  final bool visible;
  @override
  Map<String, Object> toJson() => {
    'type': 'setWireNumberVisibility',
    'visible': visible,
  };
}

final class MoveWireNumber extends EcadCommand {
  const MoveWireNumber(this.wireId, this.offset);
  final String wireId;
  final Vec2? offset;
  @override
  Map<String, Object?> toJson() => {
    'type': 'moveWireNumber',
    'wireId': wireId,
    'offset': offset?.toJson(),
  };
}

final class ClearWireNumbers extends EcadCommand {
  const ClearWireNumbers();
  @override
  Map<String, Object> toJson() => {'type': 'clearWireNumbers'};
}

final class EndWireMove extends EcadCommand {
  const EndWireMove();
  @override
  Map<String, Object> toJson() => {'type': 'endWireMove'};
}

final class NumberPastedWires extends EcadCommand {
  const NumberPastedWires();
  @override
  Map<String, Object> toJson() => {'type': 'numberPastedWires'};
}

final class RenumberDevices extends EcadCommand {
  RenumberDevices({
    required this.projectId,
    required this.baseRevision,
    required Iterable<DeviceNumberAssignment> assignments,
    this.convertProfile = false,
    this.aboveMaximum = false,
    required this.start,
    required this.step,
  }) : assignments = List.unmodifiable(assignments);

  final String projectId;
  final int baseRevision, start, step;
  final List<DeviceNumberAssignment> assignments;
  final bool convertProfile, aboveMaximum;
  Iterable<String> get componentIds =>
      assignments.map((row) => row.componentId);

  @override
  Map<String, Object?> toJson() => {
    'type': 'renumberDevices',
    'convertProfile': convertProfile,
    'aboveMaximum': aboveMaximum,
    'projectId': projectId,
    'baseRevision': baseRevision,
    'assignments': [
      for (final row in assignments)
        {
          'componentId': row.componentId,
          'before': row.before,
          'after': row.localDesignation,
        },
    ],
    'start': start,
    'step': step,
  };
}

class UpdateComponent extends EcadCommand {
  const UpdateComponent(this.component);
  final Component component;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateComponent',
    'component': component.toJson(),
  };
}

sealed class ComponentOperation extends EcadCommand {
  const ComponentOperation(this.projectId, this.baseRevision, this.componentId);
  final String projectId, componentId;
  final int baseRevision;

  @override
  Map<String, Object?> toJson() => {
    'projectId': projectId,
    'baseRevision': baseRevision,
    'componentId': componentId,
  };
}

final class RemoveWholeComponent extends ComponentOperation {
  const RemoveWholeComponent(
    super.projectId,
    super.baseRevision,
    super.componentId,
  );
  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(),
    'type': 'removeWholeComponent',
  };
}

final class TransferFunction extends ComponentOperation {
  TransferFunction(
    super.projectId,
    super.baseRevision,
    super.componentId, {
    required this.functionId,
    required this.targetId,
    required Map<String, String> terminals,
  }) : terminals = Map.unmodifiable(terminals);
  final String functionId, targetId;
  final Map<String, String> terminals;
  @override
  Map<String, Object?> toJson() => {
    ...super.toJson(),
    'type': 'transferFunction',
    'functionId': functionId,
    'targetId': targetId,
    'terminals': terminals,
  };
}

class DeleteComponent extends EcadCommand {
  const DeleteComponent(this.componentId);
  final String componentId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteComponent',
    'componentId': componentId,
  };
}

class SetWiringPriority extends EcadCommand {
  const SetWiringPriority(this.priority);
  final WiringPriority priority;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setWiringPriority',
    'priority': priority.name,
  };
}

class SetContinuationFormat extends EcadCommand {
  const SetContinuationFormat(this.format);
  final String format;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setContinuationFormat',
    'format': format,
  };
}

class AddContinuationLink extends EcadCommand {
  const AddContinuationLink(this.link);
  final ContinuationLink link;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addContinuationLink',
    'link': link.toJson(),
  };
}

class UpdateContinuationLink extends EcadCommand {
  const UpdateContinuationLink(this.link);
  final ContinuationLink link;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateContinuationLink',
    'link': link.toJson(),
  };
}

class DeleteContinuationLink extends EcadCommand {
  const DeleteContinuationLink(this.linkId);
  final String linkId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteContinuationLink',
    'linkId': linkId,
  };
}

class AddMountingLayout extends EcadCommand {
  const AddMountingLayout(this.layout);
  final MountingLayout layout;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addMountingLayout',
    'layout': layout.toJson(),
  };
}

class UpdateMountingLayout extends EcadCommand {
  const UpdateMountingLayout(this.layout, {this.detachRemovedRails = false});
  final MountingLayout layout;
  final bool detachRemovedRails;

  MountingLayout resolve(MountingLayout previous) {
    if (previous.rails.isEmpty || previous.placements.isEmpty) return layout;
    final next = {for (final rail in layout.rails) rail.id: rail};
    final shifts = <String, Vec2?>{};
    for (final old in previous.rails) {
      final rail = next[old.id];
      if (rail == null) {
        shifts[old.id] = null;
      } else if (rail.startMm != old.startMm) {
        shifts[old.id] = rail.startMm - old.startMm;
      }
    }
    if (shifts.isEmpty) return layout;

    final positions = {for (final (i, p) in layout.placements.indexed) p.id: i};
    final result = layout.placements.toList();
    for (final old in previous.placements) {
      if (!shifts.containsKey(old.railId)) continue;
      final delta = shifts[old.railId];
      if (delta == null && !detachRemovedRails) {
        throw const EcadException(
          Msg.railDetachRequired,
          code: 'rail_detach_required',
        );
      }
      final index = positions[old.id];
      final item = index == null ? null : result[index];
      final target =
          delta != null
              ? old.centerMm + delta
              : item != null && item.railId == null
              ? item.centerMm
              : old.centerMm;
      // A saved preview may already contain the translated centre.
      if (item == null ||
          item.componentId != old.componentId ||
          item.railId != old.railId && (delta != null || item.railId != null) ||
          item.centerMm != old.centerMm && item.centerMm != target) {
        throw const EcadException(
          Msg.railMoveConflict,
          code: 'rail_move_conflict',
        );
      }
      result[index!] = item.copyWith(
        centerMm: target,
        railId: delta == null ? null : old.railId,
      );
    }
    return layout.copyWith(placements: result);
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'updateMountingLayout',
    'layout': layout.toJson(),
    if (detachRemovedRails) 'detachRemovedRails': true,
  };
}

class DeleteMountingLayout extends EcadCommand {
  const DeleteMountingLayout(this.layoutId);
  final String layoutId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteMountingLayout',
    'layoutId': layoutId,
  };
}

class AddContinuationMarker extends EcadCommand {
  const AddContinuationMarker(this.sheetId, this.marker, {this.copyGroup});
  final String sheetId;
  final String? copyGroup;
  final ContinuationMarker marker;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addContinuationMarker',
    'sheetId': sheetId,
    if (copyGroup != null) 'copyGroup': copyGroup,
    'marker': marker.toJson(),
  };
}

class UpdateContinuationMarker extends EcadCommand {
  const UpdateContinuationMarker(this.sheetId, this.marker);
  final String sheetId;
  final ContinuationMarker marker;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateContinuationMarker',
    'sheetId': sheetId,
    'marker': marker.toJson(),
  };
}

class DeleteContinuationMarker extends EcadCommand {
  const DeleteContinuationMarker(this.sheetId, this.markerId);
  final String sheetId;
  final String markerId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteContinuationMarker',
    'sheetId': sheetId,
    'markerId': markerId,
  };
}

class UpdateSheet extends EcadCommand {
  UpdateSheet(this.sheet, {Map<String, String>? splitWireIds})
    : splitWireIds = Map.unmodifiable({
        for (final corner in sheet.corners)
          corner.id: splitWireIds?[corner.id] ?? newId('wire'),
      });
  final Sheet sheet;
  final Map<String, String> splitWireIds;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateSheet',
    if (splitWireIds.isNotEmpty) 'splitWireIds': splitWireIds,
    'sheet': sheet.toJson(),
  };
}

class UpdateWire extends EcadCommand {
  const UpdateWire(this.sheetId, this.wire);
  final String sheetId;
  final Wire wire;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateWire',
    'sheetId': sheetId,
    'wire': wire.toJson(),
  };
}

class SetSheetLocked extends EcadCommand {
  const SetSheetLocked(this.sheetId, this.locked);
  final String sheetId;
  final bool locked;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setSheetLocked',
    'sheetId': sheetId,
    'locked': locked,
  };
}

class DeleteSheet extends EcadCommand {
  const DeleteSheet(this.sheetId);
  final String sheetId;
  @override
  Map<String, Object?> toJson() => {'type': 'deleteSheet', 'sheetId': sheetId};
}

typedef SheetPosition = ({String id, String sectionId, String number});

class ArrangeSheets extends EcadCommand {
  ArrangeSheets(
    Iterable<SheetSection> sections,
    this.separator,
    Iterable<SheetPosition> order,
  ) : sections = List.unmodifiable(sections),
      order = List.unmodifiable(order);

  final List<SheetSection> sections;
  final String separator;
  final List<SheetPosition> order;

  bool changes(EcadProject project) {
    if (separator != project.pageSeparator ||
        order.length != project.pages.length ||
        sections.length != project.sections.length)
      return true;
    for (final (i, row) in order.indexed) {
      final page = project.pages[i];
      if (row.id != page.id ||
          row.sectionId != page.sectionId ||
          row.number != page.number)
        return true;
    }
    for (final (i, a) in sections.indexed) {
      final b = project.sections[i];
      if (a.id != b.id ||
          a.number != b.number ||
          a.name != b.name ||
          a.parentId != b.parentId)
        return true;
    }
    return false;
  }

  @override
  Map<String, Object?> toJson() => {
    'type': 'arrangeSheets',
    'sections': [for (final s in sections) s.toJson()],
    'separator': separator,
    'order': [
      for (final row in order)
        {'id': row.id, 'sectionId': row.sectionId, 'number': row.number},
    ],
  };
}

class ReorderSheets extends EcadCommand {
  ReorderSheets(List<String> ids) : ids = List.unmodifiable(ids);
  final List<String> ids;
  @override
  Map<String, Object?> toJson() => {'type': 'reorderSheets', 'ids': ids};
}

class SetProjectDescription extends EcadCommand {
  const SetProjectDescription(this.description);
  final String description;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setProjectDescription',
    'description': description,
  };
}

class InsertJunction extends EcadCommand {
  InsertJunction(
    this.sheetId,
    this.corner, {
    required Map<String, String> targets,
    required this.confirmation,
  }) : targets = Map.unmodifiable(targets);

  final String sheetId, confirmation;
  final ConnectionCorner corner;
  final Map<String, String> targets;

  @override
  Map<String, Object?> toJson() => {
    'type': 'insertJunction',
    'sheetId': sheetId,
    'corner': corner.toJson(),
    'targets': [
      for (final entry in targets.entries)
        {'wireId': entry.key, 'splitWireId': entry.value},
    ],
    'confirmation': confirmation,
  };
}

class AddConnectionCorner extends EcadCommand {
  AddConnectionCorner(
    this.sheetId,
    this.corner, {
    String? splitWireId,
    this.copyGroup,
  }) : splitWireId = splitWireId ?? newId('wire');
  final String splitWireId;
  final String sheetId;
  final String? copyGroup;
  final ConnectionCorner corner;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addConnectionCorner',
    'sheetId': sheetId,
    if (copyGroup != null) 'copyGroup': copyGroup,
    'corner': corner.toJson(),
    'splitWireId': splitWireId,
  };
}

class UpdateConnectionCorner extends EcadCommand {
  UpdateConnectionCorner(this.sheetId, this.corner, {String? splitWireId})
    : splitWireId = splitWireId ?? newId('wire');
  final String splitWireId;
  final String sheetId;
  final ConnectionCorner corner;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateConnectionCorner',
    'sheetId': sheetId,
    'corner': corner.toJson(),
    'splitWireId': splitWireId,
  };
}

class DeleteConnectionCorner extends EcadCommand {
  const DeleteConnectionCorner(this.sheetId, this.cornerId);
  final String sheetId;
  final String cornerId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteConnectionCorner',
    'sheetId': sheetId,
    'cornerId': cornerId,
  };
}

class DefineSheetProfile extends EcadCommand {
  const DefineSheetProfile(this.profile);
  final SheetProfile profile;
  @override
  Map<String, Object?> toJson() => {
    'type': 'defineSheetProfile',
    'profile': profile.toJson(),
  };
}

class DeleteSheetProfile extends EcadCommand {
  const DeleteSheetProfile(this.profileId);
  final String profileId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteSheetProfile',
    'profileId': profileId,
  };
}

class AssignSheetProfile extends EcadCommand {
  const AssignSheetProfile(this.sheetId, this.profileId);
  final String sheetId, profileId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'assignSheetProfile',
    'profileId': profileId,
    'sheetId': sheetId,
  };
}

class AddSheetTemplate extends EcadCommand {
  const AddSheetTemplate(this.template);
  final SheetTemplate template;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addSheetTemplate',
    'template': template.toJson(),
  };
}

class DeleteSheetTemplate extends EcadCommand {
  const DeleteSheetTemplate(this.templateId);
  final String templateId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteSheetTemplate',
    'templateId': templateId,
  };
}

class AddFrameTemplate extends EcadCommand {
  const AddFrameTemplate(this.template);
  final FrameTemplate template;
  @override
  Map<String, Object?> toJson() => {
    'type': 'addFrameTemplate',
    'template': template.toJson(),
  };
}

class UpdateFrameTemplate extends EcadCommand {
  const UpdateFrameTemplate(this.template);
  final FrameTemplate template;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateFrameTemplate',
    'template': template.toJson(),
  };
}

class DeleteFrameTemplate extends EcadCommand {
  const DeleteFrameTemplate(this.templateId);
  final String templateId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteFrameTemplate',
    'templateId': templateId,
  };
}

class SetDocumentLanguage extends EcadCommand {
  const SetDocumentLanguage(this.language);
  final String language;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setDocumentLanguage',
    'language': language,
  };
}

class SetProjectFrame extends EcadCommand {
  const SetProjectFrame(this.choice);
  final FrameChoice choice;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setProjectFrame',
    'choice': choice.toJson(),
  };
}

class SetSheetFrame extends EcadCommand {
  const SetSheetFrame(this.sheetId, this.choice);
  final String sheetId;
  final FrameChoice choice;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setSheetFrame',
    'sheetId': sheetId,
    'choice': choice.toJson(),
  };
}

class SetProjectDocumentFields extends EcadCommand {
  SetProjectDocumentFields(Map<String, String> fields)
    : fields = Map.unmodifiable(fields);
  final Map<String, String> fields;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setProjectDocumentFields',
    'fields': fields,
  };
}

class SetSheetDocumentFields extends EcadCommand {
  SetSheetDocumentFields(this.sheetId, Map<String, String> fields)
    : fields = Map.unmodifiable(fields);
  final String sheetId;
  final Map<String, String> fields;
  @override
  Map<String, Object?> toJson() => {
    'type': 'setSheetDocumentFields',
    'sheetId': sheetId,
    'fields': fields,
  };
}

final class DefineBlock extends EcadCommand {
  const DefineBlock(this.definition, {this.basedOn, this.historical = false});
  final bool historical;
  final BlockDefinition definition;
  final String? basedOn;
  @override
  Map<String, Object?> toJson() => {
    'type': 'defineBlock',
    if (historical) 'historical': true,
    'definition': definition.toJson(),
    if (basedOn != null) 'basedOn': basedOn,
  };
}

final class LinkBlock extends EcadCommand {
  const LinkBlock(this.sheetId, this.instance);
  final String sheetId;
  final BlockInstance instance;
  @override
  Map<String, Object?> toJson() => {
    'type': 'linkBlock',
    'sheetId': sheetId,
    'instance': instance.toJson(),
  };
}

final class DetachBlock extends EcadCommand {
  const DetachBlock(this.sheetId, this.instanceId);
  final String sheetId, instanceId;
  @override
  Map<String, Object?> toJson() => {
    'type': 'detachBlock',
    'sheetId': sheetId,
    'instanceId': instanceId,
  };
}

final class DeleteBlock extends EcadCommand {
  const DeleteBlock(this.variantId, {this.detach = false});
  final String variantId;
  final bool detach;
  @override
  Map<String, Object?> toJson() => {
    'type': 'deleteBlock',
    'variantId': variantId,
    'detach': detach,
  };
}

sealed class BlockOperation extends EcadCommand {}

final class InsertBlock extends BlockOperation {
  InsertBlock(
    this.sheetId,
    this.revisionId,
    this.transform, {
    Map<String, Object> values = const {},
  }) : values = Map.unmodifiable(values);
  final String sheetId, revisionId;
  final SymbolTransform transform;
  final Map<String, Object> values;
  @override
  Map<String, Object?> toJson() => {
    'type': 'insertBlock',
    'sheetId': sheetId,
    'revisionId': revisionId,
    'position': transform.origin.toJson(),
    'rotation': transform.rotation,
    'mirrored': transform.mirrored,
    'values': values,
  };
}

final class UpdateBlock extends BlockOperation {
  UpdateBlock(
    Iterable<String> instances, {
    Set<String> defaults = const {},
    Set<String> restoreText = const {},
    Map<String, Object> values = const {},
    Map<String, String> ports = const {},
  }) : defaults = Set.unmodifiable(defaults),
       restoreText = Set.unmodifiable(restoreText),
       instances = List.unmodifiable(instances),
       values = Map.unmodifiable(values),
       ports = Map.unmodifiable(ports);
  final List<String> instances;
  final Set<String> defaults, restoreText;
  final Map<String, Object> values;
  final Map<String, String> ports;
  @override
  Map<String, Object?> toJson() => {
    'type': 'updateBlock',
    'instances': instances,
    if (defaults.isNotEmpty) 'defaults': defaults.toList(),
    if (restoreText.isNotEmpty) 'restoreText': restoreText.toList(),
    'values': values,
    'ports': ports,
  };
}

final class SaveBlock extends BlockOperation {
  SaveBlock(this.sheetId, this.instanceId, {Set<String> members = const {}})
    : members = Set.unmodifiable(members),
      decisions = const {};
  SaveBlock._(this.sheetId, this.instanceId, this.members, this.decisions);

  final String sheetId, instanceId;
  final Set<String> members;
  final Map<String, BlockTextDecision> decisions;
  final String revisionId = newId('revision');

  SaveBlock confirm(BlockTextDecision decision) {
    final conflict = decision.conflict;
    if (conflict.sheetId != sheetId ||
        conflict.instanceId != instanceId ||
        decisions.containsKey(conflict.id))
      throw staleBlock;
    return SaveBlock._(
      sheetId,
      instanceId,
      members,
      Map.unmodifiable({...decisions, conflict.id: decision}),
    );
  }

  @override
  Map<String, Object?> toJson() {
    if (decisions.isNotEmpty) throw invalidBlock;
    return {
      'type': 'saveBlock',
      'sheetId': sheetId,
      'instanceId': instanceId,
      'members': members.toList(),
    };
  }
}
