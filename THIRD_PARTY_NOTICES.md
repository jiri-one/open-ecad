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
| `unorm_dart` | MIT, Yasuhiro Shimizu. Unicode normalization for drawing and report text |
| `image` | MIT, Brendan Duncan and contributors; PNG validation in the core and normalization for PDF export |
| Noto Sans Regular and SemiBold | SIL Open Font License 1.1, The Noto Project Authors; complete notice in [assets/fonts/LICENSE.txt](assets/fonts/LICENSE.txt) |
| EcadSymbols and EcadSigns | Subsets of [Noto Sans Symbols 2.003](https://github.com/notofonts/symbols/blob/NotoSansSymbols-v2.003/OFL.txt) and [Noto Sans Symbols 2 version 2.008](https://github.com/notofonts/symbols/blob/NotoSansSymbols2-v2.008/OFL.txt), Copyright 2022 The Noto Project Authors, [SIL Open Font License 1.1](assets/fonts/LICENSE.txt) |
| EcadMath | Subset of [Noto Sans Math 3.000](https://github.com/notofonts/math/blob/NotoSansMath-v3.000/OFL.txt), Copyright 2022 The Noto Project Authors (https://github.com/notofonts/math). Copyright 2022 Google LLC. All Rights Reserved. [SIL Open Font License 1.1](assets/fonts/LICENSE.txt) |
| Optional standalone PDF converter: PyMuPDF / MuPDF | GNU AGPL-3.0 or a commercial license from Artifex; pinned separately in `scripts/import_pdf_requirements.txt`. Not linked into the Flutter app. See [PyMuPDF licensing](https://pymupdf.readthedocs.io/en/latest/about.html#license-and-copyright). |

Noto Sans Regular and SemiBold are unmodified. The three fallback fonts
contain selected symbols, arrows and mathematical operators. To reproduce
the renamed subsets and character coverage table, run
`python3 scripts/subset_print_fonts.py /usr/share/fonts/noto` with fontTools
4.69.1 and the regular TTF files from `noto-fonts` 2026.12.01.
The advance widths, ink bounds and mark anchors in `packages/ecad_core/lib/src/report_metrics.g.dart`
come from the five bundled fonts under the same license. Regenerate them
with `python3 scripts/generate_report_metrics.py`. The application uses local fonts only.

The original Open ECAD SVG is in `assets/brand/open-ecad.svg`;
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

Pin snapping, keyboard cursor movement, IEC library operations, continuation
references, main occurrence selection, structure, device numbering,
properties, terminal numbering, bridges, connectors, port blocks, function
queries, article catalogue, assignments, materials, purchasing, cables,
potential, wire numbering, drawing and export test scenarios are
adapted from OpenECraft commit `7161e099a33c281091e9a100e5ff5dd0612219a3`
under the MIT license. The Dart tests use synthetic data. Paths in each
row start relative to `packages/ecad_core/` unless that prefix is explicit.
App and Widget mark paths relative to the repository root for the rest
of the row.

| File | Source in OpenECraft | Adaptation |
| --- | --- | --- |
| Dart `packages/ecad_core/test/custom_symbols_test.dart`, `packages/ecad_core/test/linked_blocks_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/macro_boxes.rs`, `crates/openecraft-analysis/tests/it/design_crate/macros.rs`, `crates/openecraft-model/src/model/symlib/tests.rs`, `crates/openecraft-analysis/tests/it/design_crate/ops.rs` | Project library order, IEC copies, pin continuity and linked block updates |
| Widget `test/linked_blocks_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-panes/src/app/engineering/steps/tests.rs` | Confirm placement and undo block operations |
| `lib/src/electrical_links.dart` | `crates/openecraft-model/src/model/jumper_links.rs` · `new`, `touches`, `other`, `copied`, `remapped` | Identify both ends by component and terminal, remap only complete selected edges |
| `lib/src/engine.dart` | `crates/openecraft-model/src/model/jumper_links.rs` · `bridge` | Explicitly bypass an internal member of a linear chain |
| `lib/src/link_index.dart` | `crates/openecraft-design/src/strips.rs` · `chains_of`, `jumper_numbers` | Order paths by strip position and keep isolated levels separate |
| `lib/src/link_index.dart` | `crates/openecraft-design/src/plugs.rs` · `pins`, `sort_pins`, `move_pin`, `sort`, `problems` | Contact order, pin movement and unmatched contacts |
| `lib/src/engine.dart` | `crates/openecraft-design/src/plugs.rs` · `couple`, `uncouple` | Replace both former counterparts in a single transaction |
| `lib/src/link_report.dart` | `crates/openecraft-design/src/plugs.rs` · `rows`, `crates/openecraft-design/src/strips.rs` · `strip_jumpers` | List pins, unused contacts and numbered bridge edges |
| `test/electrical_links_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/netlist_queries.rs` · `a_jumper_on_an_upper_level_of_a_block_joins_as_in_a_whole_build`, `crates/openecraft-api/src/builtin/terminals/tests.rs` · `a_jumper_follows_its_terminal_to_another_level` | Reassign a level and copy the linked upper terminals |
| `test/electrical_links_test.dart`, `test/mcp_test.dart` | `crates/openecraft-analysis/src/reports/diagrams/tests.rs` · `pin_connections_follow_the_plug_sides` | Query the physical wiring of one side only |
| `test/electrical_links_test.dart` | `crates/openecraft-model/src/model/jumper_links/tests.rs` · `a_terminal_taken_out_of_the_middle_of_a_chain_leaves_its_neighbours_linked`, `links_are_written_with_their_ends_and_read_back`, `a_copy_keeps_the_links_between_copied_terminals_joined_over_the_others` | Explicit bypass, round trips and copies with gaps left open |
| `test/electrical_links_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/strips.rs` · `jumpers_join_potentials`, `jumpers_know_the_level_of_their_terminals`, `jumpers_are_numbered_in_strip_order`, `removing_a_middle_link_splits_a_chain_into_two_numbers`, `a_cycle_a_deleted_end_and_a_refused_kind_are_reported` | Trace potentials across levels, split chains and reject invalid links |
| `test/electrical_links_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/plugs.rs` · `pin_pairs_pass_the_potential_and_separate_the_connections`, `a_plug_coupled_to_its_counterpart_joins_the_potential_pin_by_pin`, `coupling_to_another_plug_uncouples_the_former_counterpart`, `a_plug_is_not_coupled_to_a_strip_or_itself_and_a_one_way_coupling_is_reported`, `deleting_a_coupled_plug_is_reported_once_and_uncoupling_clears_both_rows` | Match, replace, disconnect and delete connector pairs |
| `test/electrical_links_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/plugs.rs` · `rows_show_both_sides_order_and_spare_pins`, `a_pin_moves_before_another_or_to_the_end_and_a_new_one_takes_its_place_by_designation`, `a_new_pin_of_a_kind_not_listed_goes_last`, `a_coupled_plug_is_saved_in_format_11_and_read_back` | Preserve pin identities during insertion, reordering and serialization |
| `test/electrical_links_test.dart`, `test/mcp_test.dart`, `test/cli_test.dart` | `crates/openecraft-api/src/builtin/plugs/tests.rs` · `plugs_are_listed_with_their_pins`, `moving_and_sorting_pins_are_typed_steps_that_undo`, `coupling_and_uncoupling_are_typed_steps_that_undo` | Read pin identities, move pins and undo pairing |
| Widget `test/electrical_links_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/plugs.rs` · `placement_numbers_pins_per_plug`, `crates/openecraft-api/src/builtin/plugs/tests.rs` · `plugs_are_coupled_and_uncoupled_by_commands` | Per-component numbering and reversible pairing in the editor |
| `test/cabinet_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/panel.rs` (87, 171, 181, 275, 319, 342), `crates/openecraft-analysis/tests/it/design_crate/panel_checks.rs` (40, 55, 103, 121), `crates/openecraft-design/src/panel/mounting/tests.rs` (60, 69, 86) | Free segments and exact fits on horizontal and vertical rails, clearance after rotation, service depth, installation height, moving and detaching devices on rails, explicit supports and copied mounting references |
| `test/cable_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops.rs` (34, 99, 112, 143, 215, 231, 256, 265, 293, 997), `crates/openecraft-analysis/tests/it/model_crate/model_device_ref.rs` (428, 455, 517, 643) | Independent cable and device identities, material changes, atomic renames, dependency copies, snapshot and undo |
| Widget `test/cable_test.dart` | `openecraft/src/app/cable_rename/tests.rs` (187, 211, 326, 344), `openecraft/src/app/cables_ui/tests.rs` (45, 69, 105) | Cancelled and stale edits, separate identities, material and end selection in one history step |
| `lib/src/terminal_strips.dart` | `crates/openecraft-model/src/model.rs` · `manual_rank`, `crates/openecraft-model/src/model/terminal_order.rs` · `sort`, `keys_after_move` | Insert new labels into a manual order and assign sparse positions to whole bodies |
| `lib/src/terminal_strips.dart`, `lib/src/structure.dart` | `crates/openecraft-design/src/strips.rs` · `terminals_where`, `add_spare`, `renumber`, `crates/openecraft-model/src/model.rs` · `terminal_key`, `MAX_TERMINAL_LEVEL` | Analysed occurrences, installed reserves, level labels and numbering |
| `test/terminal_strips_test.dart` | `crates/openecraft-model/src/model/terminal_order/tests.rs` · `keyed_items_go_by_key_and_the_others_by_designation_among_them`, `a_move_changes_the_moved_keys_alone`, `a_move_keys_the_items_without_a_key_where_they_are_and_rekeys_a_broken_list` | Natural insertion, moves and dense positions |
| `test/terminal_strips_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/strips.rs` · `terminal_layout_uses_each_functions_explicitly_selected_part`, `strip_layout_lists_terminals_and_spares`, `spare_terminals_follow_the_highest_designation_up_to_the_limit`, `renumbering_keeps_the_order`, `a_block_moves_up_and_down_as_a_whole` | Body widths, article choice, reserve limits, moves and numbering |
| `test/terminal_strips_test.dart` | `crates/openecraft-analysis/tests/it/strips.rs` · `a_block_drawn_only_on_upper_levels_has_no_terminal_on_level_one`, `one_designation_on_several_levels`, `crates/openecraft-analysis/src/checks/tests.rs` · `the_clamps_of_two_levels_are_apart`, `the_levels_of_one_block_are_no_designation_used_twice` | Independent nodes, level gaps and common body designations |
| `test/terminal_strips_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/strips.rs` · `a_designation_with_an_at_sign_is_no_level`, `levels_out_of_range_are_reported_and_not_split`, `a_level_taken_by_another_symbol_is_refused`, `terminals_on_a_page_that_is_not_analysed_leave_the_strip`, `crates/openecraft-model/src/model/terminal_blocks/tests.rs` · `blocks_follow_their_bases_into_a_copy_or_stand_alone` | Literal labels, level validation, draft filtering and copying |
| `test/terminal_strips_test.dart`, `test/mcp_test.dart`, `test/cli_test.dart` | `crates/openecraft-api/src/builtin/terminals/tests.rs` · `the_strip_reads_run_through_a_context_and_change_nothing`, `the_blocks_of_a_strip_are_listed_by_key`, `the_terminal_commands_make_typed_steps_that_undo`, `crates/openecraft-core/src/tables/tests.rs` · `renaming_a_strip_keeps_its_data` | Read-only listings, stable identities, undo and redo |
| Widget `test/terminal_strips_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/strips.rs` · `a_further_placement_of_a_terminal_follows_its_level`, `order_moves_and_renumbering`, `crates/openecraft-core/src/render/tests.rs` · `terminals_on_levels_show_their_designation`, `crates/openecraft-panes/src/app/engineering/steps/tests.rs` · `a_level_and_a_key_are_steps_of_the_pane_and_a_stale_terminal_is_refused` | Level selection, labels, reserve edits, navigation and stale dialogs |
| `test/bom_purchase_test.dart` | `crates/openecraft-analysis/tests/it/by_device.rs` (46, 52, 75), `crates/openecraft-analysis/src/report_def/tests.rs` (507, 520) | Stable row ordering and ownership, distinct missing assignments and part counts |
| `test/bom_purchase_test.dart` | `crates/openecraft-analysis/src/reports/tests.rs` (36, 76, 103, 142, 175, 216, 328, 782, 807), `crates/openecraft-design/src/bill/tests.rs` (12) | One physical quantity across views, auxiliary exclusions, nested members and accessories, partial lengths and currency totals |
| `test/bom_purchase_test.dart` | `crates/openecraft-analysis/src/reports/totals/tests.rs` (11, 43) | Exact measured quantities per article and whole packs for pooled demand |
| `test/bom_purchase_test.dart` | `crates/openecraft-analysis/src/reports/tests.rs` (158, 200) | Terminal quantities before and after adding a schematic view, with separately recorded loose spares |
| Widget `test/bom_purchase_test.dart` | `crates/openecraft-analysis/tests/it/by_device.rs` (46, 52), `crates/openecraft-analysis/src/reports/tests.rs` (103, 328), `cli/src/tools/reports/tests.rs` (104) | Repeatable exports, separate assembly rows, optional prices and totals by currency |
| `test/device_properties_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/properties.rs` (232), `crates/openecraft-core/src/search/tests.rs` (5–48, 98) | Inherited values, per-axis overrides, Unicode and whole-word search, shared components and locked sheets |
| `test/custom_properties_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/model_prop_rows.rs` (128, 160, 259, 308), `properties.rs` (454, 477, 671, 774), `crates/openecraft-api/src/builtin/properties/tests.rs` (57, 79, 344) | Exact quantities, property inheritance, copying, restrictions and caption changes |
| `test/article_assignment_test.dart` | `cli/src/tools/devices/tests.rs` (38), `crates/openecraft-api/src/builtin/devices/tests.rs` (222, 506), `crates/openecraft-model/src/parts/tests.rs` (44, 124, 226, 242) | One undo step for assignment, retaining quantities, pins and repeated views, unused function templates and required accessories on replacement |
| `test/article_assignment_test.dart` | `crates/openecraft-analysis/src/checks/tests.rs` (1146, 1162), `crates/openecraft-analysis/tests/it/model_crate/parts.rs` (200), `crates/openecraft-model/src/parts/tests.rs` (266, 284) | Missing accessories, nested and shared quantities, deep assemblies and rejection of cycles without including the incoming path |
| Widget `test/article_assignment_test.dart` | `cli/src/tools/devices/tests.rs` (38), `crates/openecraft-api/src/builtin/devices/tests.rs` (506) | Confirm an assignment with required parts in one undo step |
| `lib/src/single_line.dart`, `lib/src/single_line_projection.dart` | `crates/openecraft-core/src/singleline.rs` · `single_of`, `multi_of`, `devices`, `single_line_conductors`, `problems`, `to_singleline`, `to_multiline` | Compare physical terminal identities and project reference occurrences without changing wiring |
| `lib/src/single_line_comparison.dart`, `test/single_line_comparison_test.dart`, `test/single_line_topology_test.dart` | `crates/openecraft-core/src/singleline.rs` · `problems`, `single_line_conductors` and `crates/openecraft-core/src/singleline/tests.rs` · `differences_between_both_representations_are_reported` | Compare derived lines by endpoint and refresh the drawing from a linked source |
| `test/single_line_fixture.dart`, `test/single_line_test.dart` | `crates/openecraft-core/src/singleline/tests.rs` · `single_line_project`, `every_single_line_symbol_maps_onto_a_power_symbol_and_back`, `single_line_symbols_on_overview_pages_belong_to_the_devices`, `single_line_symbols_of_an_analysed_page_type_are_linked` | Synthetic feeder, symbol pairs and analysed views |
| `test/single_line_test.dart` | `crates/openecraft-core/src/singleline/tests.rs` · `a_single_line_wire_on_stacked_poles_stands_for_one_conductor_per_pole`, `differences_between_both_representations_are_reported` | Compare each pole separately, including missing and mismatched connections |
| `test/single_line_test.dart` | `crates/openecraft-core/src/singleline/tests.rs` · `the_schematic_is_generated_from_the_single_line_diagram`, `the_single_line_diagram_is_generated_from_the_schematic`, `function_texts_are_synchronized` | Reference views of branches and stepped conductors, shared descriptions |
| `test/single_line_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` · `place_function_gives_a_single_line_function_its_multi_line_symbol`, `an_auxiliary_function_left_in_single_line_is_drawn_again_as_one` | Keep physical function identity, symbol bindings and the main occurrence |
| `test/single_line_test.dart` | `crates/openecraft-api/src/builtin/singleline/tests.rs` · `the_single_line_commands_make_typed_steps_that_undo`, `a_schematic_becomes_a_single_line_diagram_as_a_typed_step` | Replayable sheet commands with one history entry in both directions |
| `test/cli_test.dart`, `test/mcp_test.dart` | `cli/src/tools/workflows/tests.rs` · `single_line_diagram_and_schematic_are_transformed` | Read-only feeder lists, projected sheet transactions and rejection of repeated generation |
| Widget `test/single_line_test.dart` | `openecraft/src/app/singleline_ui/tests.rs` · `the_schematic_is_one_named_step_and_the_message_names_the_page`, `the_single_line_diagram_is_one_named_step`, `a_failing_generation_or_a_stale_page_changes_nothing`, `synchronizing_is_one_named_step_with_the_count_and_nothing_to_copy_records_none` | Preview, named edits, rejection of stale views and one shared description |
| Dart `lib/src/contact_image_layout.dart`, App `lib/services/contact_image_layout.dart`, Widget `test/contact_image_test.dart` | `crates/openecraft-core/src/render.rs` · `contact_image_origin`, `draw_contact_image`, `crates/openecraft-core/src/render/tests.rs` · `the_contact_image_of_a_turned_coil_stays_clear_of_its_pins`, `the_contact_image_stays_upright_and_its_rows_keep_clear_of_each_other` | Keep rows upright and size them to the symbol and text |
| Dart `lib/src/contact_image_layout.dart`, App `lib/services/contact_image_layout.dart`, Widget `test/contact_image_test.dart` | `crates/openecraft-core/src/render/tests.rs` · `the_contact_image_of_an_overload_relay_stays_clear_of_its_conductors`, `the_contact_image_of_a_coil_keeps_wide_designations_clear_of_its_outgoing_wire` | Leave room for all poles, wires and mapped designations |
| Dart `lib/src/contact_image_layout.dart`, App `lib/services/contact_image_layout.dart`, Widget `test/contact_image_test.dart`, `test/project_export_navigation_test.dart` | `crates/openecraft-core/src/render/contact_cross.rs` · `origin`, `draw`, `crates/openecraft-core/src/render/contact_cross/tests.rs` · `a_cross_lists_the_references_below_the_contacts_without_connection_points`, `a_cross_stays_clear_of_the_conductors_of_its_symbol` | Lay out separate cross columns and link each entry to its actual drawing |
| Widget `test/contact_image_test.dart` | `crates/openecraft-core/src/render/tests.rs` · `a_main_function_set_to_never_draws_no_contact_image`, `other_main_functions_draw_a_contact_image_of_their_contacts_if_the_project_says_so`, `the_arrangement_entry_of_the_contact_image_changes_its_drawing` | Enable the drawing explicitly per main occurrence and leave its caption separate |
| Widget `test/contact_image_test.dart` | `crates/openecraft-core/src/render/tests.rs` · `a_contact_image_placed_by_hand_is_drawn_there`, `contact_images_can_be_drawn_at_the_bottom_of_the_page` | Check a manual anchor and the usable lower edge |
| Widget `test/contact_image_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` · `contact_image_is_dragged_into_place` | Drag and reset the image without moving the device |
| `lib/src/contact_image.dart`, `test/contact_image_fixture.dart`, `test/contact_image_test.dart` | `crates/openecraft-core/src/render.rs` · `contact_image`, `contact_rows`, `contact_row` | Group mapped contact designations and append unused contact functions |
| `test/contact_image_test.dart` | `crates/openecraft-analysis/tests/it/placements.rs` · `an_auxiliary_coil_is_no_contact_in_the_contact_image` | Keep secondary coils out of the main occurrence's image |
| `lib/src/contact_image.dart`, `test/contact_image_fixture.dart`, `test/contact_image_test.dart` | `crates/openecraft-core/src/render/contact_cross.rs` · `Cross::of`, `crates/openecraft-core/src/render/contact_cross/tests.rs` · `contactor`, `reserve_contacts_have_no_place_in_the_cross_and_two_columns_suffice_without_main_contacts` | Group linked contacts by role and include changeovers in both auxiliary columns |
| `lib/src/domain.dart`, `test/contact_image_test.dart` | `crates/openecraft-core/src/render/contact_cross/tests.rs` · `the_mirror_stays_the_default`, `the_form_is_kept_in_the_project_file_only_when_it_is_not_the_default` | Store an explicit contact image with only non-default settings |
| `test/contact_image_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` · `contact_images_are_placed_at_the_bottom_or_by_hand_and_reset` | Place, restore and reset a contact image with reversible edits |
| Widget `test/device_navigation_test.dart`, `test/function_reference_fixture.dart` | `crates/openecraft-canvas/src/editor/tests.rs` · `the_cross_references_of_a_coil_and_its_contacts_lead_to_each_other`, `a_cross_reference_of_a_function_drawn_more_than_once_leads_to_the_symbol_it_names` | Follow individual links between a coil, two contacts in one zone and their repeated views |
| Widget `test/project_export_navigation_test.dart` | `crates/openecraft-core/src/render/tests.rs` · `live_reference_rows_flow_and_keep_page_links_under_every_symbol_transform`, `neighbours_keep_the_references_to_their_own_placements`, `the_links_of_a_symbol_are_those_drawn_with_it_also_in_a_reference_field` | Match wrapped reference rows to PDF links and exact symbol destinations through all rotations and reflections |
| `lib/src/resolver.dart`, `test/function_references_test.dart`, Widget `test/frame_grid_test.dart`, `test/device_navigation_test.dart` | `crates/openecraft-design/src/references/tests.rs` · `a_function_outside_the_plot_frame_is_referred_to_without_column` | Keep the target sheet without an edge zone for out-of-frame symbols |
| `test/function_references_test.dart`, Widget `test/frame_grid_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/index.rs` · `cross_references_name_the_document_kind_of_the_target_page`, `reference_format_and_structure` | Preserve the target document code and structure in symbol references |
| `test/function_references_test.dart` | `crates/openecraft-design/src/references/tests.rs` · `fields_follow_page_edits_and_missing_main_functions_after_reopen`, `a_function_and_its_placements_refer_to_each_other` | Resolve current sheet and occurrence identities after edits, history and reload |
| `test/function_references_test.dart` | `crates/openecraft-design/src/references/tests.rs` · `each_function_of_a_strip_finds_its_placements_among_many` | Follow repeated views of forty terminals by identity |
| `test/function_references_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` · `cross_references_name_the_placements_of_a_function_but_no_panel_item` | Keep mounting placements separate from schematic targets in read tools |
| `test/function_references_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/index_query.rs` · `edits_keep_the_result_equal_to_a_full_build`, `removed_pages_take_their_inputs_and_results_along`, `a_page_that_comes_back_under_its_key_is_indexed_from_its_new_content`, `a_project_replaced_by_a_smaller_one_keeps_nothing_of_the_old_pages` | Compare snapshot queries with reloaded projects across removal, reuse and replacement |
| `lib/src/resolver.dart`, `test/function_references_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/index_query.rs` · `an_unchanged_project_recomputes_nothing_and_an_unrelated_edit_too`, `an_edit_recomputes_its_page_and_early_cut_off_spares_the_merge` | Reuse occurrence order for unchanged sheets and choose the main occurrence per snapshot |
| `test/article_catalog_test.dart` | `crates/openecraft-parts/src/text/tests.rs` (4, 26, 38), `crates/openecraft-parts/src/filter/tests.rs` (21, 29, 45, 54) | Natural part number order, wildcard and long input matching, combined criteria, unfiltered results and distinct manufacturers |
| `test/article_catalog_test.dart` | `crates/openecraft-analysis/src/checks/tests.rs` (20), `crates/openecraft-analysis/tests/it/check_queries.rs` (75), `crates/openecraft-parts/src/quality/tests.rs` (25, 34, 47, 62, 79, 96) | One localized warning per group of case variants, missing fields, dimensions, quantities and document addresses |
| `test/article_catalog_test.dart` | `crates/openecraft-core/src/store/parts_index/tests.rs` (182, 210, 327, 376, 391), `crates/openecraft-session/src/session/tests.rs` (3147, 3165) | Search the current project after an edit and distinguish articles with the same code |
| `test/article_catalog_test.dart` | `crates/openecraft-analysis/tests/it/integration.rs` (97), `crates/openecraft-core/src/store/parts_folder/tests.rs` (74, 88, 101, 121) | Whole packs based on purchase quantities, local attachment ownership, round trips and name collisions |
| Widget `test/article_catalog_test.dart` | `crates/openecraft-parts/src/filter/tests.rs` (29, 45), `crates/openecraft-session/src/session/tests.rs` (3147, 3165) | Combine and clear filters, refresh matching articles on edit and undo |
| `test/device_numbering_test.dart` | `crates/openecraft-core/src/numbering/tests.rs` (35, 43, 63, 139, 154, 178) | Letter prefixes, sheet and column order, structure and sheet scope, increments, upper bounds, unplaced devices and draft sheets |
| `test/device_numbering_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/letter_codes.rs` (246, 262, 276, 285) | Swap designations without losing functions, respect occupied numbers and protect locked sheets |
| `test/device_numbering_test.dart` | `crates/openecraft-model/src/allocation/tests.rs` (34, 44, 56, 223) | Read-only preview, filling gaps, reservations within a step and undo |
| Widget `test/device_numbering_dialog_test.dart` | `openecraft/src/app/numbering_ui/tests.rs` (39, 78) | Project and sheet scope, single-step undo and unchanged history after refusal |
| `test/port_block_test.dart` | `crates/openecraft-model/src/points/tests.rs` · `points_follow_their_designations_when_the_library_symbol_loses_a_middle_pin` | Removing a middle port preserves terminal and wire endpoint IDs on both sides |
| `test/port_block_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/block_format.rs` · `the_functions_and_connection_points_of_a_device` | List function and terminal identities in definition order |
| `test/port_block_test.dart`, Widget `test/edit_integrity_regression_test.dart` | `crates/openecraft-core/src/unplaced/tests.rs` · `part_functions_not_used_yet`, `generic_functions_are_placed_as_black_boxes_not_as_earth_electrodes` | Count wiring and reference views separately and place an existing function as a port block |
| `test/mcp_test.dart`, Widget `test/edit_integrity_regression_test.dart` | `crates/openecraft-api/src/builtin/wiring/tests.rs` · `unplaced_functions_are_listed_and_placed` | Filter functions without occurrences by component and reuse the selected function on placement |
| `lib/src/domain.dart`, `test/port_block_test.dart`, Widget `test/edit_integrity_regression_test.dart` | `crates/openecraft-design/src/device_boxes.rs` · `increment`, `next_designation`, `crates/openecraft-analysis/tests/it/design_crate/device_boxes.rs` · `designations_count_on` | Suggest the next terminal designation using the highest numeric suffix on the component |
| Widget `test/edit_integrity_regression_test.dart` | `crates/openecraft-api/src/builtin/device_boxes/tests.rs` · `boxes_with_connection_points_are_drawn_by_commands`, `the_device_box_commands_make_typed_steps_that_undo` | Add or remove a port in one undoable edit and keep settings of retained ports |
| Widget `test/edit_integrity_regression_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/device_boxes.rs` · `boxes_and_points_survive_saving_and_export` | Persist terminal data and export the new designation to SVG |
| Widget `test/edit_integrity_regression_test.dart` | `crates/openecraft-panes/src/app/properties_panel/steps/tests.rs` · `a_device_box_is_edited_by_id_in_open_edits`, `a_refused_change_of_a_device_box_reaches_the_messages_and_changes_nothing` | Stale block edits leave the current revision intact |
| `test/port_block_test.dart` | `crates/openecraft-model/src/points/tests.rs` · `a_point_keeps_its_id_and_attributes_through_a_library_change_and_a_reopen`, `designations_of_its_own_in_another_order_stay_at_their_places` | Stable port and terminal references through reordering, undo and reopening |
| `test/port_block_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/device_boxes.rs` · `the_points_of_a_box_are_separate_connections`, `resizing_moves_the_points_on_moving_edges_with_their_wires`, `copies_of_a_box_keep_their_points_on_the_copied_device` | Separate nets, attached wires during resizing and distinct component copies |
| `test/port_block_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops.rs` · `a_further_placement_given_another_symbol_drops_no_points_of_its_function`, `crates/openecraft-analysis/tests/it/device_boxes.rs` · `views_only_show_points_the_device_has` | Reference views of a terminal subset and invalid bindings |
| `test/port_block_test.dart` | `crates/openecraft-analysis/tests/it/device_boxes.rs` · `repeated_designations_of_a_device_are_reported` | Identify both terminals with a repeated designation |
| `test/structure_area_test.dart` | `crates/openecraft-design/src/structure_boxes/tests.rs` (31, 67, 97, 117, 212), `crates/openecraft-model/src/model/region/tests.rs` (16, 28, 37, 156) | One-time proposals, nested rectangles, shared edges, copies and locked references |
| `test/structure_branch_test.dart` | `cli/src/tools/files/tests.rs` (94, 293, 303, 316, 329) | Exact full designations, literal names with spaces and rejecting blank lookups |
| `test/structure_branch_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/engine_object.rs` (308, 355, 422), `structure.rs` (38, 258, 524), `structure_segments.rs` (139, 154), `structure_tag_fields.rs` (228, 239) in the same directory | Nested paths across all three aspects, sheet codes, similar prefixes, stable IDs and exact undo |
| `test/structure_branch_test.dart` | `crates/openecraft-api/src/builtin/structure/tests.rs` (60, 144, 226, 354), `crates/openecraft-analysis/tests/it/design_crate/ops.rs` (714, 847), `crates/openecraft-design/src/structure_boxes/tests.rs` (117) | Queries, wiring and mounting after rename and reload, locked sheets and atomic rejection of conflicting designations |
| Widget `test/structure_branch_dialog_test.dart` | `openecraft/src/app/structure_ui/tests.rs` (174) | A project-wide edit in one undo step and unchanged project and selection after refusal |
| `lib/src/engine.dart` | `crates/openecraft-design/src/placement_ops.rs` · `set_main` | Change only the affected main occurrence flags |
| `test/component_occurrences_test.dart` | `crates/openecraft-analysis/tests/it/placements.rs` · `a_device_with_a_chosen_main_function_has_no_finding_of_two`, `both_indexes_file_an_auxiliary_function_alike` | Unique main occurrence across sheets and lookups |
| `test/component_occurrences_test.dart` | `crates/openecraft-analysis/tests/it/placements.rs` · `nets_stay_the_same_after_the_main_role_moved` | Preserve wiring and terminal warnings during role changes |
| `lib/src/validation.dart`, `test/component_occurrences_test.dart` | `crates/openecraft-model/src/placements/tests.rs` · `a_link_that_does_not_hold_says_why`, `crates/openecraft-analysis/tests/it/placements.rs` · `a_link_takes_the_function_of_the_same_device_only` | Identify invalid references to functions and terminals |
| `test/component_occurrences_test.dart` | `crates/openecraft-analysis/tests/it/placements.rs` · `values_of_a_placement_are_those_of_its_function`, `a_placement_joins_no_nets` | Shared terminal data and reference drawings outside the wiring graph |
| `test/component_occurrences_test.dart` | `crates/openecraft-analysis/src/checks/tests.rs` · `poles_drawn_one_by_one_are_one_device` | One installed piece for separately drawn poles |
| `test/component_occurrences_test.dart` | `crates/openecraft-api/src/builtin/devices/tests.rs` · `list_placements_names_the_representation_type_of_every_place_of_a_device`, `physical_devices_without_a_schematic_or_extras_remain_listed` | Occurrence modes and inventory after removing the last drawing |
| `test/component_occurrences_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/history.rs` · `a_step_that_swaps_two_device_tags_is_undone_and_redone`, `crates/openecraft-api/src/builtin/devices/tests.rs` · `renaming_the_device_takes_every_function_part_and_panel_item_along` | Stable function, part and placement ownership through a designation swap |
| `test/schematic_block_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` (1730), `crates/openecraft-analysis/tests/it/design_crate/macro_boxes.rs` (167), `crates/openecraft-analysis/tests/it/design_crate/macros.rs` (134, 322) | Independent copies, internal automatic wiring, designations and captured dependencies |
| Widget `test/clipboard_transfer_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` (368) | A block preview survives pointer motion and inserts once on click |
| Widget `test/clipboard_transfer_test.dart`, `test/sheet_context_menu_test.dart` | `crates/openecraft-core/src/transfer/tests.rs` (53, 106–244), `openecraft/src/app/transfer_ui/tests.rs` (31, 63, 197, 223) | Copying sheets between open projects, isolated IDs, locked layers and destination history |
| Widget `test/clipboard_transfer_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` (1058, 1939–2154), `openecraft/src/app/commands_ui/tests.rs` (43) | Pointer and click placement, positions across sheets and projects, detached contacts and moving main functions |
| Widget `test/clipboard_transfer_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops.rs` (315–475, 873), `crates/openecraft-core/src/arrange/tests.rs` (57–87), `openecraft/src/app/arrange_ui/tests.rs` (297) | Free designations, procurement links, grouped copies, quantities and identity across undo and redo |
| `lib/src/iec_builder.dart`, `lib/src/iec_symbols.dart`, `lib/src/iec_switches.dart`, `lib/src/iec_power.dart` | `crates/openecraft-model/src/symbols.rs`, `crates/openecraft-model/src/symbols/iec.rs` | IEC symbol construction, graphics and connection points |
| `lib/src/l10n/messages.g.dart` | `crates/openecraft-model/src/symbols.rs`, `crates/openecraft-model/src/symbols/iec.rs` | English symbol names in the generated catalogue |
| `lib/src/catalog.dart` | `crates/openecraft-model/src/symbols.rs` · `builtin` | Library key lookup |
| `lib/src/device_kind.dart`, `lib/src/catalog.dart` | `crates/openecraft-model/src/parts.rs` · `kind_of_symbol`, `crates/openecraft-model/src/functions.rs` · `default_for_symbol` | Function classification, pole pairs and switched neutral in the IEC catalogue |
| `lib/src/catalog.dart` | `crates/openecraft-model/src/symlib.rs` · `usage_counts` | Count occurrences on all sheets |
| `lib/src/symbol_replacement.dart`, `lib/src/routing.dart` | `crates/openecraft-design/src/ops.rs` · `replace_symbol`, `refuse_replace`, `replacements` | Common choices and connections following their port order |
| `lib/src/commands.dart`, `lib/src/engine.dart`, `lib/src/symbol_replacement.dart` | `crates/openecraft-design/src/placement_ops.rs` · `replace_symbol`, `crates/openecraft-api/src/builtin/drawing.rs` · `replace_symbol` | Select placements and a replacement symbol, then require the same port count |
| `lib/src/read_tools.dart`, `lib/src/mcp/schemas.dart` | `crates/openecraft-api/src/builtin/drawing.rs` · `list_symbol_replacements` | Query the choices shared by the selected devices |
| Widget `lib/widgets/project_panel.dart` | `crates/openecraft-panes/src/app/symbol_editor.rs` · `list_groups`, `builtin_def` | Show used symbols and their counts |
| Widget `lib/widgets/symbol_replacement.dart`, `lib/widgets/properties_panel.dart` | `crates/openecraft-panes/src/app/replace_symbol.rs` · `targets`, `Picker::shown`, `replace_step` | Filter choices and replace a selection in one step |
| `lib/src/validation.dart`, `test/symbol_replacement_test.dart` | `crates/openecraft-analysis/src/checks/tests.rs` · `a_symbol_that_resolves_to_no_symbol_is_an_error` | Missing library entry on a wired occurrence |
| `test/symbols_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/symbols.rs` · `pins_on_grid_and_keys_unique` | Unique keys, port grid and library index |
| `test/symbols_test.dart` | `crates/openecraft-model/src/functions/tests.rs` · `every_library_symbol_has_a_definition`, `builtin_definitions_are_consistent`, `the_definition_says_what_is_an_rcbo`, `the_4_pole_main_switch_has_4_poles`, `a_4_pole_main_switch_stays_one_in_a_project_read_as_written`, `the_symbols_of_protective_devices_have_the_pole_pairs_of_their_definition` | Function types, protected poles and main switch round trip |
| `test/symbols_test.dart` | `crates/openecraft-model/src/symbols/iec/tests.rs` · `the_iec_overview_is_complete`, `symbols_have_a_function_kind`, `multi_pole_symbols_number_their_poles`, `distribution_board_devices_tell_protected_from_switched_poles`, `push_and_pull_operators_differ` | Library coverage, terminal order and distinguishing marks |
| `test/symbol_replacement_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops.rs` · `a_replaced_symbol_keeps_its_data_and_its_wires_follow_the_new_connection_points`, `a_symbol_whose_own_definition_is_missing_is_not_replaced`, `symbols_that_name_nets_or_have_no_tag_are_only_replaced_by_their_own_kind`, `the_replacements_of_symbols_are_those_each_of_them_takes` | Retained data, missing symbols, logical markers and common targets |
| `test/symbol_replacement_test.dart`, `test/mcp_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` · `built_in_symbols_take_their_own_scale_and_refuse_others_unchanged`, `update_symbol_draws_another_symbol_with_the_data_and_wires_of_the_placed_one`, `replace_symbol_refuses_another_number_of_connection_points`, `list_symbol_replacements_names_the_symbols_all_of_them_take` | Fixed scale, port count, replacement and query checks |
| `test/symbol_replacement_test.dart` | `crates/openecraft-model/src/symlib/tests.rs` · `usage_counts_count_every_symbol_at_any_scale` | Usage across placements and sheets |
| Widget `test/symbol_replacement_test.dart` | `crates/openecraft-panes/src/app/replace_symbol/tests.rs` · `nothing_to_replace_is_refused`, `the_selected_symbols_are_replaced_in_one_undo_step` | Selection and undo |
| `test/symbols_test.dart`, widget `test/symbol_replacement_test.dart` | `crates/openecraft-panes/src/app/symbol_editor/tests.rs` · `the_index_finds_every_built_in_symbol_as_the_library_does`, `the_list_shows_the_placed_built_in_symbols_with_their_count`, `a_built_in_symbol_leaves_the_list_with_its_last_placement` | Index consistency and live counts |
| Widget `test/symbol_replacement_test.dart` | `openecraft/src/app/commands_ui/tests.rs` · `replace_symbol_opens_the_picker_and_replaces_the_selected_symbols`, `openecraft/src/app/symbol_editor/tests.rs` · `a_stale_target_is_refused_and_changes_nothing` | Picker and stale selection |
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
| Dart `lib/src/sheet_coordinates.dart` | `crates/openecraft-canvas/src/key_cursor.rs` | Starting from a base point, stepping within a sheet and choosing a point in the requested direction |
| Dart `test/sheet_coordinates_test.dart`, widget `test/keyboard_cursor_test.dart` | `crates/openecraft-canvas/src/coords/tests.rs`, `crates/openecraft-canvas/src/key_cursor/tests.rs`, `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-core/src/arrange/tests.rs` | Typed coordinates, increments, per-sheet origins, keyboard drawing, focus, selection, visible points and document changes |
| Widget `test/drawing_text_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs`, `crates/openecraft-canvas/src/editor/text_frame/tests.rs` | Repeated text placement, confirmation, cancellation, editing without a redundant undo step |
| Dart `packages/ecad_core/test/frame_grid_test.dart`, widget `test/frame_grid_test.dart` | `crates/openecraft-model/src/frame/tests.rs`, `crates/openecraft-core/src/render/tests.rs` | Reference strips, paper margins and orientation, target columns, project and structure numbering, and mixed frames |
| Dart `packages/ecad_core/test/title_block_test.dart`, widget `test/title_block_test.dart` | `crates/openecraft-core/src/forms/tests.rs`, `crates/openecraft-core/src/render/tests.rs` | Live project, page and grid fields, neighbouring sheets, property overrides, line breaks, width fitting, per-type title blocks, shared references, centred PNG logos, moving images in previews, default image slots and embedded exports |
| `lib/src/domain.dart` | `crates/openecraft-model/src/model.rs` | Scoped link keys and placement rules from `interruption_key`, `set_text_side` and `set_text_along` |
| `lib/src/continuations.dart`, `lib/src/project_queries.dart` | `crates/openecraft-design/src/index.rs` | Drawing order, stars, pairs and adjacent sheets from `interruption_targets`, `chain_targets` and `outgoing` |
| `lib/src/validation.dart`, `lib/src/continuations.dart` | `crates/openecraft-analysis/src/checks.rs` | Chain warnings from `check_interruption_directions` |
| `lib/src/model.dart`, `lib/src/continuation_text.dart` | `crates/openecraft-model/src/model.rs`, `crates/openecraft-design/src/references.rs` | Project and marker formats from `interruption_pattern` and `interruption_text` |
| `lib/src/continuation_text.dart` | `crates/openecraft-design/src/netlist/landing.rs` | Local wire destinations from `landings` |
| `lib/src/continuation_text.dart` | `crates/openecraft-model/src/frame.rs` | Frame columns and outside positions from `column_at` |
| `lib/src/resolver.dart`, `lib/src/model.dart` | `crates/openecraft-design/src/potentials.rs` | Explicit wire cross-sections and inheritance through markers from `runs` and `net_values` |
| `lib/src/continuations.dart`, app `lib/widgets/continuation_editor.dart` | `crates/openecraft-api/src/builtin/drawing.rs` | Selection edits and placement validation from `place_interruption_texts` |
| App `lib/services/continuation_layout.dart`, `lib/services/schematic_annotations.dart`, Dart `lib/src/continuation_layout.dart`, `lib/src/printed_annotations.dart`, `lib/src/printed_sheet.dart` | `crates/openecraft-core/src/render/interruption.rs` | Side and vertical placement from `side_places`, `turned_places` and `interruption_places` |
| App `lib/editor/schematic_canvas.dart`, `lib/services/project_export.dart`, `lib/services/print_composition.dart` | `crates/openecraft-core/src/render/interruption.rs` | Per-target links, rotated text and hit areas from `draw_xref`, `put_text` and `interruption_text_bounds` |
| `test/continuations_test.dart` | `crates/openecraft-analysis/src/checks/tests.rs`, `crates/openecraft-analysis/tests/it/design_crate/index.rs` | Chain ends, direction overrides, missing and multiple arrivals |
| `test/continuations_test.dart` | `crates/openecraft-analysis/tests/it/index.rs`, `crates/openecraft-analysis/tests/it/design_crate/netlist.rs` | Drawing order, unmatched pairs and equal labels in different scopes |
| `test/continuations_test.dart` | `crates/openecraft-design/src/references/tests.rs` | Landing pins, format defaults and frame columns |
| `test/continuations_test.dart`, `test/project_queries_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/potentials.rs` | Continued wire sections |
| `test/continuations_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs`, `crates/openecraft-core/src/render/interruption/tests.rs` | Side changes, manual offsets, angle checks and serialization |
| `test/continuations_test.dart`, widget `test/continuation_editing_test.dart` | `openecraft/src/app/drawing_ui/steps/tests.rs` | Undoing placement and flow changes in one step |
| Widget `test/continuation_layout_test.dart` | `crates/openecraft-core/src/render/interruption/tests.rs` | Text metrics, clearances, manual anchors, turns and individual target areas |
| Widget `test/continuation_navigation_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` | Direct navigation from each part of a multiple reference |
| Widget `test/export_print_test.dart` | `crates/openecraft-pdf/src/pdf/tests.rs` | Unicode bookmarks and text, compressed page streams, shared fonts, images and transparency masks, cubic paths and print colours |
| Widget `test/export_print_test.dart` | `crates/openecraft-core/src/plotstyle/tests.rs`, `crates/openecraft-core/src/svg/tests.rs`, `crates/openecraft-analysis/tests/it/svg.rs` | Stroke weights, layer pens, preserved fills, grayscale and monochrome output, rotated bitmap bounds, paths, pin labels and plain text |
| Widget `test/export_selection_test.dart` | `crates/openecraft-core/src/page_select/tests.rs` | Reversed and mixed ranges, duplicate and hyphenated numbers, structure paths, document codes and ambiguous selections |
| Widget `test/project_export_navigation_test.dart`, `test/pdf_drawing.dart` | `crates/openecraft-pdf/src/pdf/tests.rs` | Links and destinations limited to selected sheets in project order |
| Widget `test/project_export_navigation_test.dart`, `test/continuation_layout_test.dart` | `crates/openecraft-core/src/render/tests.rs` | Placed and rotated text with matching link rectangles |
| `test/potentials_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/potentials.rs` (73, 196, 309, 325, 342, 364, 381, 399) | Names across feed-through terminals and main poles, independent poles, renamed pins, auxiliary contacts, protective conductors and conflicting names |
| Widget `test/potentials_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/potentials.rs` (292), `crates/openecraft-core/src/render/potential/tests.rs` (60, 100, 117) | Showing the source, keeping names clear of rotated glyphs, the frame and neighbouring conductors |
| `test/wire_properties_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/potentials.rs` (84, 466, 488), `crates/openecraft-analysis/tests/it/design_crate/netlist.rs` (200), `crates/openecraft-design/src/conndef/tests.rs` (41) | Local values by field, branch isolation, source agreement and order-independent conflicts |
| `test/wire_numbering_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/wirenum.rs` (34, 69, 123, 176, 207, 240), `crates/openecraft-analysis/tests/it/design_crate/conndef.rs` (216, 249, 517, 558, 570), `crates/openecraft-analysis/src/reports/tests.rs` (291) | Fixed and reserved numbers, collisions, reversed routes, cuts, continuations and changed pins |
| `test/physical_connections_test.dart` | `cli/src/session/tests.rs` (276), `crates/openecraft-session/src/session/tests.rs` (1325) | Comparing a sequence of edits and undo with a fresh analysis |
| `test/physical_connections_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/netlist.rs` (109, 298, 309, 320), `crates/openecraft-design/src/netlist/contacts/tests.rs` (59, 78, 161), `crates/openecraft-design/src/netlist/paths/contacts/tests.rs` (23) | Separate crossings, reference symbols and explicit pins on a through line |
| `test/physical_connections_test.dart` | `crates/openecraft-design/src/netlist/paths/tests.rs` (7, 28, 43, 51, 84, 92, 111), `crates/openecraft-design/src/netlist/ends/tests.rs` (139, 154), `crates/openecraft-model/src/model/connection/tests.rs` (4) | Local ends, branches, cycles, internal continuity, lookup and reading a route in either direction |
| `test/project_queries_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/netlist.rs` (37), `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (272) | Actual connected terminals and retained branch points |
| `test/project_queries_test.dart` | `crates/openecraft-design/src/netlist/junctions/tests.rs` (336, 493) | Named arms after a round trip, net queries after insertion, removal and undo |
| `test/autoconnect_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (866, 950), `crates/openecraft-design/src/netlist/contacts/tests.rs` (100) | Splitting a selected rail and attaching through free arms |
| `test/corner_insertion_test.dart` | `crates/openecraft-design/src/netlist/junctions/tests.rs` (200, 223, 414) | Rejecting unsuitable arms and distinguishing separate wires from a connected crossing |
| `test/move_preview_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (364, 382, 904) | Sliding a tee along a wire and bending a branch past its end |
| Widget `test/connection_corner_ui_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` (1129, 1162, 1216, 1240), `crates/openecraft-core/src/render/tests.rs` (1956) | Aligning a tee to a wire and a free pin, rotating the placement tool and matching preview arms to endpoints |
| Widget `test/connection_corner_ui_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` (996), `crates/openecraft-design/src/netlist/junctions/tests.rs` (513) | Invalid arm choices and cycling through distinct orientations with stable identity |
| Widget `test/custom_properties_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/props_layout.rs` (148, 277, 646), `crates/openecraft-core/src/render/tests.rs` (1372, 1418) | Local coordinates, layers, wrapping and caption output |
| Widget `test/connection_rendering_test.dart` | `crates/openecraft-core/src/render/jumps/tests.rs` (19, 34, 42, 70, 77), `crates/openecraft-core/src/render/tests.rs` (1892) | Wire selection, graphic crossing styles, adjacent gaps and junction dots on straight arms |
| Widget `test/connection_rendering_test.dart` | `crates/openecraft-core/src/render/tests.rs` (1418), `crates/openecraft-analysis/tests/it/model_crate/props_layout.rs` (646) | Shared caption bounds, manual placement and matching coordinates in SVG and PDF |
| `test/routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops.rs` (489), `crates/openecraft-api/src/builtin/drawing/tests.rs` (1928, 1941, 1986) | Fixed symbol origins, quarter turns, restored wires and unaffected neighbours |
| `test/routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (452, 471, 531) | Separate jogs, repeated moves and a branch sliding past a foreign endpoint |
| `test/symbols_test.dart` | `crates/openecraft-base/src/geom/tests.rs` (21) | Inverse transforms for mirrored and rotated symbols |
| `test/batch_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/ops_emit.rs` (62), `crates/openecraft-api/src/builtin/drawing/tests.rs` (1962) | Move and rotation replay, undoing the return turn |
| `test/move_preview_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (507, 928) | Rapid moves and return to the start from the same initial sheet |
| Widget `test/wiring_feedback_regression_test.dart` | `crates/openecraft-session/src/session/tests.rs` (975, 999, 1521) | One undo step per drag, no history at the origin and local preview work |
| Widget `test/wire_routing_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` (933), `openecraft/src/app/commands_ui/tests.rs` (499) | Turning during a drag in both directions and rejecting a lost connection |
| Widget `test/graphics_controller_test.dart` | `crates/openecraft-core/src/arrange/tests.rs` (16, 43) | Aligning wired objects and distributing their origins evenly |
| Widget `test/sheet_commands_test.dart` | `openecraft/src/app/commands_ui/tests.rs`, `openecraft/src/app/tests.rs`, `crates/openecraft-session/src/session/tests.rs` | Named sheet edits, undo and redo, rejected commands, locked sheets and active tabs |
| Widget `test/sheet_commands_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/engine_object.rs`, `crates/openecraft-analysis/tests/it/design_crate/ops.rs`, `crates/openecraft-canvas/src/editor/tests.rs` | Object IDs, sheet copies, subpage order and clearing the current tool |
| `test/sheet_sections_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/sections.rs`, `crates/openecraft-core/src/numbering/tests.rs`, `crates/openecraft-api/src/builtin/pages/tests.rs` | Section prefixes, parents, separators, renumbering, imported numbers and command replay |
| Widget `test/sheet_organization_test.dart` | `openecraft/src/app/page_dnd/tests.rs`, `cli/src/tools/pages/tests.rs` | Moving sheets between sections and creating pages in a numbered hierarchy |
| Widget `test/view_history_test.dart` | `crates/openecraft-canvas/src/view_history/tests.rs`, `crates/openecraft-canvas/src/editor/views/tests.rs` | Back and forward views, grouped zoom, resizing, rapid steps, history limits and missing sheets |
| `test/templates_test.dart` | `crates/openecraft-core/src/page_templates/tests.rs`, `crates/openecraft-core/src/project_templates/tests.rs`, `crates/openecraft-analysis/tests/it/project_templates.rs`, `crates/openecraft-api/src/builtin/templates/tests.rs` | Built-in and saved pages, frame and part dependencies, command replay, document identity, dates, revision fields, assembly ratings and template parameters |
| Widget `test/templates_test.dart`, `test/project_template_storage_test.dart` | `openecraft/src/app/pages_ui/tests.rs`, `cli/src/tools/templates/tests.rs`, `cli/src/tools/project/tests.rs` | Undoable page template management, local template names, parameter values and creating an independent project |
| Widget `test/sheet_document_test.dart` | `crates/openecraft-analysis/tests/it/model_crate/document.rs`, `openecraft/src/app/pages_ui/tests.rs` | Inserting and replacing an attached document, undo and the file name in SVG |
| `test/sheet_profile_test.dart`, Widget `test/sheet_profile_test.dart` | `crates/openecraft-model/src/model/page_types/tests.rs`, `crates/openecraft-api/src/builtin/pages/tests.rs`, `crates/openecraft-analysis/tests/it/check_queries.rs` | Named sheet types, electrical checks and nets on draft pages, incompatible assignments and type removal |
| `test/routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (261, 1114, 1156, 1179, 1259, 1272) | Flattening steps, keeping branches separate and retaining terminal exits during a segment drag |
| `test/connect_test.dart` | `crates/openecraft-api/src/builtin/drawing/tests.rs` (518, 866) | Keeping terminal identities and poles separate while reshaping a wire |
| Widget `test/wire_routing_test.dart` | `crates/openecraft-analysis/tests/it/design_crate/routing.rs` (1139), `crates/openecraft-api/src/builtin/drawing/tests.rs` (1202, 1299), `crates/openecraft-canvas/src/editor/tests.rs` (1500, 1525, 1568) | Dragging from an immutable route, keeping both pins attached and straightening one wire across a save |
| Widget `test/wire_operations_test.dart` | `crates/openecraft-canvas/src/editor/tests.rs` (988) | Completing a wire with Enter at a valid pin |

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
