# ecad_core

Pure Dart document model, symbol geometry, validation, atomic commands, undo/redo,
and command-line tools for Open ECAD. No Flutter dependency.

The version 6 `.oecad` / `.ecad.json` format contains `format: "open-ecad"`,
`formatVersion: 6`, a project ID, name, description, monotonic revision,
`documentLanguage`, `pages`, embedded `frameTemplates`, a `defaultFrame` and `documentFields`.
The reader accepts versions 4, 5 and 6; the editor and PDF converter write
version 6. Earlier versions are rejected.

Articles describe products; components represent physical pieces or material;
devices are electrical occurrences bound to component functions and terminals.
Repeated occurrences and mounting views do not increase the physical quantity
in the BOM. Structure uses function (`=`), location (`+`) and product (`-`)
aspects. Continuation links join markers by identity across sheets. Circular
terminal symbols expose one electrical node through one to four connection
points. Mounting layouts use millimetres, shared placements and explicit scales;
BOM report sheets derive their rows from the current project.

Each physical strip terminal owns an optional `order` and `installedReserve`
in its terminal assignment. Every isolated level has a separate function
and node. The optional function field `terminalLevel` defaults to 1 and
ranges from 1 to 9. Use `open_ecad terminal-strips project.oecad` to inspect
strip summaries and level rows. Count widths once per `componentId`.
`TerminalStripIndex` prepares edits for `ProjectEngine`. Its standalone
`arrangeTerminals` command binds the strip and assignments to `projectId`
and `baseRevision` so moves and renumbering form one undo step.

Functions store a custom `name` or a `symbolName` identifying a `DeviceKind`
or `portBlock`. Only the latter follows the document language in the drawing.

During early development the format may change without backward compatibility.

Symbol positions refer to their centres. Rotations are measured in degrees
clockwise on screen. Wires follow moved or rotated symbols because they
reference device IDs and named ports. Routing assumes 90° rotations.

`WireRouter` proposes a simple orthogonal route. `SheetRouting` reserves
clear routes first. It uses a bounded A* search on a 10-unit grid to route
blocked wires through their waypoints in order. Each segment must clear
symbol bodies, other pins and corner arms. Wires can cross at right angles
without connecting. The editor and exports use the same routes.

If a new or reconnected manual wire has a route conflict, the engine rejects
the transaction with `no_route`. If a move blocks an existing manual wire with
unchanged endpoints, the wire stays connected and `validateProject` reports
a `no_route` warning. A conflicted route reserves no space for routing other
wires. The route can have an empty point list when the search limit is reached.
The routing check also rejects a shared endpoint with `ambiguous_port`.
Both routing errors carry numeric `x` and `y` parameters. A `no_route` warning
on an existing wire also identifies the wire by `wireId`. The message uses
the selected language and decimal separator.

Each sheet also has
`width`, `height`, `frame`, `documentFields`, an optional 1-based `sourcePage`, and a `graphics`
collection. `sourcePage` is the page number in the original document, so it may
exceed the sheet count; it is limited to 1,000,000.
Graphics remain separate from electrical devices and connections.
Imported drawing paths and text do not establish electrical connectivity.

An overview created by `single-line --preview` stores an optional
`lineSourceId` on its sheet. Each derived path has `lineEnds` with
`from` and `to` references to local device and port IDs. Same-document
copies remap those IDs and keep the original physical functions. A path
copied without both symbols becomes an ordinary drawing. A copy to
another document drops the link to avoid resolving unrelated IDs.

Use `single-line project.oecad --diff <overview-id>` or MCP
`list_line_differences` with the overview's `sheetId`. For a line change,
`before` refers to the overview and `after` to the source sheet. The
`--refresh <overview-id>` preview returns a standalone `refreshLineView`
transaction for `apply`. The command checks the project ID, revision,
source link and locks. The serialized command includes a fingerprint of
the input project and the previous states of all lines it changes or removes.
The fingerprint ignores JSON object key order and preserves array order.
Edits in another copy can invalidate a preview even at the same revision.
An ambiguous terminal or occurrence mapping leaves the affected bundle
untouched, including its branches. Other bundles can still be refreshed.
MCP simulates the refresh with the standalone
`refresh_line_view` action in `preview_actions`.

A sheet `type` is `multiLine` (multi-line diagram), `singleLine` (single-line
diagram), `cabinetLayout`, `form`, or `billOfMaterials`. Saving always writes
the type. Unclassified PDF pages use
`multiLine`, which says nothing about their electrical content. Unknown types
are rejected. Electrical sheets support symbols and wires; cabinet layouts
display shared physical placements, and BOM sheets display derived reports.
`SheetTemplates.blankForm()` returns an original blank table of ordinary
graphics with generic captions only; `contentBounds` fits a new table inside
the chosen frame's drawing area.

## Drawing frames

New projects embed a generic frame template; sheets inherit the project choice.
`FrameChoice` selects `inherit`, `template`, or explicit `none`. Border, title
block and edge zones have independent optional overrides. Templates use paper
millimetres for margins, strokes, zone divisions, title block dividers and
editable fields. They stay separate from electrical and drawing objects.

`resolveSheetFrame`, `layoutFrameGeometry`, `bindFrame`, and `frameContentUnits`
provide one layout for rendering, export, pagination and automatic placement.
The title block reserves a bottom band. Frame changes never transform existing
native content or change the physical mounting scale.

Title block fields accept literal text and allowlisted bindings such as
`{{project.name}}`, `{{page.number}}`, `{{page.count}}`, `{{view.scale}}` and
`{{document.drawnBy}}`. Project document fields can be overridden per sheet;
an omitted sheet key inherits and an empty value suppresses it. The editable
`drawingRevision` field is separate from the engine's transaction revision.

`AddFrameTemplate`, `UpdateFrameTemplate`, `DeleteFrameTemplate`,
`SetProjectFrame`, `SetSheetFrame`, `SetProjectDocumentFields`, and
`SetSheetDocumentFields` use the same atomic command codec and history as
other edits. Deleting a referenced template requires reassigning its users
within the transaction. `FrameTemplateCodec` reads and writes standalone
`open-ecad-frame-template` definitions; assign a fresh ID when importing a
definition into a project. It carries bindings rather than resolved metadata.

The PDF converter preserves the original artwork with explicit `frame:none`.
`fitGraphicsToFrame` uniformly fits explicitly retained graphics into the
chosen content area. The caller must obtain the user's removal selection;
the helper does not recognize or remove old frames automatically.

## Native drawing elements

`DrawingElement` stores editable paths, text, or embedded images. Its `position`
is the local top-left origin; `width` and `height` are the local bounds. Clockwise
`rotation` is around that origin. Path segments use `M` (one point), `L` (one
point), `C` (three points), and `Z` (no points). Coordinates are local to the
element, and path bounds may have zero width or height for straight lines.
Text and image bounds must have positive dimensions. A path starts with `M`.

```json
{
  "id": "drawing_line",
  "kind": "path",
  "position": {"x": 20, "y": 30},
  "width": 100,
  "height": 0,
  "stroke": "#000000",
  "path": [
    {"verb": "M", "points": [{"x": 0, "y": 0}]},
    {"verb": "L", "points": [{"x": 100, "y": 0}]}
  ]
}
```

Optional styles include nullable `stroke` and `fill` in `#RRGGBB` form,
`strokeWidth` (default 1), `opacity` (default 1), `dash` (default empty),
`lineCap` (0 butt, 1 round, 2 square), `lineJoin` (0 miter, 1 round, 2 bevel),
and `evenOdd` (default false). Text uses `text`, `fontSize` (default 12), and
`bold` (default false); renderers fit it within the declared local bounds.
Image `imageData` is raw base64 PNG. External URLs and file references are not
supported. Default drawing fields are omitted when serialized to keep large
documents compact. Drawing models own immutable copies of their collections.

## Commands

Use `--lang cs` or `--lang en` to override the environment language.
JSON diagnostics expose a stable `code`, a `messageKey`, typed `parameters`
and a localized `message`. A new sample uses the selected language. Existing
projects keep their own `documentLanguage` for frame captions, report headings
and display formats. Change it with `SetDocumentLanguage`.

From this directory:

```sh
dart pub get
dart run bin/open_ecad.dart sample example.ecad.json
dart run bin/open_ecad.dart validate example.ecad.json --json
dart run bin/open_ecad.dart apply example.ecad.json commands.json updated.ecad.json
dart test
dart analyze
```

From a package depending on `ecad_core`, use `dart run ecad_core:open_ecad`.
One input may be `-` for stdin; output defaults to stdout. Named output files
are saved through a sibling temporary file and renamed after a successful edit.
When the output is a symbolic link, its final target is replaced in the target's
directory and the link is kept. A link without an existing target file is
rejected. Plain-text messages show control characters from project data as
escapes such as `\x1b`; JSON output escapes DEL and C1 controls as well.

Before waiting for a transaction, `apply` records the contents of the
destination, including a separate output file. In-place edits use the same
bytes for the input project and its fingerprint. Before replacing the file,
the CLI rechecks the destination and its SHA-256 digest under a lock. A
change, deletion or unexpected creation causes exit code 2 and `file_conflict`.
Reload the project and prepare a fresh transaction.

The desktop editor and CLI use a temporary lock beside the resolved project,
for example `~motor.oecad.lock`. An empty lock file left after a crash is
reusable. The next writer removes it when releasing the lock. After five
seconds of contention the CLI exits with `file_lock_timeout`. If locking is
unavailable it exits with `file_lock_unavailable`. Both failures leave the
destination unchanged. Programs that ignore the lock can still interfere.

If the lock name would exceed 255 UTF-8 bytes on Unix or 255 UTF-16 code
units on Windows, both writers use `~open-ecad-<digest>.lock`. Each staged
file lives in a separate directory identified by the target filename's
SHA-256 digest. Under the lock, a later save discards abandoned output
for that target once it is more than one hour old.

`commands.json` accepts an array or a transaction envelope:

```json
{
  "expectedRevision": 0,
  "label": "Rename the project",
  "commands": [
    {"type": "renameProject", "name": "Extraction cabinet"},
    {"type": "moveDevices", "sheetId": "sheet_control", "positions": {
      "dev_coil": {"x": 420, "y": 550}
    }}
  ]
}
```

The engine rejects stale revisions and commits a whole command batch only after
its final document passes structural validation. Undo and redo also increment
the revision; a previously prepared proposal becomes stale even after undo.
Common command types include `addArticle`, `updateArticle`, `deleteArticle`,
`addComponent`, `updateComponent`, `deleteComponent`, `addDevice`, `moveDevices`, `updateDevice`, `updateDevices`,
`deleteDevices`, `addWire`, `deleteWire`, `addSheet`, `renameSheet`,
`setSheetType`, `renameProject`, `addGraphics`, `updateGraphic`,
`updateGraphics`, `moveGraphics`, `deleteGraphics`, plus commands for terminal
strips, continuation links/markers, wire corners, mounting layouts and structure.
The full JSON command contract is defined by `EcadCommand.fromJson` in
`lib/src/commands.dart`.
Commands apply in order, each seeing the result of the previous ones. A batch
copies each sheet collection it edits once and validates the result once, so
many small commands cost about as much as one bulk command.
`updateDevices` accepts `sheetId` and a nonempty `devices` array of complete
replacements with distinct existing IDs, such as a rotated selection.
Deleting devices removes their attached wires in the same transaction.

`addMountingLayout` and `updateMountingLayout` take a complete `layout`.
Use `surfaceComponentId` for the plate, `enclosureComponentId` for the cabinet,
`marginsMm` for the four reserved edges and `usableDepthMm` for room in front
of the plate. A rail in `rails` has an `id`, `name`, `axis` (`horizontal` or
`vertical`), `startMm` on the centre line, `lengthMm` and `widthMm`.
`depthMm` measures projection from the plate. `reserveStartMm` and
`reserveEndMm` stay clear. `materialComponentId` identifies installed stock
measured in metres. A placement may reference a `railId` and specify
`requirements` with `clearanceMm` before rotation, `frontMm`, `entry`
(`top`, `bottom` or `unknown`), `heatSensitive` and `lossWatts`. Omit
`entry` for an internal connection and `lossWatts` for an unknown loss.
A terminal wired to a cable with an explicit external target defaults to
an unconfirmed entry direction.

`keepoutsMm` contains restricted rectangles measured from the surface's
top left. `floorOffsetMm` gives the elevation of its bottom edge. A placement
may require `minHeightMm` and `maxHeightMm` measured from floor to centre,
or a `railType` matching the rail's `profileType`. `list_mounting_zones`
takes a `layoutId`. `list_din_rails` compares cuts with installed stock,
reporting `stockStatus` as `unassigned`, `unknown`, `exact`, `insufficient`
or `excess`.

Changing `startMm` translates the rail's placements in the same transaction.
Leave their centres unchanged in the command or include the resolved centres.
To remove an occupied rail, confirm the operation and set `detachRemovedRails`
to `true` on `updateMountingLayout`. Keep the placements in the layout. Their
centres stay fixed and the command clears their rail references. If the rail
was moved before removal, pass the final centres with the placements already
detached and resolve any retained openings at the same position.

A sheet's `mountingView.projection` can be `front`, `rear`, `drilling` or
`rearDrilling`. Set `showMeasures` to false to hide manual dimensions.
The crop origin stays in front-face mm in every view. Changing paper scale
or projection leaves the shared `layout` unchanged.

- `openings` have an `id`, a `centerMm` point and a `widthMm` diameter.
  Adding `heightMm` makes a rectangular cutout. An optional `ownerId`
  places the opening relative to a device centre, rail start or bar start.
  The local coordinates rotate with the owner. `list_drilling` returns the
  finished centre from the lower left of the front face.
- `busbars` have an `id`, `conductor` label, `startMm`, `axis`, `lengthMm`
  and `widthMm`. Supply `thicknessMm`, `lossWatts` and `materialComponentId`
  only when known. A straight bar uses separate installed stock from rails.
  Both bars and openings accept an explicit edge clearance `clearanceMm`.
- Each entry in `ducts` has an `id`, `name`, `startMm` on its centre line,
  `axis`, `lengthMm`, `materialComponentId` and optional `limitPercent`
  (default 50). Use installed metre stock whose article supplies width,
  depth and `ductAreaMm2`. A cable article can provide `cableDiameterMm`
  so the whole jacket counts once per duct instead of individual cores.
- The layout's `wiring` contains `reserveMm`, `hinge` (`none`, `left` or
  `right`) and `loopMm`. A door and fixed plate share an enclosure.
  The longer reserve and one hinge loop apply to a crossing. The wiring
  report marks fallback lengths from the schematic as estimates.
- With a `layoutId`, read `list_ducts`, `list_cabinet_routes` and
  `list_cabinet_issues`. For a mounting sheet, propose one `set_duct`
  action with `name`, `materialComponentId`, `xMm`, `yMm`, `axis`,
  `lengthMm` and optionally `limitPercent`. Supply `ductId` to replace
  an existing cut. Use `delete_duct` with `ductId` to remove it or
  `set_cabinet_wiring` with all three wiring settings to adjust the layout.
  Each proposal requires approval and undoes in one step.
- `measures` specify `id`, `fromMm`, `toMm`, `axis` (`horizontal`, `vertical`
  or `aligned`) and signed `offsetMm`. `list_mounting_dimensions` and
  `list_busbars` use the front face's upper left as origin.
- `massKg` on an article covers one complete piece or one metre. In
  `list_mounting_layouts`, `cabinetTotals` always contains known subtotals
  and counts of missing values. A complete `massKg` or `lossWatts` is
  returned only when all corresponding entries are known.
  Pass `layoutId` to `list_cabinet_items` for the individual contributions.
  A supplier covers the declared number of `assemblyMember` pieces linked to
  it by `includedInComponentId`. A known assembly mass also covers nested
  members through intermediate suppliers with no separate mass. Power losses
  remain separate contributions.

For symbol library edits, symbol replacements and linked block operations,
`apply` requires `--expected-revision` or `expectedRevision` in the transaction.

`installSymbol` accepts a custom IEC drawing in `symbol`. On a conflict, pass
`conflict` as `keep` or `replace` after reviewing the drawings. `moveSymbol`
changes the order within a library. `moveSymbolLibrary` takes a library name in
`library` and a zero-based `index`. `removeSymbol` leaves existing snapshots in place.
To update selected occurrences as part of the same transaction, include one
`replaceSymbols` command per sheet with `snapshot` and the old-to-new `ports` map.

`defineBlock` stores the `definition` from an `.oecadblock` package. Pass
`basedOn` with the current revision ID when replacing a variant. When importing
a pinned revision of that variant, set `historical` to true and pass the same
`basedOn` to leave the active revision unchanged. The combination of
`sourceFamilyId`, `sourceVariantId` and `sourceRevisionId` identifies a
transferred revision. Each omitted field defaults to the corresponding
local ID. Instances refer to the local `revisionId`. Editing an adopted variant
retains its source family and variant, with a new revision ID. Sheet and
clipboard transfers reuse an exact source revision after checking its contents.
Only missing revisions need a choice of variant.

The definition's `templates` object maps stable member keys to structured
text. For example, `{"literals":["Pump "," V"],"parameters":["V"]}` inserts
one value between two literal spans. Unbound descriptions and labels are
literal, including any text that looks like a placeholder.
`initialOverrides` stores literal local text for newly placed instances.
`initialRenderings` records the language of each captured template. It stores
the original rendering only for inherited fields. An override already holds
the complete text. In an instance, `textStates` maps every
text field to `null` for inheritance or to its local string, including an
empty string. A matching parameter value never clears a local string.
`renderLanguages` records individual field languages when needed.

When a capture or save takes a local value into a definition, `textOrigins`
records its source project, sheet, instance, pinned revision, field key and
member ID. A new library default can match an existing local value without
publishing it. The editor reports publication only for the recorded source
while that member still has the recorded value.

Creating, changing, publishing or removing an override and attaching,
changing or removing a binding require editor confirmation. So does any
change to a printed block field, including its appearance or disappearance.
The engine compares the exported text before and after the entire transaction,
including undo and redo. Descriptions, article subtitles and individual pin
labels have separate identities. A drawing label prints only when it exists,
its layer is visible and printable, and its opacity is positive.

Removing a label preserves its local value or inheritance. Restoring it with
different text also creates a local override. Applying parameters to a current
instance confirms their expansion in that instance. Changes to other instances,
bindings, inheritance, revisions, members or connections still open a review.
CLI, MCP and assistant requests cannot supply this confirmation and return
`block_editor_required` when it is missing.

Use decimal strings for numeric defaults and values, including in CLI,
MCP and assistant requests. For example, `"12,0"` and `"1.2e1"` both become
`"12"`. The absolute value must be zero or between `5e-324` and
`9007199254740990` inclusive. A JSON number can lose precision before
validation and is rejected.

Send each operation below as the only command in a revision-checked transaction.

- `insertBlock` takes `revisionId`, `sheetId`, `position`, optional `rotation`,
  `mirrored` and a `values` object keyed by parameter name.
- `saveBlock` takes `sheetId` and `instanceId`. Optional `members` lists extra
  drawing object IDs to include in the new revision. Each local change to
  parameterised text needs a separate decision in the editor. A pending
  decision raises `block_text_conflict`. Confirmation is bound to the project,
  revision, instance and field and cannot be supplied in JSON.
- `updateBlock` takes an array of `instances` and optional `values` and `ports`
  maps. Use `ports` to confirm a new interface key for an occupied pin.
  Omit a key to keep its current value. Set optional text or an optional
  article value to `""` to clear it. List parameter keys in
  `defaults` to restore the current definition's defaults on existing instances.
  The editor uses `restoreText` with stable member keys to return local fields
  to inheritance after review.

`detachBlock` removes the link for one `sheetId` and `instanceId`. `deleteBlock`
takes a `variantId` and rejects a variant in use unless `detach` is true.

Continuation links have an optional `scope` and a reference `mode` of `all`,
`star`, `pairs` or `chain`. Markers retain their link ID and use `flow`
(`automatic`, `incoming`, `outgoing`) independently of port direction.
`updateContinuationMarker` accepts local `nameAnchor` and `referenceAnchor`,
angles in degrees counterclockwise and a `textSide` of `automatic`, `left`,
`right`, `above` or `below`. For automatic placement, only vertical markers
support a turn of 90 or 270 degrees. Use `setContinuationFormat` with `format`
for the project or `referenceFormat` on a marker. Available fields are `{ref}`,
`{page}`, `{column}`, `{label}`, `{device}`, `{device.short}` and `{pin}`.
The default `{ref}` shows the target sheet designation and its grid address.
Outside the frame or with zones disabled it shows only the sheet designation
and `{column}` is empty.

A manual wire can specify a positive `crossSectionMm2`, a `colorCode` of up
to 32 characters and a `wireClass` of up to 100 characters. Omit a local field
in the replacement wire passed to `updateWire` to clear it. Each local value
takes precedence. On analysed sheets a shared value passes through bends
and unambiguous pairs of continuation arrows. A branch or a terminal, even
a feed-through terminal, ends the run.

`WirePropertyIndex(project).ofWire(wireId)` resolves the fields separately.
`get_sheet`, `list_net_wires` and `list_physical_connections` return available
`effectiveCrossSectionMm2`, `effectiveColorCode` and `effectiveWireClass` values.
Each entry in `propertySources` gives the origin (`local`, `connected` or
`conflict`) and a source with `sheetId`, `wireId` and `value`. A different
value appears as a second source in `conflict`. In that case only segments
with their own local setting have an effective value for that field.

`moveDevices`, `updateDevice` and `updateDevices` adjust manual waypoints near
a moved or rotated terminal in the same revision. Each command adjusts a wire
only once, even if it moves both ends. If both ends move by the same offset
without changing direction, all waypoints move with them. If a move makes a
waypoint unreachable, it stays in the document. When the diagnostic path
bypasses a waypoint, `validateProject` reports `wire_waypoints_bypassed` as
well as `no_route`.

`setSheetType` accepts `sheetId` and `sheetType`, for example
`{"type": "setSheetType", "sheetId": "sheet_control", "sheetType": "singleLine"}`.

`addGraphics` accepts `sheetId` and a nonempty `graphics` array;
`updateGraphic` accepts `sheetId` and a complete replacement `graphic` with an
existing ID. `updateGraphics` accepts a nonempty `graphics` array of replacements
with distinct existing IDs and preserves their original drawing order; one
bulk command can update more than 1000 elements. `moveGraphics` uses the same ID-to-position map as `moveDevices`;
`deleteGraphics` accepts a nonempty array of distinct `ids`. Graphic commands
can be mixed with device/wire commands in one atomic revision and undo step.
Duplicating geometry uses `copyWith(id: newId('graphic'), ...)` and `AddGraphics`.

## Integrity boundaries

Decoders reject unknown fields/types/versions, nonfinite coordinates, excessive
text or collections, and invalid command shapes. The engine additionally rejects
duplicate identifiers, missing devices/ports, wires to the same endpoint, invalid
metadata, and out-of-range geometry. Project imports should construct a
`ProjectEngine` after decoding, or explicitly inspect `validateProject` results.
Persistent object IDs share one unique namespace; symbol port IDs are local
to their symbol. Components retain their identity when occurrences change.
Directly constructed Dart objects receive the same structural checks as decoded
drawing data, and drawing diagnostics identify their `graphicId` and `sheetId`.

Format limits support large drawing sets: 1024 sheets, source page numbers up to
1,000,000, 500,000 drawing elements, 10,000 segments per path, and 4,000,000
total path segments. Each text element is limited to 65,536 characters.
PNGs are limited to 16 MiB each and approximately 64 MiB total decoded payload,
dimensions at most 16,384 pixels per side, and
64 million pixels per image. Core validation checks base64, the PNG signature,
and IHDR bounds; renderers decode pixels and report corrupt image contents.
CLI input and output are limited to 128 MiB and saved as compact JSON. Existing
device/wire limits remain 20,000 devices, 40,000 wires, and 256 wire waypoints.
Graphic validation is cached on immutable elements, so unchanged elements are
not checked again. A `copyWith` copy that keeps the same image payload reuses its
PNG check, so moving or restyling an image does not decode it again; the copy's
geometry and style are always checked.

Warnings allow documents in progress and intentional open drawing boundaries.
Reference uniqueness, terminal bindings and missing physical dependencies are
validated before committing a transaction. Validation is not electrical simulation, engineering certification,
or a check of protection sizing or standards compliance.

The five-sheet demo is illustrative: a coil, a contact with a reference
occurrence, a mounting view, an article BOM and a component list. All electrical
occurrences represent one physical relay. It includes open connection points
and unspecified material; it is not a complete installation design.
The catalog has 372 IEC 60617 definitions; their licenses are listed in the
[third-party notices](../../THIRD_PARTY_NOTICES.md). Use `definitionFor(kind)`
for the Czech name, category, device letter, drawing primitives and local pins.
One source grid step of 4 mm maps to 10 drawing units. Use
`createTerminalComponent` for strip terminals and `ContinuationMarker` for
potentials, interruption points and protective earth.

## Reproducible core benchmark

`dart run bin/benchmark.dart --mode jit` measures deterministic 1,000- and
10,000-device projects. Compile the same file with `dart compile exe` and pass
`--mode aot` for a native run. The harness checks fixture integrity and undo
restoration before timing, and emits raw samples, medians, p95, and environment
metadata. Use `--help` for fixture generation and sample-count options.
Benchmark results remain local; the source repository includes the synthetic
fixture generator and benchmark code, without collected data.

SPDX-License-Identifier: GPL-3.0-or-later
