import 'package:material_ui/material_ui.dart';

import '../../core/models/track.dart';
import '../theme/sada_theme.dart';

/// Displays Sada's personal rating & taste controls:
/// - `1★` Disliked / Exclude & Skip immediately (`F8`)
/// - `4★` Loved · Overplayed — strong positive taste signal, never disliked (`F9`)
/// - `5★` Favorite — top rotation & auto-pinned offline (`F10`)
class RatingTriageBar extends StatelessWidget {
  const RatingTriageBar({
    super.key,
    required this.track,
    required this.onRate,
    this.compact = false,
    this.showFullFiveStars = false,
  });

  final Track track;
  final ValueChanged<int> onRate;
  final bool compact;
  final bool showFullFiveStars;

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    final rating = track.rating;

    if (compact) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _TriageIconBtn(
            key: ValueKey('rate_1_${track.id}'),
            icon: Icons.thumb_down_rounded,
            tooltip: s.t('1★ Dislike & Auto-Skip (F8)', '1★ استبعاد وتخطي (F8)'),
            active: rating == SadaRatings.disliked,
            activeColor: SadaPalette.crimsonDisliked,
            onPressed: () => onRate(
              rating == SadaRatings.disliked
                  ? SadaRatings.unrated
                  : SadaRatings.disliked,
            ),
          ),
          _TriageIconBtn(
            key: ValueKey('rate_4_${track.id}'),
            icon: Icons.auto_awesome_rounded,
            tooltip: s.t(
              '4★ Loved · Overplayed — Positive Taste (F9)',
              '4★ محبوب · مُشبَع — إيجابي للذائقة (F9)',
            ),
            active: rating == SadaRatings.lovedOverplayed,
            activeColor: SadaPalette.cyanOverplayed,
            onPressed: () => onRate(
              rating == SadaRatings.lovedOverplayed
                  ? SadaRatings.unrated
                  : SadaRatings.lovedOverplayed,
            ),
          ),
          _TriageIconBtn(
            key: ValueKey('rate_5_${track.id}'),
            icon: Icons.star_rounded,
            tooltip: s.t('5★ Favorite (F10)', '5★ مفضل (F10)'),
            active: rating == SadaRatings.favorite,
            activeColor: SadaPalette.goldFavorite,
            onPressed: () => onRate(
              rating == SadaRatings.favorite
                  ? SadaRatings.unrated
                  : SadaRatings.favorite,
            ),
          ),
        ],
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        _TriagePillButton(
          key: ValueKey('rate_1_${track.id}'),
          icon: Icons.block_rounded,
          label: s.t('1★ Ban', '1★ استبعاد'),
          shortcutHint: 'F8',
          active: rating == SadaRatings.disliked,
          color: SadaPalette.crimsonDisliked,
          onTap: () => onRate(SadaRatings.disliked),
        ),
        _TriagePillButton(
          key: ValueKey('rate_4_${track.id}'),
          icon: Icons.auto_awesome_rounded,
          label: s.t('4★ Loved · Overplayed', '4★ محبوب · مُشبَع'),
          shortcutHint: 'F9',
          active: rating == SadaRatings.lovedOverplayed,
          color: SadaPalette.cyanOverplayed,
          onTap: () => onRate(
            rating == SadaRatings.lovedOverplayed
                ? SadaRatings.unrated
                : SadaRatings.lovedOverplayed,
          ),
        ),
        _TriagePillButton(
          key: ValueKey('rate_5_${track.id}'),
          icon: Icons.star_rounded,
          label: s.t('5★ Favorite', '5★ مفضل'),
          shortcutHint: 'F10',
          active: rating == SadaRatings.favorite,
          color: SadaPalette.goldFavorite,
          onTap: () => onRate(
            rating == SadaRatings.favorite
                ? SadaRatings.unrated
                : SadaRatings.favorite,
          ),
        ),
        if (showFullFiveStars)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(5, (index) {
              final star = index + 1;
              final filled = rating >= star;
              final starColor = rating == SadaRatings.disliked
                  ? SadaPalette.crimsonDisliked
                  : rating == SadaRatings.lovedOverplayed
                      ? SadaPalette.cyanOverplayed
                      : SadaPalette.goldFavorite;
              return IconButton(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.all(2),
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                tooltip: SadaRatings.label(star, arabic: s.isArabic),
                onPressed: () => onRate(rating == star ? 0 : star),
                icon: Icon(
                  filled ? Icons.star_rounded : Icons.star_border_rounded,
                  size: 18,
                  color: filled ? starColor : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              );
            }),
          ),
      ],
    );
  }
}

class RatingStatusChip extends StatelessWidget {
  const RatingStatusChip({
    super.key,
    required this.rating,
    this.arabic = false,
  });

  final int rating;
  final bool arabic;

  @override
  Widget build(BuildContext context) {
    if (rating == SadaRatings.unrated) return const SizedBox.shrink();

    final (Color color, String label, IconData icon) = switch (rating) {
      5 => (SadaPalette.goldFavorite, arabic ? '5★ مفضل' : '5★ Fav', Icons.star_rounded),
      4 => (
          SadaPalette.cyanOverplayed,
          arabic ? '4★ محبوب·مُشبَع' : '4★ Overplayed',
          Icons.auto_awesome_rounded,
        ),
      3 => (SadaPalette.emerald, '3★', Icons.thumb_up_rounded),
      2 => (Colors.blueGrey, '2★', Icons.remove_rounded),
      _ => (
          SadaPalette.crimsonDisliked,
          arabic ? '1★ مستبعد' : '1★ Banned',
          Icons.block_rounded,
        ),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _TriageIconBtn extends StatelessWidget {
  const _TriageIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.active,
    required this.activeColor,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final bool active;
  final Color activeColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      padding: const EdgeInsets.all(4),
      style: active
          ? IconButton.styleFrom(
              backgroundColor: activeColor.withValues(alpha: 0.18),
            )
          : null,
      icon: Icon(
        icon,
        size: 17,
        color: active ? activeColor : cs.onSurfaceVariant,
      ),
    );
  }
}

class _TriagePillButton extends StatelessWidget {
  const _TriagePillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.shortcutHint,
    required this.active,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String shortcutHint;
  final bool active;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? color.withValues(alpha: 0.20)
              : cs.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? color : cs.outline,
            width: active ? 1.4 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: active ? color : cs.onSurfaceVariant),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? color : cs.onSurface,
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: cs.surface.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                shortcutHint,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
