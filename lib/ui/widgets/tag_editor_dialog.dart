import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/track.dart';
import '../../state/providers.dart';
import '../theme/sada_theme.dart';
import 'rating_control.dart';
import 'track_artwork.dart';

class TagEditorDialog extends ConsumerStatefulWidget {
  const TagEditorDialog({super.key, required this.track});

  final Track track;

  @override
  ConsumerState<TagEditorDialog> createState() => _TagEditorDialogState();
}

class _TagEditorDialogState extends ConsumerState<TagEditorDialog> {
  late final TextEditingController _title;
  late final TextEditingController _artist;
  late final TextEditingController _album;
  late final TextEditingController _albumArtist;
  late final TextEditingController _genre;
  late final TextEditingController _year;
  late final TextEditingController _trackNo;
  late final TextEditingController _lyrics;
  late int _rating;
  Uint8List? _newCoverBytes;
  String _newCoverMime = 'image/jpeg';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final t = widget.track;
    _title = TextEditingController(text: t.title);
    _artist = TextEditingController(text: t.artist);
    _album = TextEditingController(text: t.album);
    _albumArtist = TextEditingController(text: t.albumArtist);
    _genre = TextEditingController(text: t.genre);
    _year = TextEditingController(text: t.year?.toString() ?? '');
    _trackNo = TextEditingController(text: t.trackNumber?.toString() ?? '');
    _lyrics = TextEditingController(text: t.lyricsLrc);
    _rating = t.rating;
  }

  @override
  void dispose() {
    _title.dispose();
    _artist.dispose();
    _album.dispose();
    _albumArtist.dispose();
    _genre.dispose();
    _year.dispose();
    _trackNo.dispose();
    _lyrics.dispose();
    super.dispose();
  }

  Future<void> _pickCoverImage() async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.image,
      );
      if (picked?.path == null) return;
      final file = File(picked!.path!);
      final bytes = await file.readAsBytes();
      final lower = file.path.toLowerCase();
      setState(() {
        _newCoverBytes = bytes;
        _newCoverMime = lower.endsWith('.png') ? 'image/png' : 'image/jpeg';
      });
    } catch (_) {}
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final s = SadaStrings.of(context);
    final services = ref.read(sadaServicesProvider);
    final updates = <String, Object?>{
      'title': _title.text.trim().isEmpty ? widget.track.title : _title.text.trim(),
      'artist': _artist.text.trim(),
      'album': _album.text.trim(),
      'albumArtist': _albumArtist.text.trim(),
      'genre': _genre.text.trim(),
      'year': int.tryParse(_year.text.trim()),
      'trackNumber': int.tryParse(_trackNo.text.trim()),
      'lyricsLrc': _lyrics.text,
    };

    var updated = services.syncEngine.updateTrackFieldsLocal(
      widget.track.id,
      updates,
    );

    if (_rating != widget.track.rating) {
      await services.playbackController.rateTrack(widget.track.id, _rating);
      updated = services.db.getTrackById(widget.track.id) ?? updated;
    }

    if (updated != null && updated.hasLocalPlayableFile) {
      await services.metadataService.writeTagsToFile(
        updated,
        newCoverBytes: _newCoverBytes,
        newCoverMime: _newCoverMime,
      );
    }

    services.playbackController.showBanner(
      s.t('Saved metadata & synced CRDT changes', 'تم حفظ الوسوم ومزامنتها'),
    );
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final s = SadaStrings.of(context);
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.edit_note_rounded),
          const SizedBox(width: 8),
          Expanded(
            child: Text(s.t('Edit Tags & Lyrics', 'تعديل الوسوم والكلمات')),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _newCoverBytes != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: Image.memory(
                            _newCoverBytes!,
                            width: 64,
                            height: 64,
                            fit: BoxFit.cover,
                          ),
                        )
                      : TrackArtworkBox(track: widget.track, size: 64),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${widget.track.codec.toUpperCase()} · ${formatBytes(widget.track.fileSize)}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        OutlinedButton.icon(
                          onPressed: _pickCoverImage,
                          icon: const Icon(Icons.image_outlined, size: 16),
                          label: Text(s.t('Change Cover Art', 'تغيير الغلاف')),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                key: const ValueKey('tag_title_field'),
                controller: _title,
                decoration: InputDecoration(labelText: s.t('Title', 'العنوان')),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('tag_artist_field'),
                      controller: _artist,
                      decoration: InputDecoration(labelText: s.t('Artist', 'الفنان')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      key: const ValueKey('tag_album_field'),
                      controller: _album,
                      decoration: InputDecoration(labelText: s.t('Album', 'الألبوم')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _genre,
                      decoration: InputDecoration(labelText: s.t('Genre', 'التصنيف')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _year,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: s.t('Year', 'السنة')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _trackNo,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: s.t('Track #', 'رقم')),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                s.t('Personal Rating & Taste Signal', 'التقييم الشخصي وإشارة الذائقة'),
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: 6),
              RatingTriageBar(
                track: widget.track.copyWith(rating: _rating),
                showFullFiveStars: true,
                onRate: (r) => setState(() => _rating = r),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _lyrics,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: s.t('Lyrics / LRC ([mm:ss.xx])', 'الكلمات / LRC'),
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: Text(s.t('Cancel', 'إلغاء')),
        ),
        FilledButton.icon(
          key: const ValueKey('tag_save_btn'),
          onPressed: _saving ? null : _save,
          icon: const Icon(Icons.save_rounded, size: 18),
          label: Text(s.t('Save & Sync', 'حفظ ومزامنة')),
        ),
      ],
    );
  }
}
