# Open ECAD

**English** · [Čeština](README.cs.md)

Open ECAD is an open-source editor for engineers who draw electrical schematics
and lay out control cabinets to IEC and EN standards. The project focuses on
the European market, starting with Czechia, Germany, Poland, Slovakia and Austria.

Draw by hand with a library of 372 IEC 60617 symbols or ask the AI assistant
to prepare a change. Preview the proposal in the drawing and decide whether
to apply it. You can undo the whole change in one step. The assistant can
handle several edits in one request. This helps keep the editor simple.

The interface and project documents are available in English and Czech. More
languages are planned. External assistants can read saved projects and propose changes to an open
desktop document through the Model Context Protocol (MCP).

**[Download the latest Windows x64 test build (ZIP)](https://github.com/jiri-one/open-ecad/releases/latest/download/open-ecad-windows-x64-portable.zip)**

[Release notes](https://github.com/jiri-one/open-ecad/releases/latest)
· [SHA-256 checksum](https://github.com/jiri-one/open-ecad/releases/latest/download/open-ecad-windows-x64-portable.zip.sha256)
· [Earlier builds](https://github.com/jiri-one/open-ecad/releases)

Extract the entire ZIP into a new folder and run `open_ecad.exe`. You need
neither Flutter nor Visual Studio to run it. The optional PDF importer is
installed separately.

## Features

- Open several projects and sheets in tabs. Organise devices by function,
  location and product, as in `=function+location-product`.
- Draw multi-line and single-line diagrams. The library groups symbols into
  14 categories. It includes relay coils and contacts, sensors, circuit breakers,
  residual current devices, motor starters, transformers, terminals, PLC inputs
  and outputs, and electronic components.
- Connect pins, add bends and continue a net on another sheet. Move and rotate
  devices together with their wires. Draw lines, rectangles and text alongside
  the circuit.
- Place devices by hand in a shared cabinet layout. Dimensions and positions
  are in millimetres. Several sheets can show the same layout at different
  scales.
- Assign catalogue items to components. A relay can have a coil on one sheet,
  contacts on another and a mounting view in the cabinet. The bill of materials
  (BOM) counts the relay once.
- Start a form with a blank table or add a BOM sheet. Materials summaries,
  component lists, assembly breakdowns and purchase lists update as you edit
  the project and span as many pages as needed.
- Set a drawing frame and title block for the project or for individual sheets.
  Select the sheets to export as PDF or SVG.
- Click the error and warning counts in the status bar to see project findings.
  Filter them by severity or current sheet. Click a finding to locate its object
  or open its editor. The panel marks new findings and counts those resolved by
  the last edit, including undo and redo. **File → Validate project** runs the
  check immediately. It covers structure, designations and connections, including
  unconnected pins. It does not assess conductor sizing, protection or compliance
  with electrical standards.

To try the editor, choose **File → Open example project**. The first
sheet shows a relay coil. The second shows a contact and a reference view of
the coil. The other three sheets show the cabinet layout and two live reports.
The example deliberately leaves some pins unconnected and some material
unspecified.

The [cabinet layout guide](docs/cabinet-layout.md) covers cable entry points,
heat dissipation, clearances, terminal grouping and how to check the BOM.

## Interface and document languages

The editor starts in your system language if supported, otherwise in English.
Choose **Application settings → Interface language and font…** to save a
preference for all projects. Choose **Use system language** to follow the
system again. Drag previews and status messages use the interface language.
The local assistant accepts commands in both languages and replies in the
interface language. Switching languages updates the text of a pending
proposal and the labels in the edit history. The proposal's commands,
drafts, open tabs, panel settings, selection, zoom and pan stay intact.

New projects start in the interface language. To change one project, click
the folder beside its name and choose **Project frames and fields… → Document
language**. This changes the default project and sheet names, title block
captions, cross-references, sheet type names, report headings and number
and date formats in drawings and PDF and SVG exports. Wiring reports and reports with a custom
template also use the document language in CSV. Other CSV reports use translated
headers, stable codes and decimal points without digit grouping.
You can undo the change. Device designations, sheet numbers and any names
or text you entered stay as written.

The command-line tool follows the environment. Pass `--lang en` or `--lang cs`
to override it, for example `dart run ecad_core:open_ecad --lang cs validate
example.ecad.json --json`. Diagnostics keep their codes and parameters in
both languages.

## Drawing with the assistant

Press **Ctrl+L** and describe a change. Compare the proposal with the original
drawing, then choose **Apply changes** to apply it or **Defer proposal** to discard
it. **Esc** hides the preview and keeps the proposal available. If the project
changes, request a fresh proposal. The editor will reject the old one.

Manual edits and assistant proposals use the same commands. Each accepted
proposal is one entry in the edit history. Requests to undo, redo or check the
project run immediately.

### Local commands

The default **Local commands** mode recognises a limited set of Czech and
English commands. It works without a language model or a network connection.
Try one command at a time.

For the two wiring commands, replace `-Q1:2` and `-K1:1` with device and pin
designations from the current sheet. The built-in example lacks these pins.
To insert a fuse, use an existing wire or connect the pins first. A single
wire must link the pins directly and have a clear straight section for the fuse.

```text
Add a motor circuit
Insert a terminal
Add circuit breaker QF2
Add a three-pole circuit breaker
Add fuse F3
Connect -Q1:2 to -K1:1
Insert a fuse into wire -Q1:2 to -K1:1
Insert a changeover contact
Insert a 4P RCD
Insert pot_l1
Duplicate selection 3 times
Rename selection to KM2
Delete selection
Check project
Findings
Connections -K1:A1
References
Undo
```

Read commands use the open project, including unsaved edits. Try
`Connections -K1:A1` in the built-in example, or select a symbol and
enter `References` to find its other occurrences. `Findings` summarises
current issues. Each summary fits up to six items in 4 KiB. Paste the
suggested command to continue from the first omitted item in the same revision.

For a JSON page, type `Read` followed by a tool name from the
[MCP section](#read-only-mcp-server) and an optional JSON object. For example,
`Read list_findings {"code":"unconnected_port","limit":5}` lists up to five
unconnected pins. A `Read` command accepts up to 64 KiB and returns up to
16 KiB. For the next page, pass `nextOffset` as `offset` and `revision`
as `baseRevision`. If a function in `list_functions` has a `nextTerminalOffset`,
finish reading its terminal IDs first. Keep the same `offset` and pass that
value as `terminalOffset`. Omit `terminalOffset` when moving to the next
function. Reads run locally without creating a change proposal.

To simulate an edit, get the current revision with `Read project_info`.
For revision 7, try
`Try {"baseRevision":7,"actions":[{"op":"insert_device","kind":"fuse"}]}`.
This uses `preview_actions` with the active sheet and selected devices as
defaults. The command accepts 64 KiB and returns up to 16 KiB of JSON.
The drawing, undo history and any proposal awaiting approval stay unchanged.

`Insert` also accepts a symbol key or a catalogue name in either language,
with or without accents.
To rename a device, select just that device. A connection proposal shows which
nets will join. When inserting a device into a wire, the assistant finds a
clear straight section and turns the device to match.

The motor circuit connects L1, L2 and L3 to the motor through a three-pole
circuit breaker and a contactor. It connects the motor's protective terminal to
PE. Motor circuits created this way share these four nets across the project.

### Optional AI model (experimental)

For free-form requests, open **AI connection settings** in the assistant panel.
Enter the Ollama URL and the name of an installed model, then enable **Use an Ollama model**. The default URL is `http://localhost:11434`. The app does not
include a model.

Open ECAD contacts Ollama only when you submit a request in this mode. It sends
your prompt, the sheet name and ID, the selected device IDs and the list of
symbol types with their catalogue names. It includes up to 200 device views on the
current sheet with their component and pin data. It omits component notes.

The [Ollama Chat API](https://docs.ollama.com/api/chat) returns structured JSON.
The model can propose devices, motor circuits and edits to selected devices.
It can also request undo, redo and project checks. Use local commands for
pin-to-pin connections and inserting a device into a wire. The assistant has
no shell or file commands and cannot plan arbitrary circuits.

The HTTP tests use simulated responses. The web app is subject to the browser's
cross-origin and HTTPS rules. See `OLLAMA_ORIGINS` in the
[Ollama FAQ](https://docs.ollama.com/faq).

### Review MCP proposals in the desktop editor

1. On Linux or Windows, open a document. In the assistant panel, choose
   **External assistant via MCP → Create pairing code**. The web editor
   does not support local pairing.
2. In the portable Windows folder, the editor is `open_ecad.exe` and the
   stdio server command is `.\open_ecad_cli.exe mcp`. Set your client's
   executable to the full path of `open_ecad_cli.exe` and pass `mcp` as its
   only argument. From source, run `dart pub get` once in `packages/ecad_core`,
   then use `dart bin/open_ecad.dart mcp`. Pass the code in the server process
   environment as `OPEN_ECAD_PAIR_CODE` using your client's secret prompt.
   Keep the code out of commands, saved configuration and model prompts.
3. List the tools or call `editor_status`. Check the reported client name and
   the local server PID in the editor. Choose **Allow this client** within
   two minutes. This grants read access to the open document, including
   unsaved changes. Only pair clients you trust with this data.
4. Choose **Review MCP proposal** to compare the drawings, deletions,
   connections and findings. **Apply changes** creates one undo step.
   **Reject proposal** leaves the document unchanged. To end access, choose
   **Disconnect and revoke pairing**. A new connection needs a new code.

After confirmation, `editor_status` returns the live `documentId`, `sessionId`,
`revision` and `now` in Unix milliseconds. Call `propose_actions` with these IDs,
a unique `requestId`, `baseRevision` set to `revision`, `issuedAt` set to `now`,
a `sheetId` from `list_sheets`, explicit `selectedDeviceIds` (use `[]` for none)
and an `actions` array from `describe_actions`. Only edits are accepted.
Check `proposal_status` with the document, session and request IDs.
Repeating an identical request returns its status. A proposal expires after
two minutes. On `editor_busy`, wait for the user to finish. On `stale_revision`,
read the current state and submit a fresh proposal with a new ID.

### Read-only MCP server

To serve one saved project over stdio, run `.\open_ecad_cli.exe mcp project.oecad`
from the portable Windows folder. From source, run `dart pub get` once in
`packages/ecad_core` and replace both absolute paths in this client configuration.
Tool descriptions and error messages follow the CLI language setting
(environment or `--lang cs|en`). Tool names, input and output schemas and
error codes stay the same in both languages.

```json
{
  "mcpServers": {
    "open-ecad": {
      "command": "dart",
      "args": ["/src/open-ecad/packages/ecad_core/bin/open_ecad.dart", "mcp", "/projects/panel.oecad"]
    }
  }
}
```

Start with `project_info` and `list_sheets`. Use `get_sheet` for symbols and
wire routes, `list_ports` for endpoints and `get_net` to trace a net across
sheets. `validate` reports diagnostics even for structurally invalid projects.
For a structurally valid project, use these additional tools.

| Question | Tools and arguments |
|---|---|
| What needs attention? | `list_findings` combines optional `sheetId`, `code` and `severity` filters. Each item includes a stable `key`, code, severity, message and available location and object IDs. Compare keys across revisions, keeping repeated keys. |
| Where is a component used? | Find its `componentId` with `list_components` by full `designation`, then call `list_occurrences` and `list_mounting`. For all other occurrences, including drafts and hidden targets, call `list_cross_references` with the symbol’s `deviceId`. |
| Which references appear on the drawing? | Call `list_reference_rows` with `deviceId`. Text targets come first, followed by contact rows (`mirror` or `cross`). Each linked row gives the exact `sheetId`, `deviceId` and `reference` in the document language. Unused contacts have no destination. |
| Which holes, dimensions and bars are on a surface? | Pass its `layoutId` to `list_drilling`, `list_mounting_dimensions` or `list_busbars`. |
| How much does the switchgear assembly weigh and how much heat does it release? | Check `cabinetTotals` in `list_mounting_layouts`. Use `list_cabinet_items` with the same `layoutId` to identify missing values. |
| How much rail space is free? | Get the `layoutId` from `list_mounting_layouts` and pass it to `list_din_rails`. Each cut reports the total free length, longest span and its start offset in mm. Omit `layoutId` to include all surfaces. |
| Which areas must stay clear? | Pass the surface’s `layoutId` to `list_mounting_zones` for the positions and dimensions of its restricted areas in mm. |
| Which functions have no occurrences? | Call `list_functions` with `componentId` and `represented: false`. Omit the filter to see every function, its terminal IDs and counts of wiring and reference occurrences, including drafts. |
| Which contacts are linked? | Use `list_terminal_bridges` for both ends of each bridge and `list_connector_pins` for matching contacts. Pass either `terminalId` to `list_physical_connections` to trace wiring on that side. |
| How full is a terminal strip? | Use `list_terminal_strips` for bodies, installed reserves and known widths. Pass its `stripId` to `list_terminal_levels` for each level's node, contact labels and wire ends. |
| What connects to a terminal? | Pass `componentId` to `list_terminals` for physical terminals and to `list_wiring_ports` for their drawing endpoints. Pass a wired terminal’s `netId` to `list_net_terminals` and `list_net_wires`. Use `exceptTerminalId` to omit the starting terminal or `terminalId` to restrict wires to those touching it. |
| Where does a potential come from? | In `list_net_wires` and `list_physical_connections`, check `potential.source` for the originating marker and `distance` for the pole count. On conflict, `conflict` identifies the second source and the resolved name is absent. |
| Where does a wire end? | Use `list_physical_connections` with a `wireId` to follow the whole path on a sheet. Each row represents one wire. Group by `firstWireId` and follow `stepIndex` from zero. At a branch, `list_connection_targets` gives the first device pin or continuation marker on each side of the selected wire. |
| Where did a wire property come from? | In `get_sheet`, `list_net_wires` or `list_physical_connections`, inspect `propertySources` for the source sheet, wire and value of each field. An unresolved conflict gives two sources and omits the effective value. `get_sheet` also returns the local settings. |
| Which wire carries a printed number? | Pass `wireNumber` to `get_net`. Narrow by `sheetId` or `series` (project ID, sheet ID, structure prefix or potential group). Check `wireMatch.wireId` and `wireMatch.wireIds`. A general `designation` matching both a port and a wire returns `ambiguous_port` with `candidates` and `wireCandidates`. |
| Which wire numbers would this series assign? | `preview_wire_numbering` returns one row per physical connection. Pass optional `start`, `step`, `prefix`, `digits`, `fixed`, `reserved`, `ranges`, `scope`, `fields` and `separator`. The `sheetId` filter and pagination apply after numbering. |
| How do I read a custom property? | Pass `componentId` to `list_properties`. For an occurrence, add `sheetId` and `deviceId`. Only shared definitions are returned. Each assigned value includes its source. |
| What would renumbering change? | `preview_device_numbering` lists old and new full designations without editing the project. Optionally pass `sheetId`, `componentIds`, `start` and `step`. Use `convertProfile: true` for class exceptions and `aboveMaximum` to override the project’s numbering preference. Include a reference-only main explicitly by ID. |
| Which symbols are used or available? | `list_symbols` accepts `usedOnly` and a library `key`. For common replacements pass `sheetId` and `deviceIds` to `list_symbol_replacements`. In `preview_actions`, pass `baseRevision`, `sheetId`, `selectedDeviceIds` and one `replace_selected_symbol` action with the returned `key`. For CLI `replaceSymbols`, pass `sheetId`, `ids`, `kind` and a unique `wirePrefix`. A custom drawing also needs `snapshot` from the matching `customSymbols` entry and `ports` for any renamed wired pins. Supply the project revision with `expectedRevision` or `--expected-revision`. |
| Which blocks can I place? | Use `list_blocks` for variants, revision IDs and parameters. `list_block_instances` lists sheet instances and interface pins. Preview `insert_block`, `update_block`, `save_block` or `detach_block` individually with `preview_actions`. The response includes `bomChanges`. |
| Where does a connection continue? | Use `list_continuations` with `linkId` for the whole net or `fromMarkerId` for a marker’s configured counterparts. |
| How do I find a contact copied on its own? | `list_components` returns `auxiliaryOnly: true` and omits `rowKey` until an article is assigned. |
| How do I find a cable and its ends? | Set `cable: true` in `list_components`. The `cable.from` and `cable.to` fields can hold a device ID or external destination and a gland ID. Look up each device or gland by its `componentId`. |
| Which components make up a bill of materials row? | Take a `rowKey` from `list_bom_items` or an `articleId` from `list_articles` and pass it to `list_components`. |
| What does one unit of an article require? | Pass `articleId` to `list_article_parts` to get required accessories and assembly members, including nested quantities. |
| How many parts does the project require? | Use `list_bom_parts` for the assembly breakdown. Use `list_bom_items` for purchase quantities, whole packs and surplus. Neither query returns prices. |

Project-wide findings come first, followed by sheets in drawing order.
Within each group, findings sort by code, key IDs and then current object IDs.
When wires compete for the only available route, `list_findings` reports
`no_route` on the later wire in document order.

`list_cross_references` puts the main occurrence first and uses the project’s
ordering for the remaining targets. By default it follows sheet order, Y, X
and device ID. `isPreferred` marks the chosen view of each function. To read
the visible rows from the CLI, run
`dart run ecad_core:open_ecad references project.oecad <device-id>`.

`list_ports` and `get_net` sort by full designation
and then endpoint ID, with unnamed corners last. `get_sheet` groups devices,
continuation markers, corners and wires in that order. Devices sort by full
designation and markers by label, with ID breaking ties. Corners and wires
sort by ID.

Unknown IDs return an error such as `missing_sheet`. Valid IDs with no
matches return an empty page.

Lists start at `offset` 0 and default to 20 items. Set `limit` to 1–50.
Pages can be shorter to stay within 256 KiB of items. Repeat the same query
with `nextOffset` as `offset` until `nextOffset` is absent. An optional
`baseRevision` guards against reading a different revision.

`describe_actions` lists the editor assistant’s action schemas. To simulate a
batch in memory, pass `preview_actions` the `revision` from `project_info` as
`baseRevision` and an `actions` array of 1–20 actions (up to 100 commands).
The default target is the first sheet with no selection. Use `sheetId` and
`selectedDeviceIds` to specify a different target or selection.

On success, `valid` is true. `revision` identifies the original snapshot,
`newRevision` the simulated result. `createdIds` are provisional. `affected`
lists created, updated and deleted objects. `introduced` and `resolved` use the
same format as `list_findings`, and `persisting` counts remaining findings
from the original snapshot. If `requiresConfirmation` is true, `wireNumberReview`
lists the original bindings, proposed paths and choices for the editor.
The simulation leaves the project unchanged. A rejection returns `valid: false`, a `code`
such as `stale_revision` and a localised `message`. The UTF-8 encoded
`structuredContent` must fit in 256 KiB. The full JSON-RPC response,
including its text copy, is limited to 1 MiB. Reduce the batch or selection
on `limit_exceeded`.

Use `validate` alone to keep the same revision. A snapshot has no history
for `undo` or `redo`. Placement uses drawing geometry. The editor also
measures text, so placement can differ. In this mode the server cannot write files or
connect to the editor. Restart it to read a newer revision.

The server supports [MCP 2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28)
and the [2025-11-25 handshake](https://modelcontextprotocol.io/specification/2025-11-25/basic/lifecycle).

## Symbols and terminals

In **Symbols**, choose a category or search by name, function or key. Czech
searches ignore accents. Try `RCD` or `circuit breaker 3P`. Choose **1P** to
**4P** to filter by pole count. The filter icon in the search field shows
only symbols used in the project, with their counts across all sheets.

Open **Symbols → Project symbols → Copy an IEC symbol** to name a drawing,
set its scale and edit pin keys and labels. Scale belongs to the definition.
Enter a library name to group symbols. Move libraries or individual definitions
up or down, then export one library or all of them as an `.oecadsymbols` file.
To bring a drawing into another project, import the file and choose a symbol.
On a name conflict, keep the local drawing, accept the incoming version or save
a separately named copy.

Built-in IEC symbols follow the installed catalogue. Project symbols keep the
drawing saved at placement. Review a new revision and untick any occurrences
that should keep their current drawing. If a connected pin disappears, choose
its new pin before applying. Removing a definition keeps the drawings on the
sheets and raises a missing-key warning.

Select one or more devices on a sheet and choose **Properties → Replace symbol…**.
The picker offers compatible library symbols with the same number of connection
points. Review the mapping of ports to terminals. By default only the drawing
changes. **Also change the function type on this component** previews the
mapping across sheets and keeps the function and terminal IDs. Wires and
labels follow the mapped ports. A lost automatic alignment
becomes a routed wire. If a replacement would create another connection or
block a route, the edit is rejected. Undo restores the whole selection in one step.

Symbols snap to a 10-unit grid. Zooming out hides some grid points. The editor
reserves space for symbols, pin numbers, labels and wires. Labels can move when
a description grows or a cross-reference appears. **OCCUPIED** means the spot
is occupied. Choose a free spot when placing, moving or pasting objects.

When placing a device automatically, the assistant looks for a free spot that
preserves existing connections and avoids connecting the device to unrelated
pins. Explicit `x` and `y` coordinates in an action can create an automatic
connection.

Choose **Terminal** to select a terminal strip and one to four connection
directions. The first terminal creates a new strip if needed. Each click adds
a separately numbered terminal. Space terminals 20 units apart to line them
up with a three-pole circuit breaker. Press **Esc** to finish.

PE, N, disconnect, fuse and four-wire terminals use the selected strip or the
default strip in the current structure. Sharing a strip creates no electrical
connection between terminals. Potential, interruption and earth symbols belong
to a new or existing net and add nothing to the BOM.

Open **Devices → Terminal strips** to move whole bodies, preview renumbering,
add installed reserves or place an isolated level. A body has one article and
one mounting width. Level 1 shows the terminal number, while higher levels
show a suffix such as `7@2`. Set the level separately from the number. The
strip order leaves drawing and mounting positions unchanged.

An installed reserve counts in the BOM even without a drawing symbol. Mark
loose purchase spares separately. Contact counts use wiring symbols on
analysed sheets. Known widths exclude missing dimensions and accessories.

Open **Devices → Bridges and connectors** to join two levels on separate
bodies of one strip. Disconnect an edge to split a chain. Bypass an inner
member to connect its neighbours explicitly. A copy keeps only bridges
whose two levels you selected.

Pair a plug with a socket to connect contacts with matching designations.
Pairing releases former counterparts. Missing contacts remain open. Bridges
and paired contacts carry potential while each wiring run keeps its own
cross-section. Check part compatibility and ratings separately. For PE,
also verify protective contacts and bonding. The `terminal-strips` CLI
report includes both bridges and connector pins.

For adjustable feed-through terminals, the strip designation appears once at
the start of each continuous row, including in PDF and SVG. To hide it,
double-click the first terminal, select **Hide terminal strip designation** and
choose **Apply properties**. The setting stays with that terminal if another
becomes first. Numbering, wiring and quantities stay the same. Use **Select terminal strip on sheet** to move all the strip's symbols on that sheet together.

## Wires

Press **W** for **Wire**. Click the first pin, any bends and the destination
pin. The preview follows the pointer. **Esc** cancels the unfinished wire.
One undo removes the completed wire and all its bends.

In **Select** mode, drag a straight section of a manual wire sideways. Both
pins stay connected. Press **Esc** to cancel. Right-click the wire or open
**Properties** and choose **Straighten wire** to remove unnecessary bends.
The wire keeps its chosen detour around obstacles. For an automatic
connection, choose **Convert to manual wire** before dragging.

Facing pins on a clear horizontal or vertical line can connect automatically.
Manual wires stay attached when you move or rotate a device. Wires leave pins
along their outward axes and turn at right angles. Routing assumes 90° rotations.

The editor keeps the simple route if it is clear. If an obstacle blocks it,
the editor looks for a detour through your bends in order. It checks the
whole route, including both ends. Wires can cross without connecting.

Drag a device, continuation marker or junction to preview the change.
While dragging or holding an arrow key to move the selection, **R** turns
each symbol about its origin and each graphic about its centre.
Use **Shift+R** for the opposite direction. With a custom rotation shortcut,
add **Shift** if that combination is free. Right-drag still pans the view.
Release the mouse or arrow key to apply the move and rotation together.
If the editor offers to split a wire, press **Enter** to confirm the split.
Press **Esc** to cancel.
The editing menu can also align origins or space three or more objects
evenly between the outermost two.

**− Lost connections** and **+ New connections** show the counts, including
automatic connections. The preview also warns if a corner would cut a wire.
**Unverified route** means the editor needs more time to check the route.
When you release the pointer, it finishes the check and rejects moves that
would unintentionally split or merge nets.

The search covers a limited area and stops after a set number of steps.
If the editor cannot route a new wire, the status message starts with
“No clear route for the wire.” The command-line tool reports `no_route`.
Move a device or adjust the bends near the reported coordinates. If several
pins share a point, the editor asks you to choose another pin. The command-line
tool reports `ambiguous_port`.

The editor rejects an edit that would block the new route or skip a bend.
An existing blocked wire stays connected. A red exclamation
mark shows the conflict in the schematic, SVG and PDF. Click the mark in the
editor to select its wire even if no line is visible. If the click also hits
another mark or the line of a different wire, the editor shows a warning and
selects no wire. Try clicking a clear part of the mark or wire.

### Inserting a device into a wire

Align both opposing pins of a two-pin device with one straight section of wire.
The gap must be clear of other connections. When the wire lights up and
**Click to insert into wire** appears, click to split it. Each half of a manual wire
keeps its bends. An automatic connection becomes two automatic connections.
One undo removes the device and restores the original wire.

To break a manual wire, place a single connection corner or drag it by itself.
Drop its centre directly on a straight section of the stationary wire.
Moving a corner with other objects never cuts a wire. If more than one wire
passes through the drop point, the editor rejects the move, even for a group.
A cut keeps only the connections in the directions of the two arms. You can
undo the corner and the wiring change together.

### Wire properties

Select a wire and choose **Wire properties** in **Properties**. Enter the
cross-section in mm², colour code or wire class for a manual segment. The
colour code records the insulation colour and leaves the drawing unchanged.
To edit an automatic connection, convert it to a manual wire first.

Each local value takes precedence. Clear a field to use the value shared by
the other segments of the same wire. The dialog identifies the source sheet
and segment. If the sources disagree, it shows both and leaves the inherited
value unset. There are no automatic defaults.

On analysed sheets, values pass through bends and unambiguous pairs of
continuation arrows. Branches and terminals stop them. Cutting a manual wire
preserves local settings on the retained parts. Moving or reconnecting a
segment recalculates inherited values.

### Numbering wires

Select a wire and choose **Preview wire numbers** in **Properties**. The
selected connection appears first. The series uses the natural order of
full sheet designations, then frame column and position. Moving a sheet
in the list keeps its place in the series. A bend keeps the number. A branch
or pin ends the wire, so the two sides of a feed-through terminal get separate numbers.
One number spans sheets only for an explicit pair of markers with one
wire at each end. Locked sheets keep their numbers, positions and reservations.
Excluding a sheet from analysis preserves the numbers already assigned to it.

Set a prefix, first number, increment and minimum digit count. Enter fixed
numbers beside individual connections and separate reserved numbers with
commas. With prefix `W`, three digits, start 10 and increment 10, fixing
`W010` on a later connection and reserving `W020` makes `W030` the first
automatic number. The check ignores case and leading zeroes in numeric
parts. Use Latin letters, digits 0–9, spaces and the separators
`. + - _ / = : ( ) [ ] # @ %`. Spaces are trimmed and collapsed. Numbers
are stored and printed in NFC. Letters with identical printed outlines
share a lookup key. Only identical fixed labels on the same net can
share a number in the project.

Open **Numbering settings** to restart the counter per structure, sheet
or potential type. Sheet series include the sheet number. Other separate
series include the structure prefix (`S0` for no structure) or potential
type (`P` supply, `PE` protective, `U` unknown, `X` conflict).
Choose the field order and separator and reserve counter ranges such as
`1–9, 20–29`. Column formats require a frame address.

Use **Find properties** to look up a number from the drawing or wiring
list. Choose **Wire number** to restrict matches to wires, optionally on
one sheet. Select a result to open that sheet and select the wire.

**Apply numbers** stores the series and assignments in one undo step.
Closing without applying leaves them unchanged. New paths and copies get
free numbers. Each cut keeps its numbers for one paste into the same project,
even after saving and reopening it. When making several cuts, keep each
clipboard entry so you can paste them in any order. **Release numbers of
cut wires** in Settings ends all pending moves.
Check the proposed assignment after a pin or continuation partner changes,
an ambiguous split or a join. Choose which number to keep. Discarded
numbers stay reserved unless you release them. If another wire still
uses a number, the reservation
takes effect when the last wire releases it.

Drag a number to move it. Right-click it to restore automatic placement.
Each part of a paired path has its own position. Use **Show wire numbers
in this project** in Settings to control the drawing and printout. Unlock
sheets with numbered wires before changing visibility. Manual positions
follow the midpoint of the longest wire segment. Only printable layers
affect automatic placement in SVG and PDF. If any character overlaps the
drawing or extends beyond the paper edge, the export omits the entire
number. Open the warning in the export dialog to see the sheet, wire and
reason. Wiring reports keep the numbers and distinguish fixed and assigned
values.

The same example in the built-in assistant uses the MCP tool and its
arguments. Replace `wire_contact` with any wire ID on the connection in
the current snapshot.

```text
Read preview_wire_numbering {"prefix":"W","digits":3,"start":10,"step":10,"fixed":[{"wireId":"wire_contact","number":"W010"}],"reserved":["W020"]}
```

The read-only query uses saved settings for omitted fields. Compare the
proposed `number` with `storedNumber` on the same `conductorId`.

## Report templates

Open a BOM sheet’s properties, select its content and choose **Edit report
template**. In **Columns and headings**, select the columns, move them with
the arrows and set their relative widths using weights. Leave a heading blank
for the translated name. In a component list, only the device cell links to
the drawing.

Use **Rows and pagination** to filter, sort or group by any column, including
hidden columns. The filter matches the entire value in the document language
and ignores case. Use `*valve*` to find longer descriptions containing that
word. A question mark matches one character. Separate patterns with a
semicolon. Each group can start on a new page. Totals keep units, currencies
and assembly parts separate and flag unspecified quantities.

Use **Preview changes** to check the frame and title block on continuation
pages. Apply the template and save the sheet properties. You can copy a
template from another report of the same kind. **Save as sheet template…**
also saves the frame settings and turns off price display.

CSV includes groups and totals with the header only once. To read a saved
report, use its sheet ID.

```sh
dart run ecad_core:open_ecad report project.ecad.json --sheet sheet_components --csv
```

```text
Read list_report_rows {"sheetId":"sheet_components","limit":20}
```

To change the template, use `set_report_template` as a single action with
keys from `availableFields`. An empty `template` object restores the defaults.

## Wiring reports

Open the properties of a BOM sheet and select **Wiring**, **Terminals**,
**Connection points**, **Potentials**, **Labels**, **Mounting materials**,
**Cable list**, **Cable core schedule**, **Harnesses**, **Harness branches**
or **Harness accessories**.
The wiring list uses the same paths and order as the wire number preview.
The terminal report lists each level in strip order, followed by connector
pins. Connection points include installed terminals without a symbol and
combine all views of each physical contact. Potentials include contacts
linked by bridges and mated connectors. Labels provide text for printing. Use recorded quantities for ordering.
Material rows and the breakdown of installed assemblies can overlap.

Use the address printed in **Connection points** to find a pin in the
drawing or query its net with `get_net`. Each side of a paired connector
has its own address. A block can identify the pin without specifying a
side. The drawing and reports then mark that side as undetermined.
Wire-end labels include the scope of the target, for example `24 V [A]`.
You can paste an address straight from a CSV cell, including its protective
apostrophe. For a terminal level number, pass the strip's `stripId`. For a
local port name, pass `sheetId`. An ambiguous match lists the candidate
endpoints so you can select one explicitly.

Read the same rows without creating a sheet using the CLI or the built-in
assistant.

```sh
dart run ecad_core:open_ecad report project.ecad.json wiring
dart run ecad_core:open_ecad report project.ecad.json wiring --csv > wiring.csv
```

```text
Read list_report_rows {"kind":"wiring","limit":20}
```

Both accept `wiring`, `terminals`, `connectionPoints`, `potentials`, `labels`,
`mountingMaterials`, `cables`, `cableCores`, `harnesses`, `harnessBranches` and
`harnessParts`. Each row includes a source key,
component IDs and cells in column order. The project sets the report language.
For a long row, keep the same `offset` and pass `nextPartOffset` as `partOffset`.
Append the IDs and concatenate each column until the response omits
`nextPartOffset`. Then continue with `nextOffset`.

## Project catalogue

In **Articles**, enter words from a name, part number, manufacturer, ID or
specification. Each word must match somewhere in the entry. A pattern such
as `XY-?` matches a whole field, with `?` for one character and `*` for any
number of characters. Filter by manufacturer or unit, or show missing fields
and duplicate numbers. Matching numbers under the same manufacturer produce
one warning. Each article keeps its own component assignments.

Open an article to attach local documents or enter a pack size in pieces or
metres. The catalogue shows the number of whole packs for the known quantity
to purchase. For example, 13 pieces in packs of six require three packs.
The BOM still lists 13 pieces. The project embeds the attached files.

For an article measured in pieces, open **Functions and parts**. A function
template specifies a symbol and its terminal designations in port order.
Add required accessories or assembly members with a count per unit.
The editor rejects circular references.

Choose **Replace part** in device properties or the component menu. The preview
totals the parts in nested assemblies. This breakdown is separate from the
BOM and purchase totals, which use recorded components. Replacement preserves
quantities, terminals and connections across all views and rejects incompatible
templates. You can add unused templates as free functions when confirming.
Undo restores the whole change in one step.

## Cables

In **Devices**, choose **New cable**. Enter a designation, type and core
count. Select an article measured in metres. Leave the length blank if it
is unknown. The bill of materials counts the length of the whole cable once.

For each end, you can select an installed device or describe an external
destination. To assign a gland, add it to the inventory as one installed
piece of material and select it at that end. Its quantity stays at one.
Clear the link in the cable before deleting the device or gland.

Cable designations must be unique among cables. When a device has the
same designation, look for **Cable** before the designation. Renaming or
replacing the article affects only the selected item. **New cable of this
type** copies the type, core count and article. Enter the new length and
ends separately. Recording cable ends leaves the wiring unchanged.

For a multi-hole gland, set the number of holes on the material item and
select a free hole at each cable end. Deleting the cable frees the hole
and keeps the gland in stock.

Open **Cores and shield** from the cable menu. Select a wire by its ports
and sheet in a core row. Renaming or reordering cores keeps their connections.
Release the core before changing the wire endpoints. You can leave the shield
open or terminate it at the start, the finish or both ends of the cable.

To assign several wires at once, draw a straight line across them. Select
the line and choose **Assign cores across a line** from the cable menu or
in **New cable**. The editor fills free cores in the direction of the line.
If there are too few cores, the entire edit is rejected. Drag labels to
reposition them. Right-click the line to align its labels or restore
automatic placement.

When copying a schematic to another project, create a new cable or choose
an existing cable to use its free cores. Only complete connections transfer.
An existing destination retains its own ends and shield.

**Cable list** shows length, core usage, recorded destinations, glands
and shielding. **Cable core schedule** lists spare cores and shows the
actual ports, sheets and wire properties for each assigned core. In the
schedule template, group rows by cable and enable a page break per group.

The assistant can preview `set_cable_cores` to edit the table or `mark_cable`
to use a line returned by `get_sheet`. Submit each action on its own.

## Harnesses

Select wires on the schematic and choose **New harness** in **Devices**.
You can add connections from other sheets in the list. Each physical
connection can belong to one harness. Optionally enter the minimum length
between the two pins in millimetres.

In **Branches and accessories**, set each branch name and length from the
centre to the device. A wire follows two branches. For example, branches
of 400 and 250 mm give a wire length of 650 mm. The report lists core
lengths separately from the whole cable length. The bill of materials
includes conduit or sleeving by length, fastenings by quantity and end
treatments for the selected pins.

When a cabinet route is available, the branch follows it automatically.
A route on one surface splits halfway. A door route splits at the hinge.
Each side takes half the reserve and loop. A shared branch uses the longest
required section. Clearing **Use cabinet route length** or removing the
route restores the saved manual length. The project check still compares
a manually sized wire with its available route.

Choose **Add nailboard sheet** to fit the drawing to the sheet. Run the
project check after rewiring. Remove any lost connections in the harness
and select their replacements. Delete the nailboard before removing a harness.

Use `list_harnesses` for the MCP overview and `list_harness_topology` for
branches, pins and accessories. Preview each change separately. Use
`set_harness` to replace the wire selection, `set_harness_branch` to edit
a branch, `add_nailboard` to add a sheet and `delete_harness` to remove a harness.
Setting `lengthMm` switches a branch to manual length. Set `useRoute: true`
to follow the route again.

## Cabinet layout

On a cabinet sheet, use **View and scale** to set the surface dimensions.
Under **Enclosure and DIN rails**, select an enclosure and plate from the
inventory if needed. Use separate named surfaces for a plate, door or side
panel. They can share an enclosure. A component already placed on
any surface cannot also serve as its plate or enclosure.
Enter usable depth, edge margins and
restricted areas in millimetres. Keep components and their clearances
outside the crossed rectangles. A rectangle crossing a rail reduces the
available length.

Enter the profile type and the start of each rail's centre line. Horizontal
rails run right and vertical rails run down. The cut length includes the
reserved ends. Link cuts to installed stock to check for a shortfall, excess
or unknown length. Purchase pack rounding is separate.
If other surfaces use the same stock, a sheet template keeps the selected
cuts and leaves the installed length blank. Enter the length for the new
surface before using the purchase list.

Choose **Place component** or open **Rail, entry and clearances** for an
existing placement. Enter the manufacturer's clearances before rotation.
Enter the required rail type if known. To check mounting heights, enter
the elevation of the surface's bottom edge and the allowed height range
of the component centre above the floor. For external terminals, select
the cable entry edge. An arrow inside the device points inwards from
that edge. A diamond inside the device marks a direction awaiting
confirmation. If the mark does not fit, match the circled number in
the device to the same circled number in the legend. The project check
identifies parts beyond the paper edge, missing marks and details that
could not fit in the legend. All sheets still export. Use only the power
dissipated inside the enclosure and leave unknown losses blank.

**Suggest a rail position** checks the selected rail or searches all rails
when the component is free on the surface. You can also snap to the nearest
available space on a selected rail using the entered centre coordinates.
Review and confirm the position. Other components stay in place. Dragging
a mounted component follows the rail axis. Drag a free section of the rail
or edit its start point to move the entire row in one undoable step. A
collision or insufficient clearance cancels the move. Confirm removal of
an occupied rail to leave its components in place without the rail. All
views share the same positions.

### Mechanical views and totals

Choose the front, rear or a drilling layout under **View and scale**. Rear
views mirror the selected area. The scale and crop apply to this sheet only.
All views use the same physical positions in millimetres.

Open **Mechanics and totals** to add holes, rectangular cutouts, straight
busbars and dimensions. Enter positions from the top left of the front face.
Attach an opening to a device centre or the start of a rail or bar to move
and rotate it with the part. Drilling coordinates are measured from the
bottom left of the front face, including on rear views. A dimension measures
the two specified points on the surface. Match compact references for
openings (H), dimensions (M) and busbars (B) to the legend or the rows in
**Mechanics and totals**. On a dense drilling sheet, match the circled
numbers in the enlarged detail to the legend. Use the listed coordinates
for drilling. The detail is not to scale. Opening outlines and centre marks
stay in the drawing, clipped at the crop and paper edges. The project check
reports overlapping holes and insufficient clearance using their physical
dimensions. If a label or dimension cannot fit, the export identifies the
omitted item and the reason.

To copy the mechanical contents, clear the selection and press Ctrl+C.
Open the destination mounting surface and press Ctrl+V. The copy keeps
the original coordinates, including the links to the copied owners.
A part supplied with the enclosure or plate uses the existing supplier
on the destination surface. When copying between projects, cable ends on
an enclosure or plate use the corresponding part on the destination
surface, even if the cable ran to another surface. Within a project,
ends on other surfaces retain their original targets. A missing or
ambiguous match stops the paste and identifies the cable and the affected
end. Check the assembly contents and available quantities before changing
suppliers.

Record each bar and its conductor separately. Use the manufacturer's dimensions
and clearances. A conductor label creates no electrical connection. Enter
the mass of one complete piece or one metre on the article. The totals cover
all surfaces sharing the enclosure, counting each piece once and using the
actual cut lengths. For nested assemblies, record the supplying component
and its included members at each level. The total then uses the complete
assembly mass even when a member has no separate mass. Enter only internal
power loss on each placement and bar. Check **Contributors** for missing
values before using a subtotal.

## Purchase lists

Open the properties of a BOM sheet and select **Purchase list**. The report
combines purchases for each article before rounding up to whole packs. It
excludes stock and items supplied with another component. Surplus stays
separate from spares. For **Assembly parts and accessories**, the report
counts the parts inside each recorded article without ordering them again.

Enter an optional price per piece or metre and a three-letter currency code
on the article. Leave both fields blank for an unknown price. To show prices
on a purchase sheet and its exports, select **Include prices and currency
totals**. Totals use the quantity to order and keep currencies separate.
With incomplete quantities the report shows the cost of covering known
demand and marks the subtotal as incomplete. The project file stores entered
prices even when the report hides them.
Project and sheet templates omit prices and start with price display off.

## Device references

Hover over a device in the schematic or cabinet layout to see its designation,
description and available catalogue data. The tooltip hides while you draw
or drag. To edit a device, double-click it or select it and press **F4**.

Choose **Set as main function** in the properties panel to make one specific
occurrence the target of links. Other views of that function show where the
main occurrence is. By default the editor prefers wiring views on analysed
sheets, then follows the function order in the component definition. Each
function initially points to its first wiring view in sheet order, including
drafts. If you omit drafts, links use the next available view without erasing
your choice. Changing the preferred view of the main function moves the main
target too. This leaves the view mode and BOM quantity unchanged.

Open **Cross-references and contact images** in Properties. The default shows
all targets, including drafts. You can omit drafts, sort by function order
or natural order of the first terminal number, or show only the first target
of each function for each sheet type and view mode. A coil lists distinct
contacts even in the same zone. A contact links to the main occurrence and
its own other views. A separate copy has its own links.

Within the same section and structure, links show the local sheet number
plus the document code if it differs. A sheet number stays intact if shortening
it would make it empty or ambiguous. Elsewhere links show the full designation.
The address includes the drawing zone, or X/Y coordinates when zones are off.
**(M)** marks the main occurrence. Hold **Ctrl** to underline a link and
**Ctrl+click** to open the sheet, centre the view and select the target at
the current zoom. The properties panel retains the full list even if you hide
the text. A component, function or individual occurrence may override
inherited text visibility.

Automatic contact images at main coils and overload relays are off by default.
Enable them for the project or override the setting on a component. An image
links each contact function to its preferred occurrence. Only those targets
leave the text list. Hiding text leaves the image visible. Both **Rows with
pin labels** and **Cross with references** show unused contacts at the end in
function order, without links. Neither form changes terminal numbers. You can
drag an automatic image or reset its position while keeping the inherited
visibility setting.

**Ctrl+click** a placement in a mounting view or a designation in a component
report to follow the same preferred view and draft filter as the drawing.
If there is no explicit main and several wiring functions remain, choose
the function and sheet. **Show in mounting
layout** in the schematic properties selects the placement. If several views
show it, choose one of those views.

Deleting a symbol removes its wires and keeps the component, functions, article
and placement. In **Devices**, **Delete entire component** lists affected
sheets, wires, placements, functions and the assigned article before confirmation.
Deleting an unused component requires the same confirmation. Resolve dependencies first.
One undo restores everything. **Transfer entire function** moves all its
occurrences to another component. Map each terminal explicitly. Connected
terminals or an ambiguous mapping block the transfer.

**Devices → Unplaced functions** lists functions with no drawing or with
only references or drafts. Templates and spares are optional. Select a function
to start with its catalogue symbol. A different symbol may require explicit
port assignments even when the counts match. For a generic block, select a
subset of the terminals to draw a cutout. Wire each terminal in one place.
Add terminals in a full block or a new function. Copying creates a new component.
Use another occurrence to share the original one.

Use **Rename branch** in the sheet or component tree to change one level
throughout the project. The dialog counts all sheets, components and terminal
strips on that path, including descendants in other groups. Renaming `+A+R1`
also changes `+A+R1+Cab` and leaves `+A+R10` alone. An existing target branch
or a duplicate full designation blocks the entire edit. You can undo a
successful rename in one step. Choose **Move branch** to enter a different
parent, one level per line. Review the old and new designations. A change to
a designation printed on a locked sheet blocks the entire operation.

In sheet properties, add a rectangular structure area. Saving the sheet keeps
existing component designations. **Apply the suggested paths once…** uses the
position of the main wiring symbol. Each aspect uses the manual path first,
then the innermost area defining it, then the sheet. Choose a source for
conflicting overlaps. Confirmation saves the sheet and affected components
in one undo step. Moving a symbol later keeps its designation.

In **Devices**, choose **Renumber devices** to preview new numbers by sheet,
frame column and position of the main function. Set the first number and
increment for each series of letters within a structure. Clear a checkbox to
reserve that designation, or limit the preview to the current sheet. The
default fills gaps. You can start above each series’ previous maximum instead.
Only structured codes such as `K7` qualify. Check a reference-only main
explicitly to include it. Protected components and those with any locked
occurrence or mounting view keep their designations. **Apply changes** records
one undo step. Reopen the preview after any edit, undo or redo.

Use the settings button beside **Renumber devices** to save a project profile.
The standard edition and class list are drafts awaiting approval. By default
new components use the catalogue letters. Class exceptions apply to new
insertions. To convert existing designations, select the conversion option in
the preview and confirm the changes. Set the class and protection flag on the
component. A secondary contact never changes the class. Protection applies
to renumbering and stays with the original component when you make a copy.
Within one structure, `-K1` and `-k001` reserve the same number. The printed
designation keeps its original spelling.

## Device properties and captions

In **Devices**, choose **Find properties** to search one field or all
built-in fields. The search ignores case and Czech accents by default.
Choose **Match case and accents** for exact text or restrict the search to
whole words. Results show the value with its unit and the source of the value
(component, article or occurrence). Select a result to jump to the drawing
if the component has a symbol.

Choose **Description** or **Location** and turn on **Replace text**. Leave
the replacement blank to delete the matching text. Review the changes and
clear any components to skip. Editing the replacement keeps those choices.
Each change affects all occurrences. A locked sheet or mounting view protects
the whole component. **Apply changes** saves the selection in one undo step.

When editing a component, use **Remove override** on a dimension to follow
the article again. Other dimensions keep their overrides. The canvas, SVG
and PDF use the same caption lines and positions, including manual placement.

### Custom properties

Open **Devices → Custom properties → Definitions**. Choose the object class
and value type. For length, voltage, current or power, select the display
unit and zero to three decimal places. Unit conversions must be exact.
Under **Values**, choose the property and object. A component property can
inherit its article value and allow an occurrence override. Saving pins even
a value equal to the default. **Remove override** restores inheritance.
Empty text and zero both count as values.

**Import values** accepts a JSON array. Each row needs the `propertyId` shown
in the definition, `objectId`, `scope` (`component`, `article` or `occurrence`)
and `value`. Add `sheetId` for occurrences. Write integers as whole numbers
without a decimal point or exponent, in the range ±9,007,199,254,740,991.
Enter quantities as strings such as `"230 V"`. Use `null` to remove an override.
Check the preview before applying the changes.

When pasting or inserting a sheet template, map conflicting definitions
to compatible properties or create separate definitions. New definitions
start with private MCP access. Existing ones keep their access settings.
Copying just a secondary symbol keeps its article as a source of property
values and subtitle text without adding a purchasing requirement.

You can allow MCP reads or enable proposals for a component property. Send `set_property` and
`reset_property` in a separate proposal with `componentId` and `propertyId`.
Setting a value also requires `value`. Each proposal awaits approval in the editor.

Use **Caption schemes** to set a default for a symbol type, including
generic blocks. Check the affected occurrences before applying a scheme.
When creating a local override, you can reuse a previous manual position
for the first unanchored field. Each field follows the symbol’s rotation
and mirroring. When the destination has a custom scheme, a pasted symbol
keeps its standard caption as a local override. Remove the override to use
the destination scheme.

Screen-only fields leave printed labels and references in place. If a
destination layer has different settings, choose a matching layer or
create one with the original settings. If any line extends past the paper
edge, SVG and PDF omit the whole field. A warning identifies the sheet,
occurrence and field number. Adjust wrapping, scale or position to fit.

## Single-line and multi-line diagrams

On a **Single-line diagram** sheet, one line represents several conductors.
On a **Multi-line diagram** sheet, each conductor has its own line. A three-pole
circuit breaker still has three poles in either representation.

Open a schematic and choose **Devices → Compare schematics**. The list pairs
power functions by component and function ID across sheets included in
electrical analysis. Select a sheet to jump to the symbol. A discrepancy
points to the physical terminals involved.

On a single-line sheet, draw a wire between two groups of ports that share
a point on each block. The networks and the wiring report pair the poles
in block order. Each pair gets its own conductor. Unequal groups trigger a
warning and the connection is omitted. Separate ports still work individually.
For grouped wiring the report also shows each route's length on the drawing
in millimetres. A blank cell means the route could not be verified. Use
measured installation lengths when ordering wire.

If a multi-line diagram also wires the same groups of terminals, select
the project's wiring priority in **Compare schematics**. Until you choose,
the conflicting conductors are excluded from analysis and reports. The
setting leaves unrelated connections and both original drawings intact.

Preview the opposite diagram. Use **+** and **−** to zoom, the arrow keys
to pan and **Home** to fit the sheet. Choose **Create sheet** to add the
missing functions from the current sheet in one undo step. The new symbols refer
to the same components, functions, descriptions and terminals. Connecting
lines are graphics. They add no wires, lengths or parts and stay in place
if you change the wiring.

On the new overview, open **Compare schematics** again to see added,
removed and changed functions and lines compared with the source sheet.
Check the result with **Preview line refresh**. Choose **Refresh lines**
to update the derived lines in one undo step. Symbol positions, labels and
manual drawings stay in place. Place missing symbols and complete terminal
mappings manually. Both sheets must be unlocked. An unlinked overview has
no refresh option. Deleting the source leaves a visible broken link.

Run `dart run ecad_core:open_ecad single-line project.oecad --preview <sheet-id>`
to include an edit in the JSON comparison. Pass its `transaction` object to
`apply` to create the sheet. Replace `--preview` with `--diff <overview-id>`
to read changes or `--refresh <overview-id>` to preview a refresh. The
read-only MCP tools are `list_single_line`, `preview_line_view` and
`list_line_differences`. Pass the overview's `sheetId` to the last tool.
Simulate a refresh with `preview_actions`, the same `sheetId`, the current
`baseRevision` and the single action `{"op":"refresh_line_view"}`.
Check `hasWiringOverlap` and `wiringPriority` with `list_single_line`. Use
`{"op":"set_wiring_priority","priority":"singleLine"}` in a preview to
select the single-line diagram, `multiLine` to select the multi-line diagram
or `unset` to clear the priority.

## Continuation links

Choose **Insert continuation** and click in the schematic. Name a new net
or explicitly select an existing one. Markers on the same net connect the wires
attached to them, even across sheets. Matching text alone has no electrical
effect.

Choose **Potential** or **Protective earth continuation** and connect the
marker to a wire. Select a wire to see its potential name, source marker,
sheet and scope in **Properties**. An arrow alone, an unwired marker or
a marker on a sheet excluded from analysis supplies no name.

Names can pass through poles of circuit breakers, fuses, residual current
devices, overload and motor protection devices, and main contacts. The
nets remain separate. Auxiliary contacts block the name. Protective earth
markers and the names PE and PEN stay on their own nets. A source on the
net takes precedence, followed by the nearest source by pole count. If
two different names are equally near, **Potential conflict** identifies
both sources. Check the wiring and marker names. The conflicting names
stop at that net.

When choosing a net, a matching marker or a target sheet, browse the structure
tree or search by name, full designation, structure or ID. Use the arrow keys
to select a result, **Enter** to confirm and **Esc** to cancel.

To edit a marker, double-click it or select it and press **F4**. This works
even when the properties panel is hidden. **Rename shared net**
renames the net for all its markers.
Reassigning a marker moves only that marker and its attached wires to another
net. To place another marker on the same net, choose **Another marker on this net…**
in the properties panel, then choose a sheet and a position.

Give independent nets with the same designation different **Net scope** values.
Under **Direction, placement and references**, choose all counterparts, a star
centred on the first marker, pairs in drawing order or a chain. A chain follows
sheet order and skips sheets without the net. Incoming markers refer back and
outgoing markers refer forward. Set the direction explicitly to override the
arrow. The first sheet always points forward and the last one back.

Drag the name and references separately. Choosing a side clears both manual
positions. Vertical markers can also display text along the wire. Set the
reference format for the project or override it on one marker. The default
`{ref}` shows the full sheet designation and the frame column when available.
Use `{address} {ref}` or `{device}:{pin} {ref}` to include the full port
address. Paste that address or a printed potential name into the property
search to jump to its occurrence.
**Ctrl+click** an individual reference to open its exact marker. In a PDF,
click the reference directly.

In **All counterparts** mode a marker lists up to 12 direct references.
For larger nets the drawing and PDF link adjacent markers on the same sheet
and markers in matching positions in the sequence on the previous and next
sheets of that net. Each link works in both directions. All markers remain
reachable even when sheets have different numbers of markers. **F** and the
properties panel still offer the full list.

Press **F** over a marker or with one marker selected to jump to its counterpart.
If there are several, choose by sheet designation, name and X/Y coordinates in
drawing units. You can also click a target in the properties panel. The editor
reports a missing counterpart. A jump selects the target, keeps the zoom and
leaves the view in place if the target is already visible. Navigation does not
change the edit history.

On Linux with X11, the editor can move the mouse pointer to the target if the
window is active and the pointer is inside it. The status bar reports whether
the move succeeded. On Wayland, on other platforms or if the move cannot be
verified, the target still gets focus and a highlight. Moving the mouse clears
the highlight.

**F** and **F4** do not trigger navigation or editing while you type or draw.
If the project or sheet changes while a dialog is open, reopen the dialog
before saving or jumping.

## Copying and undoing edits

**Ctrl+C** copies the selected symbols, continuation markers, graphics,
junctions and wires between selected endpoints. **Ctrl+X** cuts them after
the clipboard write succeeds. The first paste of a cut in the same open
project moves the original objects. A coil can move while its contacts
stay connected to the same component. Subsequent pastes create independent
copies with their own continuation links. To cut a crossing, select the
objects at all four ends.

**Ctrl+V** previews the selection at the cursor. Outside the drawing, the
preview uses the last click on the sheet or the centre of the view. Click
or press **Enter** to place it. If the spot is occupied, the preview stays
open. Text fields keep the usual text shortcuts.

On a different sheet or in another project, the first **Ctrl+V** places
the selection at its original coordinates if it fits and the spot is free.
Otherwise you can position the preview. **Ctrl+Shift+V** always requests the
original coordinates and refuses a placement that does not fit.

To reuse a circuit, select it, press **Ctrl+C** and choose **Paste as
independent block** in the drawing menu or command palette (**Ctrl+K**).
Click or press **Enter** to place each copy, even on a different sheet.
Each copy keeps its internal wiring and has its own continuation links.
If rotating, mirroring or moving the block would change a connection,
the editor keeps the preview open so you can adjust it.
Paired markers keep their partners through rotation and mirroring. If you
select only one end of a pair, you can add its partner from the copied
marker’s properties.
Free pins stay open for manual wiring. You can edit the pasted objects
individually. Changes to the source do not update earlier copies.

For linked copies, select objects on one sheet and open **Symbols → Linked
blocks → Create from selection**. Name the variant and keep a key on each
free pin that you want to connect from outside. Connect those pins with the
wire tool after placement. Each insertion gets new object IDs and available
designations. The original drawing stays independent.

Define a parameter, choose its type and optionally set a default. In the
template editor, insert the parameter into a component description or drawing
text. A placeholder such as `${VOLTAGE}` appears as a separate control. Typing
or pasting those same characters leaves them as ordinary text. Article and
terminal signal parameters use a specific component or terminal as their target.

You can enter decimal numbers with a comma or a point and an optional exponent.
Clearing optional text leaves it empty. Use the reset button to restore the
default. Check the bill of materials before placing or updating a block.

Choose **Save instance as a new revision** to publish edits within the project.
Include extra objects by selecting them together with a member of the block.
Use **Edit block definition** to change the words around a parameter. Each
placeholder stays intact. For example, change the text before `${V}` from
**Pump** to **Main cooling Pump** and keep the trailing space.

Capturing an instance as a new block preserves its printed descriptions and
labels. The editor shows each local override alongside the original template.
New instances start with the captured text. Editing the template for that
field during capture clears the override.

Editing a displayed value on the canvas changes only that instance. Saving
the instance requires a separate decision for each modified parameterised
field. Compare the template, the original text and the edit. **Keep original
template** leaves the edit local. You can also edit the template here.
**Save fixed text** removes the bindings from that field in the new revision.
Review all decisions before applying the revision.

A `preview_actions` request for `save_block` reports `block_text_conflict`
when this decision is pending. In the editor, choose **Review block text**
after the local `Try` command. Only the editor can confirm each choice. The
CLI, MCP and assistant can report conflicts and propose changes. Creating
or publishing a local override or adding a parameter binding requires editor
confirmation, including during import and paste.

Use **Update block** to bring a copy up to date or **Update all instances**
to review changes across sheets. Local placement, designations and parameter
values stay with the instance. Resolve conflicting edits, or detach the block
to retain the drawing as ordinary objects. If an occupied pin changed, confirm
the new connection explicitly. Removing a variant offers to detach all its
instances in the same undo step. Export a variant as an `.oecadblock` file to
share it with another project. File changes take effect only after import.
Copying a sheet or a complete block brings along its pinned revision and,
for a new variant, its current definition. If the target already has that
variant, its active revision stays unchanged. Repeating an import reuses
the local ID, even after adopting a matching name or resolving an ID
collision. Only active revisions reserve names. Import as a new family
to make an independent copy.

**Ctrl+D** duplicates the selection without changing the clipboard. If placing
the copy to the right would connect it to the original, the editor tries
neighbouring grid rows. **Ctrl+Shift+D** makes 1 to 20 copies at a horizontal
and vertical step in drawing units. The editor refuses the whole batch if
any copy does not fit or would connect to another copy or the existing
drawing. Each copy gets its own continuation links with numbered labels.
One undo reverses the entire batch.

- A copy keeps free designations in the target structure. If a designation
  is taken, the editor keeps its letters and finds a free number.
- Several views of a device share one new component. A contact copied on
  its own carries no article and adds no purchasing demand. If its device
  supplies another copied part, the copy keeps the full supply chain.
  When using **Ctrl+C** on a component supplied as part of another, select
  its parent too. **Ctrl+X** includes the parent data even if it has no symbol.
- When you copy only one end of a wire, that end stays open in the copy.
  Draw a wire to reconnect it. The editor refuses a position that would
  change automatic wiring inside the selection or connect it to nearby pins.
- A marker copied with **Ctrl+C** keeps its net if the project is open in the
  same session and the net still exists. If you delete the net, reopen the
  project or paste into another project, the editor creates a new net with a
  unique name. Each pasted marker has its own ID.
- Graphics stay graphics. The drawing clipboard excludes mounting views, BOM
  reports, project paths, notes and article attachments.
- The clipboard holds up to 500 objects including internal wires, 2 MiB of data
  and 10,000 path segments. Images can total up to 16,777,216 pixels.

Open **Edit history** on the toolbar or in the command palette. The nearest
undo and redo steps appear first. Select a step to undo or redo everything up
to and including that step. The arrow tooltips name the next action. Each open
project keeps up to 100 steps. A new edit clears redo history.

## Sheets and frames

Clicking an open sheet in **Sheets** always selects its tab. For other sheets,
click to reuse the current tab or hold **Ctrl** or **Cmd** as you click to open
a new tab. Right-click a sheet or tab, or use the three dots beside a sheet,
to open it, rename it or edit its properties. Choose the sheet type when you
create the sheet. You can change it in the properties panel or the sheet menu.

Sheet names stay on one line. Hover to see the full designation and name, or
scroll the tree horizontally. **PgUp** and **PgDown** follow tree order through
all sheets in the active project, including sheets hidden by a filter. They
switch to the target sheet's tab if it is open or reuse the current tab.
They stop at either end and do not switch sheets while you type or drag.

### Order, sections and views

Use the sheet menu to add a subpage, duplicate, move, lock or delete a sheet.
A duplicate gets new object IDs and component designations. When you duplicate
a sheet or insert a sheet template, markers that shared a continuation link
share a new one. The copied circuit stays separate from the original.
Each sheet edit takes one undo step. Unlock a sheet before changing its
drawing, number or shared mounting layout. The lock also protects printed
fields, links and reports. If a change affects several locked sheets, the
editor lists them. Unlocking keeps the issued sheet number. Renumber sheets
separately when needed. A locked frame that prints the page count permits
edits to other reports as long as the total stays the same. A printed page
index depends on the number of physical pages before the sheet.

With two projects open, choose **Copy sheet to project…** in the source
sheet menu. Select the destination project. The copy opens after its active
sheet in the same section and keeps its local number if available. Undo in
the destination reverses the entire transfer. The source stays unchanged.
Cabinet layout sheets stay in their original project.

Open the project folder menu and choose **Document order** to drag sheets
and sections. Drop an item on a section to move it inside, or on a sibling
to place it before that sibling. **Move section…** lets you choose the parent
and position with the keyboard. **New section…** also works inside a section.
Removing a section moves its contents to its parent. **Sheet numbering…**
sets the separator, first number and increment. You can keep subpage suffixes,
restart numbering per structure and renumber sections at every level.

**Previous view** and **Next view** beside the tabs restore the sheet, zoom
and centre. Each project remembers up to 50 views separately from edit history.

### Reusing drawings

- Choose **Save as sheet template…** on a sheet. The project folder menu
  under **Sheet templates…** offers saved sheets and built-in paper formats.
  Inserting a template adds a sheet in the current section and retains its
  electrical analysis settings. A mounting template creates a separate layout
  with the components and positions saved in the template.
- Use **File → Save as project template…** to store the whole drawing locally.
  In sheet names, drawing text and document fields, use `${PROJECT}` for the
  new project name and tokens such as `${LINE}` for values to enter when
  creating a project. Choose **File → New project from template…** to start
  a separate project with unlocked sheets and a new issue date. The distribution
  board template puts the ratings you enter on a separate form.
- **Custom sheet type…** lets you name a type and exclude drafts from
  electrical checks and nets. Their drawings and parts remain in the project.
- **Insert document as sheet…** in the project folder menu embeds a PDF,
  TXT, CSV, DOCX, XLSX, ODT or ODS file up to 16 MiB. The sheet and drawing
  exports show the file name. Use the sheet menu to replace the document
  or save a copy. Each snapshot stores its own attachment. The complete
  project, including sheet templates, must fit within 128 MiB.

### Finding a sheet

Search by name or type, or open **Sheet filter** next to the search field.
Filter by name, number, type, function (`=`), location (`+`), product (`-`),
document code (`&`), paper size and orientation. Partial text matches ignore
accents. A sheet must meet all the criteria and match any one of the selected
types. Check the match count, then choose **Apply filter** to apply or
**Cancel** to keep the previous filter. The clear button also clears quick
search.

### Frames and title blocks

Click the folder beside the project and choose **Project frames and fields…**.
For one sheet, choose **Sheet frame and fields…** in its menu or properties.
A sheet can inherit the project frame, use a different template or have no
frame. Switch the border, title block and coordinate zones independently.

Use **Templates** to create, copy and edit templates. Set margins and lines,
drag title block fields into position or enter exact dimensions. Set the font,
text and links to project or page data. Edits to a shared template affect every
sheet that uses it. Choose **Create and use an independent copy** for a single
sheet. Transfer templates between projects as `.oecadframe` files.

Enter the drafter, issue date and drawing revision under **Fields**. A sheet
can inherit a project value, override it or suppress it with an empty value.
Choose **Save** in the project or sheet frame dialog. If you opened it from
**Sheet properties**, choose **Apply to draft**, then **Save** back in the
sheet properties dialog. You can undo all the edits in one step.

The editor flags long text and content outside the drawing area. Changing the
frame leaves existing objects in place. The editor, PDF and SVG share the same
frame layout, including on report pages.

## Saving and exchanging projects

Open ECAD starts an autosave after each edit, including undo and redo. On the
desktop, you edit an open `.oecad` file directly. Open ECAD also keeps a
local copy and reuses it when you reopen the same synchronised file. It
writes local projects atomically to separate files in the application data
directory. New and imported projects start as local projects. The web app
saves local projects in IndexedDB. Clearing site data removes these copies.

Under **File → Local projects…** you can reopen or delete closed projects.
The editor keeps them until you remove them. **Create project copy…**
writes a separate `.oecad` file and leaves the autosave destination unchanged.
The file contains the current project. Edit history and assistant conversations
last only for the open session.

If the source file changed while the local copy had pending edits, the editor
restores the local copy and warns you in the status bar. You can close it
without writing to the file if you make no further edits. If the editor
cannot decode the local copy at startup, it keeps it and tries to open the
source file.

The status bar shows save progress and lets you retry a failed write. The
editor waits for pending saves when you close a project or the desktop window.
If saving fails, you can keep editing, save a copy or close and lose unsaved
changes. **Before closing a browser tab**, wait for the status bar to confirm
that each edited project is saved. The editor asks the browser to confirm
closing while a save is pending. Browsers can suppress this prompt. If the
editor finds a later pending revision when restoring a local copy, it warns
you in the status bar. Check your last changes before continuing.

After a local write error, the editor still tries to update the source file.
It warns you if the local copy remains out of date. If another window has
changed the local copy, autosave stops before writing your edits to the source
file. If you see this conflict or the source file is unavailable, choose
**File → Continue with local project** to keep your edits in a separate
local project.

While saving, the desktop editor and CLI share a temporary lock beside
the project, such as `~motor.oecad.lock`. The lock is removed after the save.
For long filenames, the lock uses a hash of the full filename. If a save
is interrupted, a later save to the same file removes abandoned temporary
files older than one hour.

Retry after `file_lock_timeout` if the lock was busy for five seconds.
If the lock is unavailable (`file_lock_unavailable`), the original file
stays unchanged. Choose **Create project copy…** in the status bar.
If the destination changes while `apply` runs, saving fails with
`file_conflict`. Reload the project and prepare a fresh proposal.

### PDF, SVG and CSV

In **File**, choose **Export PDF…** or **Export SVG…**. PDF defaults to the
whole project and SVG to the current sheet. For a subset, tick individual sheets
or entire sections including their subsections. You can also enter numbers,
ranges and parts of a designation, for example `1, 3–6, =F1, +A, &D`.
Use a full designation such as `=F1+D/3` if a number occurs more than once.
Quote numbers that contain commas or semicolons. For example, `"A,B"` selects
one sheet and `"A","B"` selects two. Double a quote inside a number.
A range includes the sheets between its endpoints in project order. A report
includes all its pages. PDF bookmarks follow this order and links lead only
to included destinations. SVG stacks the pages vertically in one file.

Choose colour, grayscale or black and white. Keep the original line widths
or choose a minimum of 0.25, 0.35, 0.50 or 0.70 mm on paper. Both formats
keep the paper size, text and cabinet scale, and omit hidden layers and
layers excluded from printing.

The export button becomes available when the print check finishes. Click
the warning icon beside it to see which labels may overlap or be omitted.
If a line crosses a title block field or a note, use the sheet number and
field or note ID to locate it. A line inside the opening of a letter such
as O can change its meaning. The check takes transparent images and masking
fills into account. Try a narrower stroke or move the text.

Open a report sheet and choose **File → Export current report to CSV…**
or run the same action from the command palette. CSV quotes each field
and protects text that a spreadsheet could interpret as a formula.

For [PDF import](docs/pdf-import.md), install the optional local Python
converter and choose **File → Import PDF as graphics…** on the desktop.
Each page becomes a sheet with its original dimensions and editable paths,
text and images. Keep the original frame or select objects to remove and apply
a template. Imported graphics carry no device or wiring information. On the
web, open the converted `.oecad` file.

### Manufacturer packages (.edz)

The optional desktop tool `oecad-import` reads local `.edz` packages and writes
versioned JSON with parts, pictures and 2D macro geometry (including `.ema`).
With Rust installed through rustup, run these commands from the repository root.

```sh
cd native/import
cargo build --locked --release
./target/release/oecad-import edz package.edz
```

The editor builds and runs without Rust. Import into the parts catalogue and
the editor interface will follow later.

## Interface

The left panel has four tabs. Use **Sheets** for sheets, **Symbols** for symbols,
**Devices** for devices and **Articles** for catalogue items. You can hide
either side panel. Drag a divider or focus it with **Tab** and use the arrow
keys. Double-click to restore the default width. The app remembers your widths
and temporarily narrows the panels in a small window.

In **Application settings**, choose a high-contrast white or black theme or a
colour theme. White is the default. **Drawing cursor…** sets the crosshair
size, thickness and colour.

On Linux, the interface follows changes to the GTK font and system text size.
On all platforms, **Interface language and font…** scales interface text from 100% to 200%.
**Save** saves the setting for all projects, **Cancel** cancels the change
and **System default** resets it to 100%. Drawing and export text sizes stay
the same.

### Keyboard and mouse

Change shortcuts in **Application settings → Keyboard shortcuts…**. You can assign
several shortcuts to a command, remove all of them or restore defaults. Resolve
conflicts before saving. Tooltips, the command palette and help show your
current shortcuts. The defaults below also accept **Cmd** in place of **Ctrl**
for keyboard commands.

| Shortcut or gesture | Action |
| --- | --- |
| Ctrl+K | Open the command palette |
| Ctrl+L | Focus the assistant |
| Ctrl+O | Open a project |
| Ctrl+Shift+S | Create a project copy |
| Ctrl+Z | Undo |
| Ctrl+Shift+Z or Ctrl+Y | Redo |
| Ctrl+C / Ctrl+X / Ctrl+V | Copy / cut / paste |
| Ctrl+Shift+V / Ctrl+Shift+D | Paste in place / make multiple copies |
| Ctrl+A / Ctrl+D | Select all / duplicate the selection |
| V / W / H | Select / draw a wire / pan |
| L / B / T | Draw a line / rectangle / text |
| F2 | Show or hide the keyboard cursor |
| F6 / Shift+F6 | Enter coordinates and set the step / pick the sheet base point |
| Arrow keys | Move the cursor one step, or nudge a selection while the cursor is hidden |
| Shift+arrow | Jump to a point on the sheet, such as a pin or vertex |
| Enter on the canvas | Confirm the point at the keyboard cursor |
| R | Rotate the selection |
| Delete or Backspace | Delete the selection |
| Double-click or select and press F4 | Edit a device, continuation marker, graphic or connection corner |
| F | Go to the matching continuation marker |
| Home or double-click the middle button | Centre and fit the whole sheet |
| PgUp / PgDown | Previous / next sheet |
| Esc | Cancel placement or wiring, or hide the assistant preview |
| Mouse wheel | Zoom around the pointer |
| Ctrl+click a device reference | Go to the referenced view |
| Middle or right drag, or Space+drag | Pan the schematic |
| Enter / Shift+Enter in the assistant | Send / insert a line break |

On a schematic, press **L** and enter `12.5,8` with **F6** to start a line.
Press **F6** again and enter `@20,0` to draw 20 mm to the right. Use a decimal
point and separate X and Y with a comma. Plain coordinates start at the sheet's
base point, `@` uses the last point and `!` uses the sheet origin. For example,
`@10<90` moves 10 mm up. Changing the readout to grid steps leaves input in mm.

Use **Enter** at each vertex. To finish a polyline, polygon or spline, press
**Enter** again at its last vertex or submit an empty coordinate field.
Moving the mouse gives control back to the pointer.

Double-clicking the middle button fits the sheet even outside the paper.
It works in schematics, cabinet layouts and reports and keeps the selection.

## Building and running from source

The project uses Flutter 3.50.3 with Dart 3.14.3. The launch scripts look for
Flutter on `PATH` and in common SDK locations. To select a different executable,
set `ECAD_FLUTTER_BIN`.

On Linux or macOS, run the launcher from the repository root. CI does not
verify the macOS build.

```bash
./scripts/run.sh
```

On Windows, install Visual Studio with **Desktop development with C++** and run
the PowerShell launcher.

```powershell
.\scripts\run.ps1
```

See the [portable Windows build instructions](docs/windows-native-build.md)
and [manual test procedure](docs/testing.md). After a push to `main`,
[GitHub Actions](https://github.com/jiri-one/open-ecad/actions) checks the
source, builds the ZIP and launches the unpacked application on Windows.
A successful run publishes a numbered test release. The download links above
follow the latest release. Actions keeps its intermediate packages for seven
days.

### Linux desktop launcher

Install Python 3.10 or later, Git, Flutter, Clang, CMake, Ninja, pkg-config
and the development packages for GTK 3 and libstdc++. For desktop integration,
install `desktop-file-utils`, `shared-mime-info` and `libnotify`.

```bash
./scripts/linux_desktop.py --install
```

The installer builds the app and registers the menu entry, icon and `.oecad`
file type for the current user. Add `~/.local/bin` to `PATH` to launch it from
a terminal.

```bash
open-ecad
open-ecad project.oecad
open-ecad --status
open-ecad --build-only
```

Without a file, the app tries to restore the last active project. The launcher
checks local sources, including uncommitted edits, and the Flutter SDK at each
start. It rebuilds only when needed, without fetching or changing Git history.
Open windows keep their version. Use `--status` to check the build or
`--build-only` to build without opening a window.

The launcher enforces `pubspec.lock`. Run `flutter pub get` after changing
dependencies. A failed build stops the launch and reports the log path. You
can remove the cached builds and logs in `.ai/desktop/` after closing every
window. The next launch recreates them.

### Web

Build with local web resources, then open [localhost:4173](http://localhost:4173)
in a desktop browser.

```bash
flutter pub get
flutter build web --release --no-web-resources-cdn
python3 -m http.server 4173 --bind 127.0.0.1 --directory build/web
```

## Architecture and tests

The editor and command-line tools share a pure Dart core in
`packages/ecad_core`. See the [architecture](docs/architecture.md) and
[examples of editing projects from the command line](packages/ecad_core/README.md).

```bash
./scripts/verify.sh
python3 -I scripts/check_publication.py
```

The verification script runs static analysis and tests for the app, core and
Linux launcher. For PDF converter tests, install the Python environment in
`.venv-pdf` or set `ECAD_PDF_PYTHON` to its Python executable. To compare the
rendered SVG and PDF labels, set `ECAD_PDF_PYTHON` and install `rsvg-convert`
and Noto Sans (`librsvg2-bin` and `fonts-noto-core` on Debian and Ubuntu).
On Linux, run
`./scripts/run_canvas_benchmark.sh` separately to measure drawing performance
under Xvfb with software rendering.

To test closing a Linux window, set `ECAD_LINUX_BINARY` to the built
`open_ecad` executable and run `python3 -I scripts/test_linux_desktop.py`.
The test uses a separate Xvfb display and a temporary home directory.
It requires `dbus-run-session`, Xlib and libXtst.

The publication check examines paths in the Git index. Review the content as
well. To check the history before each push, enable the hook with
`git config core.hooksPath .githooks`.

### Adding a language

Copy the three English ARB files to `lib/l10n/app_xx.arb`,
`packages/ecad_core/lib/src/l10n/core_xx.arb` and
`packages/ecad_core/lib/src/l10n/symbols_xx.arb`. Replace `xx` and `@@locale`
with the two-letter language code. Translate the values, including the native
language name, and keep the keys and placeholder names and types. Use ICU
plural forms for interface messages that depend on a count.

Run `python3 -I scripts/generate_messages.py`, `flutter gen-l10n` and
`scripts/verify.sh`. Commit the three files and the regenerated
`messages.g.dart`. The app and CLI discover the languages from these
catalogues without a manual registry.

## Limitations

Open ECAD is an early prototype. The workspace is tested in windows sized
1024 × 768 and larger. There is no mobile interface yet.

Project symbols use built-in function types. There is no freehand symbol
editor, extensive manufacturer catalogue,
DXF support or semantic import from other ECAD applications.

The open `.oecad` format uses versioned JSON. The editor writes version 6 and
reads versions 4, 5 and 6. The format may change without backward compatibility.
The file size limit is 128 MiB. The editor keeps the project in memory and
validates it as a whole, so large imports can make the interface unresponsive.

## Licence

Open ECAD's own code is licensed under [GPL-3.0-or-later](LICENSE).
See [third-party notices](THIRD_PARTY_NOTICES.md) for other licences and credits.
