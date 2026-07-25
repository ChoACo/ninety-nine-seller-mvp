import 'dart:io';

import 'package:flutter/material.dart';

import '../services/thumbnail_service.dart';

/// Displays a disk-cached preview while preserving the original image path for
/// analysis and export workflows.
class CachedThumbnailImage extends StatefulWidget {
  const CachedThumbnailImage({
    super.key,
    required this.imagePath,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.maxDimension = 256,
    this.placeholder,
    this.errorWidget,
    this.service,
  });

  final String imagePath;
  final double? width;
  final double? height;
  final BoxFit fit;
  final AlignmentGeometry alignment;
  final int maxDimension;
  final Widget? placeholder;
  final Widget? errorWidget;
  final ThumbnailService? service;

  @override
  State<CachedThumbnailImage> createState() => _CachedThumbnailImageState();
}

class _CachedThumbnailImageState extends State<CachedThumbnailImage> {
  late Future<String> _thumbnailPath;

  ThumbnailService get _service => widget.service ?? ThumbnailService.instance;

  @override
  void initState() {
    super.initState();
    _thumbnailPath = _resolveThumbnail();
  }

  @override
  void didUpdateWidget(CachedThumbnailImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imagePath != widget.imagePath ||
        oldWidget.maxDimension != widget.maxDimension ||
        oldWidget.service != widget.service) {
      _thumbnailPath = _resolveThumbnail();
    }
  }

  Future<String> _resolveThumbnail() {
    return _service.getThumbnailPath(
      widget.imagePath,
      maxDimension: widget.maxDimension,
    );
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: _thumbnailPath,
      builder: (context, snapshot) {
        final path = snapshot.data;
        if (path != null && path.isNotEmpty) {
          return Image.file(
            File(path),
            key: ValueKey<String>(path),
            width: widget.width,
            height: widget.height,
            fit: widget.fit,
            alignment: widget.alignment,
            filterQuality: FilterQuality.low,
            errorBuilder: (_, __, ___) => _errorWidget(context),
          );
        }
        if (snapshot.hasError) return _errorWidget(context);
        return _placeholder(context);
      },
    );
  }

  Widget _placeholder(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child:
          widget.placeholder ??
          ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const Center(child: Icon(Icons.image_outlined, size: 16)),
          ),
    );
  }

  Widget _errorWidget(BuildContext context) {
    return SizedBox(
      width: widget.width,
      height: widget.height,
      child:
          widget.errorWidget ??
          ColoredBox(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: const Center(child: Icon(Icons.broken_image_outlined)),
          ),
    );
  }
}
