import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../home/presentation/widgets/home_widgets.dart';
import '../data/group_detail_models.dart';

/// A group's Guidelines as a page of its own (BUG-027), laid out like Group Members (BUG-082):
/// the green header, the group it belongs to, then the guidelines — the create form's
/// "Description / guidelines" — with each line kept, "-" / "•" lines as bullets and "1." lines
/// as a numbered list.
class GroupGuidelinesScreen extends StatelessWidget {
  const GroupGuidelinesScreen({super.key, required this.group});
  final GroupDetail group;

  @override
  Widget build(BuildContext context) {
    final blocks = guidelineBlocks(group.description ?? '');
    // One marker column for the whole list, as wide as its widest marker ("12." over "9."),
    // so every item's text starts at the same place, wrapped lines included.
    final scaler = MediaQuery.textScalerOf(context);
    final markerWidth = blocks.fold<double>(0, (w, b) {
      final marker = b.marker;
      if (marker == null) return w;
      final painter = TextPainter(
        text: TextSpan(text: marker, style: _BlockView.markerStyle),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width > w ? width : w;
    }) + 8;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _Header(),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
              children: [
                _GroupLine(group: group),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: blocks.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.fromLTRB(0, 18, 0, 28),
                          child: Column(
                            children: [
                              Icon(Icons.info_outline, color: AppColors.textMuted, size: 28),
                              SizedBox(height: 8),
                              Text('No guidelines yet.', style: TextStyle(color: AppColors.textMuted, fontSize: 14)),
                            ],
                          ),
                        )
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [for (final b in blocks) _BlockView(block: b, markerWidth: markerWidth)],
                        ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One line of the guidelines: a paragraph, a bullet, or a numbered item ([marker] "3.").
class GuidelineBlock {
  const GuidelineBlock.paragraph(this.text) : marker = null;
  const GuidelineBlock.bullet(this.text) : marker = '•';
  const GuidelineBlock.numbered(this.marker, this.text);
  final String? marker;
  final String text;

  @override
  bool operator ==(Object other) => other is GuidelineBlock && other.marker == marker && other.text == text;
  @override
  int get hashCode => Object.hash(marker, text);
  @override
  String toString() => marker == null ? text : '$marker $text';
}

final _bullet = RegExp(r'^[-•*–]\s+(.*)$');
final _numbered = RegExp(r'^(\d{1,3})[.)]\s+(.*)$');

/// Splits the guidelines text into lines to lay out; blank lines only separate them.
List<GuidelineBlock> guidelineBlocks(String text) => [
      for (final raw in text.split('\n'))
        if (raw.trim().isNotEmpty) _block(raw.trim()),
    ];

GuidelineBlock _block(String line) {
  final b = _bullet.firstMatch(line);
  if (b != null) return GuidelineBlock.bullet(b.group(1)!);
  final n = _numbered.firstMatch(line);
  if (n != null) return GuidelineBlock.numbered('${n.group(1)}.', n.group(2)!);
  return GuidelineBlock.paragraph(line);
}

class _BlockView extends StatelessWidget {
  const _BlockView({required this.block, required this.markerWidth});
  final GuidelineBlock block;
  final double markerWidth;

  static const _style = TextStyle(fontSize: 14.5, height: 1.5, color: AppColors.textPrimary);
  static final markerStyle = _style.copyWith(color: AppColors.primary, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    final marker = block.marker;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: marker == null
          ? Text(block.text, style: _style)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: markerWidth, child: Text(marker, style: markerStyle)),
                Expanded(child: Text(block.text, style: _style)),
              ],
            ),
    );
  }
}

/// Which group these are: its photo, name and creator.
class _GroupLine extends StatelessWidget {
  const _GroupLine({required this.group});
  final GroupDetail group;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        children: [
          Avatar(name: group.title, photoUrl: group.photoUrl, radius: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(group.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text('Created by ${group.creatorName}',
                    style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;
    return Container(
      color: AppColors.primary,
      padding: EdgeInsets.fromLTRB(16, topPad + 14, 16, 16),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => Navigator.of(context).maybePop(),
            behavior: HitTestBehavior.opaque,
            child: const Padding(
              padding: EdgeInsets.only(right: 8),
              child: Icon(Icons.chevron_left, color: Colors.white, size: 28),
            ),
          ),
          const Text('Guidelines', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 18)),
        ],
      ),
    );
  }
}
