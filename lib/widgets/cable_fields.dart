// SPDX-License-Identifier: GPL-3.0-or-later
import 'package:ecad_core/ecad_core.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/language.dart';

class CableDraft {
  CableDraft(this.resolver, CableSpec? cable, {this.cableId})
    : original = cable,
      type = cable?.type ?? '',
      count = cable?.coreCount.toString() ?? '',
      _from = _EndDraft(cable?.from),
      _to = _EndDraft(cable?.to);

  final ProjectResolver resolver;
  final CableSpec? original;
  final String? cableId;
  String type, count;
  final _EndDraft _from, _to;

  CableSpec get value {
    final size = int.tryParse(count.trim(), radix: 10) ?? 0;
    return CableSpec(
      type: type.trim(),
      coreCount: size,
      shield: original?.shield,
      cores:
          original?.cores == null
              ? null
              : CableCores(original!.editableRows(size)),
      from: _from.value,
      to: _to.value,
    );
  }
}

class _EndDraft {
  _EndDraft(CableEnd? end)
    : device = end?.componentId,
      external = end?.externalTarget ?? '',
      hole = end?.glandHole ?? 1,
      gland = end?.glandComponentId;

  String? device, gland;
  String external;
  int hole;

  CableEnd get value => CableEnd(
    componentId: device,
    externalTarget:
        device == null && external.trim().isNotEmpty ? external.trim() : null,
    glandComponentId: gland,
    glandHole: hole,
  );
}

class CableFields extends StatefulWidget {
  const CableFields(this.draft, {super.key});
  final CableDraft draft;
  @override
  State<CableFields> createState() => _CableFieldsState();
}

class _CableFieldsState extends State<CableFields> {
  CableDraft get draft => widget.draft;

  String _name(Component c) {
    final resolver = draft.resolver;
    final name = resolver.fullDesignation(c);
    final article = resolver.articles[c.articleId];
    return [
      if (name.isNotEmpty) name else c.id,
      if (article != null)
        article.name
      else if (c.description.isNotEmpty)
        c.description,
    ].join(' · ');
  }

  Future<void> _select(_EndDraft end, String label, bool gland) async {
    final choices = draft.resolver.components.values.where(
      (c) => gland ? c.canBeCableGland : c.canTerminateCable,
    );
    var query = '';
    final id = await showDialog<String>(
      context: context,
      builder:
          (context) => StatefulBuilder(
            builder: (context, refresh) {
              final rows =
                  choices
                      .where(
                        (c) =>
                            query.isEmpty ||
                            foldForSearch(
                              '${_name(c)} ${c.id}',
                            ).contains(query),
                      )
                      .toList();
              return AlertDialog(
                title: Text(label),
                content: SizedBox(
                  width: 460,
                  height: 360,
                  child: Column(
                    children: [
                      TextField(
                        autofocus: true,
                        decoration: InputDecoration(
                          labelText: l10n.search,
                          prefixIcon: const Icon(Icons.search),
                        ),
                        onChanged:
                            (s) =>
                                refresh(() => query = foldForSearch(s.trim())),
                      ),
                      if (gland) Text(l10n.cableGlandHint),
                      Expanded(
                        child:
                            rows.isEmpty
                                ? Center(child: Text(l10n.cableNoMatch))
                                : ListView.builder(
                                  itemCount: rows.length,
                                  itemBuilder: (context, i) {
                                    final c = rows[i];
                                    return ListTile(
                                      key: ValueKey(('cable-item', c.id)),
                                      title: Text(_name(c)),
                                      subtitle: Text(c.id),
                                      onTap: () => Navigator.pop(context, c.id),
                                    );
                                  },
                                ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, ''),
                    child: Text(l10n.clearSelection),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                ],
              );
            },
          ),
    );
    if (!mounted || id == null) return;
    setState(() {
      final selected = id.isEmpty ? null : id;
      if (gland) {
        end.gland = selected;
        end.hole =
            selected == null ? 1 : (_freeHoles(selected, end).firstOrNull ?? 1);
      } else {
        end.device = selected;
      }
    });
  }

  Iterable<int> _freeHoles(String id, _EndDraft current) sync* {
    final used = {
      for (final c in draft.resolver.components.values)
        if (c.id != draft.cableId && c.cable != null)
          for (final e in [c.cable!.from, c.cable!.to])
            if (e.glandComponentId == id) e.glandHole,
      for (final e in [draft._from, draft._to])
        if (e != current && e.gland == id) e.hole,
    };
    final count = draft.resolver.components[id]!.glandHoles;
    for (var i = 1; i <= count; i++) {
      if (!used.contains(i)) yield i;
    }
  }

  Iterable<Widget> _end(_EndDraft end, String label) sync* {
    Widget select(String title, String? id, {bool gland = false}) => ListTile(
      key: ValueKey(('cable-end', identical(end, draft._from), gland)),
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(
        id == null
            ? (gland ? l10n.unspecified : l10n.selectDevice)
            : _name(draft.resolver.components[id]!),
      ),
      trailing: const Icon(Icons.expand_more),
      onTap: () => _select(end, title, gland),
    );
    yield select(label, end.device);
    if (end.device == null) {
      yield TextFormField(
        key: ObjectKey(end),
        initialValue: end.external,
        decoration: InputDecoration(labelText: l10n.cableExternalTarget),
        onChanged: (v) => end.external = v,
      );
    }
    yield select(l10n.cableGland, end.gland, gland: true);
    if (end.gland case final id?) {
      final holes = _freeHoles(id, end).toList();
      if (!holes.contains(end.hole)) {
        yield Text(
          Msg.cableGlandTaken.render(),
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        );
      }
      if (draft.resolver.components[id]!.glandHoles > 1) {
        yield DropdownButtonFormField<int>(
          key: ValueKey((end, id, end.hole)),
          initialValue: holes.contains(end.hole) ? end.hole : null,
          decoration: InputDecoration(labelText: l10n.cableGlandHole),
          items: [
            for (final n in holes)
              DropdownMenuItem(value: n, child: Text('$n')),
          ],
          onChanged: (n) => setState(() => end.hole = n!),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextFormField(
        initialValue: draft.type,
        decoration: InputDecoration(labelText: l10n.cableType),
        onChanged: (v) => draft.type = v,
      ),
      const SizedBox(height: 14),
      TextFormField(
        initialValue: draft.count,
        decoration: InputDecoration(labelText: l10n.cableCoreCount),
        keyboardType: TextInputType.number,
        onChanged: (v) => draft.count = v,
      ),
      ..._end(draft._from, l10n.cableStart),
      const Divider(),
      ..._end(draft._to, l10n.cableFinish),
    ],
  );
}
