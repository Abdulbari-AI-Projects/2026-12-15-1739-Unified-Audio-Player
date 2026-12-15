import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/models/playlist.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';

class SmartPlaylistDialog extends ConsumerStatefulWidget {
  const SmartPlaylistDialog({super.key, this.existing});

  final SadaPlaylist? existing;

  @override
  ConsumerState<SmartPlaylistDialog> createState() =>
      _SmartPlaylistDialogState();
}

class _SmartPlaylistDialogState extends ConsumerState<SmartPlaylistDialog> {
  late final TextEditingController _name;
  late final TextEditingController _desc;
  late final TextEditingController _limit;
  late SmartMatchMode _matchMode;
  late SmartSortBy _sortBy;
  late bool _excludeDisliked;
  late List<SmartPlaylistCondition> _conditions;

  @override
  void initState() {
    super.initState();
    final ex = widget.existing;
    final rules = ex?.smartRules;
    _name = TextEditingController(text: ex?.name ?? '');
    _desc = TextEditingController(text: ex?.description ?? '');
    _limit = TextEditingController(text: rules?.limit?.toString() ?? '');
    _matchMode = rules?.matchMode ?? SmartMatchMode.all;
    _sortBy = rules?.sortBy ?? SmartSortBy.ratingDesc;
    _excludeDisliked = rules?.excludeDisliked ?? true;
    _conditions = List<SmartPlaylistCondition>.from(
      rules?.conditions ??
          const [
            SmartPlaylistCondition(
              field: SmartRuleField.rating,
              operator: SmartRuleOperator.greaterThanOrEqual,
              value: '4',
            ),
          ],
    );
  }

  @override
  void dispose() {
    _name.dispose();
    _desc.dispose();
    _limit.dispose();
    super.dispose();
  }

  SmartPlaylistRuleSet _buildRuleSet() => SmartPlaylistRuleSet(
        matchMode: _matchMode,
        conditions: _conditions,
        sortBy: _sortBy,
        limit: int.tryParse(_limit.text.trim()),
        excludeDisliked: _excludeDisliked,
      );

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    final allTracks = ref.watch(allTracksProvider);
    final ruleSet = _buildRuleSet();
    final previewMatches =
        services.smartPlaylistEngine.evaluate(ruleSet, allTracks);

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.auto_fix_high_rounded),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.existing == null
                  ? s.t('New Smart Playlist', 'قائمة ذكية جديدة')
                  : s.t('Edit Smart Playlist', 'تعديل القائمة الذكية'),
            ),
          ),
          Chip(
            label: Text(
              s.t('${previewMatches.length} matches',
                  '${previewMatches.length} مطابقة'),
              style: TextStyle(
                color: cs.primary,
                fontWeight: FontWeight.w700,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 600,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('smart_pl_name_field'),
                controller: _name,
                decoration: InputDecoration(
                  labelText: s.t('Playlist Name', 'اسم القائمة'),
                  hintText: s.t('e.g. Arabic Acoustic Gems', 'مثال: روائع عربية'),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _desc,
                decoration: InputDecoration(
                  labelText: s.t('Description (optional)', 'الوصف (اختياري)'),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  DropdownButton<SmartMatchMode>(
                    value: _matchMode,
                    items: [
                      DropdownMenuItem(
                        value: SmartMatchMode.all,
                        child: Text(s.t('Match ALL rules', 'مطابقة جميع الشروط')),
                      ),
                      DropdownMenuItem(
                        value: SmartMatchMode.any,
                        child: Text(s.t('Match ANY rule', 'مطابقة أي شرط')),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _matchMode = v);
                    },
                  ),
                  DropdownButton<SmartSortBy>(
                    value: _sortBy,
                    items: [
                      for (final sort in SmartSortBy.values)
                        DropdownMenuItem(
                          value: sort,
                          child: Text(sort.name),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _sortBy = v);
                    },
                  ),
                  SizedBox(
                    width: 110,
                    child: TextField(
                      controller: _limit,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: s.t('Max tracks', 'الحد الأقصى'),
                        isDense: true,
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _excludeDisliked,
                title: Text(
                  s.t('Automatically exclude 1★ Disliked tracks',
                      'استبعاد المقاطع 1★ تلقائياً'),
                  style: const TextStyle(fontSize: 13),
                ),
                onChanged: (v) => setState(() => _excludeDisliked = v),
              ),
              const Divider(),
              Row(
                children: [
                  Text(
                    s.t('Filter Conditions', 'شروط التصفية'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const Spacer(),
                  TextButton.icon(
                    key: const ValueKey('smart_pl_add_rule_btn'),
                    onPressed: () => setState(() {
                      _conditions.add(
                        const SmartPlaylistCondition(
                          field: SmartRuleField.genre,
                          operator: SmartRuleOperator.contains,
                          value: '',
                        ),
                      );
                    }),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: Text(s.t('Add Rule', 'إضافة شرط')),
                  ),
                ],
              ),
              for (var i = 0; i < _conditions.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<SmartRuleField>(
                          initialValue: _conditions[i].field,
                          isExpanded: true,
                          items: [
                            for (final f in SmartRuleField.values)
                              DropdownMenuItem(value: f, child: Text(f.name)),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() {
                              _conditions[i] = SmartPlaylistCondition(
                                field: v,
                                operator: _conditions[i].operator,
                                value: _conditions[i].value,
                              );
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<SmartRuleOperator>(
                          initialValue: _conditions[i].operator,
                          isExpanded: true,
                          items: [
                            for (final op in SmartRuleOperator.values)
                              DropdownMenuItem(value: op, child: Text(op.name)),
                          ],
                          onChanged: (v) {
                            if (v == null) return;
                            setState(() {
                              _conditions[i] = SmartPlaylistCondition(
                                field: _conditions[i].field,
                                operator: v,
                                value: _conditions[i].value,
                              );
                            });
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          initialValue: _conditions[i].value,
                          decoration: InputDecoration(
                            hintText: s.t('Value', 'القيمة'),
                          ),
                          onChanged: (val) => setState(() {
                            _conditions[i] = SmartPlaylistCondition(
                              field: _conditions[i].field,
                              operator: _conditions[i].operator,
                              value: val,
                            );
                          }),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete_outline_rounded, size: 18),
                        onPressed: () => setState(() => _conditions.removeAt(i)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(s.t('Cancel', 'إلغاء')),
        ),
        FilledButton(
          key: const ValueKey('smart_pl_save_btn'),
          onPressed: () {
            final now = DateTime.now().millisecondsSinceEpoch;
            final name = _name.text.trim().isEmpty
                ? s.t('Custom Smart Mix', 'قائمة ذكية مخصصة')
                : _name.text.trim();
            final playlist = SadaPlaylist(
              id: widget.existing?.id ?? const Uuid().v4(),
              name: name,
              description: _desc.text.trim(),
              kind: PlaylistKind.smart,
              smartRules: _buildRuleSet(),
              createdAtMs: widget.existing?.createdAtMs ?? now,
              modifiedAtMs: now,
            );
            services.syncEngine.upsertPlaylistLocal(playlist);
            Navigator.of(context).pop(true);
          },
          child: Text(s.t('Save Playlist', 'حفظ القائمة')),
        ),
      ],
    );
  }
}
