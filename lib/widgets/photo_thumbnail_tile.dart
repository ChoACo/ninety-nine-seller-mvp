import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../models/photo_asset.dart';
import '../services/thumbnail_service.dart';

enum PhotoTileAction { splitBefore, moveToPrevious, moveToNext, removeFromList }

class PhotoThumbnailTile extends StatefulWidget {
  const PhotoThumbnailTile({
    super.key,
    required this.photo,
    required this.thumbnailProvider,
    required this.canSplitBefore,
    required this.canMoveToPrevious,
    required this.canMoveToNext,
    required this.onAction,
    required this.onThumbnailFailed,
  });

  final PhotoAsset photo;
  final PhotoThumbnailProvider thumbnailProvider;
  final bool canSplitBefore;
  final bool canMoveToPrevious;
  final bool canMoveToNext;
  final ValueChanged<PhotoTileAction> onAction;
  final ValueChanged<PhotoAsset> onThumbnailFailed;

  @override
  State<PhotoThumbnailTile> createState() => _PhotoThumbnailTileState();
}

class _PhotoThumbnailTileState extends State<PhotoThumbnailTile> {
  late Future<Uint8List> _thumbnail;
  bool _reportedFailure = false;

  @override
  void initState() {
    super.initState();
    _thumbnail = widget.thumbnailProvider.loadThumbnail(widget.photo);
  }

  @override
  void didUpdateWidget(covariant PhotoThumbnailTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo.path != widget.photo.path ||
        oldWidget.thumbnailProvider != widget.thumbnailProvider) {
      _reportedFailure = false;
      _thumbnail = widget.thumbnailProvider.loadThumbnail(widget.photo);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: 174,
      child: Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: FutureBuilder<Uint8List>(
                future: _thumbnail,
                builder: (context, snapshot) {
                  if (snapshot.hasData) {
                    return Image.memory(
                      snapshot.data!,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                    );
                  }
                  if (snapshot.hasError) {
                    _reportFailure();
                    return ColoredBox(
                      color: colors.surfaceContainerHighest,
                      child: const Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.broken_image_outlined),
                          SizedBox(height: 6),
                          Text('썸네일 오류'),
                        ],
                      ),
                    );
                  }
                  return ColoredBox(
                    color: colors.surfaceContainerHighest,
                    child: const Center(child: CircularProgressIndicator()),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Tooltip(
                      message: widget.photo.fileName,
                      child: Text(
                        widget.photo.fileName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ),
                  PopupMenuButton<PhotoTileAction>(
                    tooltip: '사진 그룹 수정',
                    onSelected: widget.onAction,
                    itemBuilder: (context) => [
                      if (widget.canSplitBefore)
                        const PopupMenuItem(
                          value: PhotoTileAction.splitBefore,
                          child: Text('이 사진 앞에서 그룹 나누기'),
                        ),
                      if (widget.canMoveToPrevious)
                        const PopupMenuItem(
                          value: PhotoTileAction.moveToPrevious,
                          child: Text('이전 그룹으로 이동'),
                        ),
                      if (widget.canMoveToNext)
                        const PopupMenuItem(
                          value: PhotoTileAction.moveToNext,
                          child: Text('다음 그룹으로 이동'),
                        ),
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: PhotoTileAction.removeFromList,
                        child: Text('현재 목록에서 사진 제외'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _reportFailure() {
    if (_reportedFailure) return;
    _reportedFailure = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onThumbnailFailed(widget.photo);
    });
  }
}
