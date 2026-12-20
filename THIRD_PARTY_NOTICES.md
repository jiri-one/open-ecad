# Third-party notices

Original Open ECAD code and the application mark are licensed under
**GPL-3.0-or-later**. See [LICENSE](LICENSE). No QElectroTech source code or
symbol collection is included in this prototype.

Third-party software retains its own license. Exact resolved package versions
are recorded in `pubspec.lock`, `packages/ecad_core/pubspec.lock` and
`native/import/Cargo.lock`.

| Component | License / attribution |
| --- | --- |
| Flutter, Dart and Flutter-generated platform scaffold | BSD-style licenses, The Flutter Authors / Dart project authors |
| Material icon font bundled by Flutter | Apache-2.0, Google / Material Design authors |
| `cupertino_icons` | MIT, Vladimir Kharlampidi; platform-adaptive controls |
| `file_selector`, `shared_preferences`, `path_provider` and platform implementations | BSD-3-Clause, The Flutter Authors |
| `window_manager`, `screen_retriever` and platform implementations | MIT, LeanFlutter contributors; desktop window controls |
| `crypto`, `http`, `web` and Dart package dependencies | Their package licenses, included in Flutter license assets |
| `pdf` | Apache-2.0, David PHAM-VAN and contributors |
| `image` | MIT, Brendan Duncan and contributors; PNG normalization for PDF export |
| Noto Sans Regular and SemiBold | SIL Open Font License 1.1, The Noto Project Authors; complete notice in [assets/fonts/LICENSE.txt](assets/fonts/LICENSE.txt) |
| Optional standalone PDF converter: PyMuPDF / MuPDF | GNU AGPL-3.0 or a commercial license from Artifex; pinned separately in `scripts/import_pdf_requirements.txt`. Not linked into the Flutter app. See [PyMuPDF licensing](https://pymupdf.readthedocs.io/en/latest/about.html#license-and-copyright). |

The two Noto font files are bundled locally for UI and PDF text; no remote font
service is required. They are unmodified copies from the installed Noto Sans
distribution. The original Open ECAD SVG is in `assets/brand/open-ecad.svg`;
`scripts/generate_icons.sh` produces the platform icons from that vector source.

The optional PDF helper runs as a local Python process and has its own dependency
installation. Keep PyMuPDF/MuPDF's notices and comply with their license when
redistributing that runtime. Imported document fonts are not bundled or copied
into project files; imported text uses the existing Noto Sans fonts.

Flutter builds collect package license texts in the generated `NOTICES` or
`NOTICES.Z` asset. Keep those files, the complete application bundle, this notice
and LICENSE when packaging the app. Sources and changes must be provided in
accordance with the applicable licenses when distributing the GPL application.

The project's GPL version is 3 or later, including compatibility with its
Apache-2.0 PDF dependency; see the [Apache Software Foundation's compatibility
statement](https://apache.org/licenses/GPL-compatibility.html).

## OpenECraft

The IEC 60617 symbol library was ported to Dart from OpenECraft v0.1.7,
commit `7161e099a`. The English symbol names also use
`crates/openecraft-model/src/symbols.rs` and
`crates/openecraft-model/src/symbols/iec.rs` from that commit. Parts of the
EDZ converter are adapted from the same commit. Open ECAD uses this material
under the MIT license. The converter uses the following files under
`native/import/src/`.

| File | Source in OpenECraft |
| --- | --- |
| `archive.rs`, `edz.rs` | `crates/openecraft-edz/src/archive.rs` |
| `xml.rs` | `crates/openecraft-edz/src/archive.rs` and `crates/openecraft-base/src/charset.rs` |
| `parts_xml.rs` | `crates/openecraft-parts/src/`, Git blob `7430505c8a45633c830f584e417322f8a37f1ef7`, lines 31–93, 166–224, 360–367, 458–484, 595–634 |
| `ema.rs`, `ema/contact.rs` | `crates/openecraft-model/src/symlib/ema.rs` and `crates/openecraft-model/src/symlib/ema/contact.rs` |

The desktop converter uses MIT-licensed crates and the Apache-2.0 libraries
`sevenz-rust2` and `lzma-rust2`. The Unicode data in `unicode-ident` also
requires the Unicode-3.0 notice. Distribute the [crate names, copyright
notices and license texts](native/import/LICENSE.txt) with the converter.

The pin snapping algorithm and drawing test scenarios are
adapted from OpenECraft commit `7161e099a33c281091e9a100e5ff5dd0612219a3`
under the MIT license. The Dart tests use synthetic geometry. Core file
paths are relative to `packages/ecad_core/`. Widget tests are relative to
the repository root.

| File | Source in OpenECraft | Adaptation |
| --- | --- | --- |
| `lib/src/pin_snap.dart` | `crates/openecraft-model/src/snap_lines.rs` | Off-grid axes and nearest shifts for points, symbol pins and selections |
| `test/pin_snap_test.dart` | `crates/openecraft-model/src/snap_lines/tests.rs` | Pin and wire end axes, grid spacing, nearest axis, pin offsets, moving selections and grid-only sheets |
| `test/pin_snap_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` | Placing and moving a rotated symbol, refreshing axes after edits and ignoring wire midpoints during placement |
| `test/pin_snap_test.dart` | `crates/openecraft-core/src/spatial/tests.rs` | Excluding hidden targets |
| `test/move_into_wire_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` | Placed and moved symbols splitting a wire once, retaining anchors across crossings and refusing incompatible poles or an intervening branch |
| `test/move_into_wire_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` | Two distinct wire sections after replaying a cut |
| `test/schematic_preview_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` | Frame visibility, occupied endpoints, port directions after reopening, independent crossings, facing poles and off-grid placement previews |
| `test/schematic_preview_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` | Manual and automatic connections without duplicates |
| `test/schematic_preview_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` | Matching connection changes for arrow keys and dragging |
| `test/routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` | Free and pinned routes after a move, `moving_keeps_the_corners_of_a_connection_unless_rerouting_is_on` (line 1044) |
| `test/obstacle_routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` | Crossing and detour costs beyond a waypoint, `a_rerouted_connection_takes_the_way_of_the_least_weight` (line 1066) |
| Widget `test/editor_spatial_index_test.dart` | `crates/openecraft-core/src/spatial/tests.rs` | Segment ends, midpoints, intersections and the snap radius |
| Widget `test/editor_canvas_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-core/src/spatial/tests.rs` | Refreshing axes, excluding reference pins and separating wire geometry from symbol placement |
| Widget `test/wire_operations_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` | Placing and moving a rotated symbol, matching mouse and arrow previews |
| Widget `test/wire_operations_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` | Off-grid hover before placement and explicit confirmation of a moved device splitting a wire |
| Widget `test/undo_fresh_data_test.dart` | `openecraft/src/app/commands_ui/tests.rs` | Refreshing connectivity queries, resolver, findings, spatial hit-testing and rendering after shortcut and history undo/redo of a wire split |
| `test/mirror_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs`, `crates/openecraft-api/src/builtin/drawing/tests.rs` | Stationary and moving pins, repeated reflection, three connected poles at each orientation |
| `test/mirror_test.dart` | `crates/openecraft-design/src/netlist/contacts/tests.rs` | Restored pin directions after rotation and reflection |
| Widget `test/mirror_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops.rs`, `crates/openecraft-analysis/tests/it/model_crate/graphics.rs` | Clipboard symbols, wire attachments and a reflected curved sector in vector output |
| `test/label_anchors_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs`, `crates/openecraft-core/src/render/pin_labels/tests.rs` | Shared and saved pin placement, invalid sides, reset and omission of automatic anchors |
| Widget `test/label_placement_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-api/src/builtin/drawing/tests.rs` | Independent caption, pin and continuation drags, grouped pin designations and reset |
| Widget `test/label_placement_test.dart` | `crates/openecraft-core/src/render/pin_labels/tests.rs`, `crates/openecraft-core/src/render/tests.rs` | Clearances around built-in graphics, shared points, hidden labels, aligned poles, transformed sides, manual positions and fallback when blocked |
| Widget `test/schematic_readability_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/text.rs`, `crates/openecraft-core/src/render/readability/tests.rs` | Font metrics and scale, pairwise collisions, clearance, sheet edges, title blocks and smallest text per item |
| Widget `test/editor_canvas_test.dart`, `test/gesture_revision_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-core/src/spatial/tests.rs` | Directional and additive windows, wire and pin access through graphics, ordered choices, preview hits, cancellation and deletion |
| Widget `test/schematic_selection_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-core/src/spatial/tests.rs`, `crates/openecraft-design/src/ops/tests.rs`, `crates/openecraft-api/src/builtin/tests.rs` | Hollow outlines, notches, edge contact, selection IDs, bounds and copies, stable drawing order and indexed queries on 50,000 synthetic objects |
| Widget `test/drawing_cursor_test.dart`, `test/shortcut_workspace_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` | Snapped crosshair guides, idle repaints, placement designation and remapped tool hints |
| Widget `test/wire_routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` | Dragging past an unconnected pin, `a_leg_that_would_touch_a_neighbouring_connection_point_becomes_a_jog` (line 1244) |
| Dart `packages/ecad_core/test/drawing_layers_test.dart`, widget `test/drawing_layers_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/graphics.rs`, `crates/openecraft-canvas/src/editor/tests.rs`, `openecraft/src/app/drawing_ui/steps/tests.rs` | Layer names and order, screen and print visibility, stroke and text styles, safe layer selection, locks and one-step edits |
| Dart `packages/ecad_core/test/drawing_shapes_test.dart`, widget `test/drawing_shapes_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/graphics.rs`, `crates/openecraft-core/src/grips/tests.rs`, `crates/openecraft-canvas/src/editor/tests.rs` | Circle and arc bounds, sector closure, spline anchors, smooth closure, round trips, rotated resize, image proportions, polygon completion, three-point dimensions and labels, open line and curve arrowheads, short shafts and dashed strokes |
| Widget `test/drawing_text_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-canvas/src/editor/text_frame/tests.rs` | Repeated text placement, confirmation, cancellation, editing without a redundant undo step |

```text
MIT License

Copyright (c) 2026 OpenECraft contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
