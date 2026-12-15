import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import '../widgets/track_tile.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _queryCtrl = TextEditingController();
  int? _ratingFilter;
  String? _codecFilter;
  bool _includeDisliked = false;
  bool _onlyOffline = false;

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final cs = Theme.of(context).colorScheme;
    final services = ref.watch(sadaServicesProvider);
    ref.watch(dbTickProvider);
    final snap = ref.watch(playbackProvider).asData?.value ??
        services.playbackController.state;
    final ctrl = services.playbackController;

    final results = services.db.searchTracks(
      _queryCtrl.text,
      includeDisliked: _includeDisliked || _ratingFilter == 1,
      ratingFilter: _ratingFilter,
      codecFilter: _codecFilter,
      onlyCachedOffline: _onlyOffline,
      limit: 250,
    );

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: TextField(
            key: const ValueKey('search_input'),
            controller: _queryCtrl,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search_rounded),
              hintText: s.searchHint,
              suffixIcon: _queryCtrl.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.clear_rounded),
                      onPressed: () {
                        _queryCtrl.clear();
                        setState(() {});
                      },
                    ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final q in const ['نشيد', 'العفاسي', 'Focus', 'opus'])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ActionChip(
                      label: Text(q, style: const TextStyle(fontSize: 12)),
                      onPressed: () {
                        _queryCtrl.text = q;
                        setState(() {});
                      },
                    ),
                  ),
                const SizedBox(width: 8),
                FilterChip(
                  label: Text(s.t('5★', '5★')),
                  selected: _ratingFilter == 5,
                  onSelected: (v) => setState(() => _ratingFilter = v ? 5 : null),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text(s.t('4★ Loved', '4★ محبوب')),
                  selected: _ratingFilter == 4,
                  onSelected: (v) => setState(() => _ratingFilter = v ? 4 : null),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('OPUS'),
                  selected: _codecFilter == 'opus',
                  onSelected: (v) =>
                      setState(() => _codecFilter = v ? 'opus' : null),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text('FLAC'),
                  selected: _codecFilter == 'flac',
                  onSelected: (v) =>
                      setState(() => _codecFilter = v ? 'flac' : null),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text(s.offlineReady),
                  selected: _onlyOffline,
                  onSelected: (v) => setState(() => _onlyOffline = v),
                ),
                const SizedBox(width: 6),
                FilterChip(
                  label: Text(s.t('Show 1★', 'إظهار 1★')),
                  selected: _includeDisliked,
                  onSelected: (v) => setState(() => _includeDisliked = v),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Row(
            children: [
              Text(
                s.t('${results.length} results', '${results.length} نتيجة'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              if (results.where((t) => !t.isDisliked).isNotEmpty)
                TextButton.icon(
                  onPressed: () => ctrl.playTracks(results, shuffle: false),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: Text(s.playAll),
                ),
            ],
          ),
        ),
        Expanded(
          child: results.isEmpty
              ? Center(
                  child: Text(
                    s.t('No matching tracks found.', 'لم يتم العثور على نتائج.'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final t = results[index];
                    return TrackTile(
                      track: t,
                      indexNumber: index + 1,
                      isPlayingTrack: snap.currentTrack?.id == t.id,
                      onTapPlay: () => ctrl.playTracks(
                        results,
                        startIndex: index,
                        shuffle: false,
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
