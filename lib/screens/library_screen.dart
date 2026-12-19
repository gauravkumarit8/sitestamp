import 'dart:io';

import 'package:flutter/material.dart';
import '../l10n/app_language.dart';
import '../widgets/tx.dart';
import 'package:gal/gal.dart';
import 'package:share_plus/share_plus.dart';

import '../models/library_item.dart';
import '../models/saved_photo.dart';
import '../models/stamp_data.dart';
import '../services/ads_service.dart';
import '../services/billing_service.dart';
import '../services/collage_service.dart';
import '../services/entitlements.dart';
import '../services/export_service.dart';
import '../services/integrity_service.dart';
import '../services/photo_library.dart';
import '../widgets/ad_banner.dart';
import 'annotate_screen.dart';
import 'photo_preview_screen.dart';
import 'pro_screen.dart';

enum _ExportKind { pdf, csv }

/// Grid of photos kept inside the app, with project filter, multi-select,
/// share, remove, and (Pro) PDF/CSV export.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    required this.library,
    required this.entitlements,
    required this.billing,
  });

  final PhotoLibrary library;
  final Entitlements entitlements;
  final BillingService billing;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  List<LibraryItem> _all = const [];
  bool _loading = true;
  String? _filter; // null = all, '' = default (no project), else project name
  final Set<String> _selected = <String>{};

  @override
  void initState() {
    super.initState();
    widget.library.addListener(_reload);
    if (widget.entitlements.showAds) AdsService.instance.loadRewarded();
    _reload();
  }

  @override
  void dispose() {
    widget.library.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final items = await widget.library.list();
    if (!mounted) return;
    setState(() {
      _all = items;
      _loading = false;
      _selected.removeWhere((id) => !items.any((i) => i.id == id));
    });
  }

  List<LibraryItem> get _visible {
    if (_filter == null) return _all;
    return _all.where((i) => i.data.project.trim() == _filter).toList();
  }

  List<String> get _projects {
    final names = <String>{
      for (final i in _all)
        if (i.data.project.trim().isNotEmpty) i.data.project.trim(),
    };
    return names.toList()..sort();
  }

  List<LibraryItem> get _targets {
    if (_selected.isEmpty) return _visible;
    return _all.where((i) => _selected.contains(i.id)).toList();
  }

  bool get _selecting => _selected.isNotEmpty;

  void _toggle(LibraryItem it) {
    setState(() {
      if (!_selected.remove(it.id)) _selected.add(it.id);
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Tx(msg)));
  }

  Future<void> _shareSelected() async {
    final items = _targets;
    if (items.isEmpty) return;
    if (items.length > 20) {
      _toast('Select up to 20 photos to share at once.');
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(
          subject: 'SiteStamp photos',
          text: items.length == 1
              ? items.first.toSavedPhoto().shareText
              : '${items.length} photos from SiteStamp',
          files: [for (final i in items) XFile(i.path, mimeType: 'image/jpeg')],
        ),
      );
    } catch (_) {
      _toast('Could not open the share sheet.');
    }
  }

  Future<void> _deleteSelected() async {
    final items = _targets;
    if (items.isEmpty || !_selecting) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Tx('Remove ${items.length} photo${items.length == 1 ? '' : 's'}?'),
        content: const Tx(
          'They are removed from this list only. The copies in your phone '
          'gallery are not deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Tx('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Tx('Remove'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await widget.library.deleteAll(items);
    if (mounted) setState(_selected.clear);
  }

  Future<void> _export(_ExportKind kind) async {
    if (!widget.entitlements.canExport) {
      final allowed = await _unlockExportOnce();
      if (!allowed) return;
    }
    final items = _targets;
    if (items.isEmpty) {
      _toast('No photos to export.');
      return;
    }
    final label = _selecting
        ? null
        : (_filter == null || _filter!.isEmpty ? null : _filter);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(
              child: Tx(
                kind == _ExportKind.pdf
                    ? 'Building PDF...'
                    : 'Building spreadsheet...',
              ),
            ),
          ],
        ),
      ),
    );
    String? path;
    String? error;
    try {
      path = kind == _ExportKind.pdf
          ? await ExportService.exportPdf(items, projectLabel: label)
          : await ExportService.exportCsv(items, projectLabel: label);
    } catch (e) {
      error = 'Export failed. Try fewer photos.';
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (error != null || path == null) {
      _toast(error ?? 'Export failed.');
      return;
    }
    if (kind == _ExportKind.pdf && items.length > ExportService.maxPdfPhotos) {
      _toast('PDF includes the newest ${ExportService.maxPdfPhotos} photos.');
    }
    try {
      await ExportService.shareFile(
        path,
        kind == _ExportKind.pdf ? 'application/pdf' : 'text/csv',
      );
    } catch (_) {
      _toast('Could not open the share sheet.');
    }
  }

  /// Free users: watch one rewarded ad to export once, or go Pro.
  Future<bool> _unlockExportOnce() async {
    final adAvailable =
        widget.entitlements.showAds && AdsService.instance.rewardedAvailable;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Tx('Export is a Pro feature'),
        content: Tx(
          adAvailable
              ? 'Watch a short ad to export once, or upgrade to Pro for '
                  'unlimited exports and no ads.'
              : 'Upgrade to Pro for unlimited PDF and CSV exports and no ads.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('cancel'),
            child: const Tx('Not now'),
          ),
          if (adAvailable)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('ad'),
              child: const Tx('Watch ad'),
            ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('pro'),
            child: const Tx('Upgrade'),
          ),
        ],
      ),
    );
    if (choice == 'pro') {
      _openPro();
      return false;
    }
    if (choice != 'ad') return false;
    final earned = await AdsService.instance.showRewarded();
    if (!earned) _toast('No reward earned. Try again or upgrade to Pro.');
    return earned;
  }

  Future<void> _checkIntegrity() async {
    final targets = _targets;
    if (targets.isEmpty) {
      _toast('Nothing to check yet.');
      return;
    }
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Expanded(child: Tx('Checking photos...')),
            ],
          ),
        ),
      ),
    );
    late final IntegrityReport report;
    try {
      report = await IntegrityService.checkAll(targets);
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
    }
    if (!mounted) return;
    final unchanged = report.count(IntegrityStatus.unchanged);
    final changed = report.count(IntegrityStatus.modified);
    final missing = report.count(IntegrityStatus.missing);
    final noPrint = report.count(IntegrityStatus.noFingerprint);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Tx(report.clean ? 'No changes found' : 'Some photos were changed'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${tr('Unchanged')}: $unchanged'),
            if (changed > 0) Text('${tr('Changed after capture')}: $changed'),
            if (missing > 0) Text('${tr('File missing')}: $missing'),
            if (noPrint > 0)
              Text('${tr('No fingerprint (older photo)')}: $noPrint'),
            const SizedBox(height: 12),
            const Tx(
              'This compares the copy kept inside the app with the '
              'fingerprint saved when the photo was taken. Copies in your '
              'gallery are not checked.',
              style: TextStyle(fontSize: 12),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Tx('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _makeCollage() async {
    if (!widget.entitlements.canMakeCollage) {
      _openPro();
      return;
    }
    final picked = _all.where((i) => _selected.contains(i.id)).toList();
    if (picked.length != 2) {
      _toast('Select exactly 2 photos: the Before and the After.');
      return;
    }
    picked.sort((a, b) => a.data.time.compareTo(b.data.time));

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const AlertDialog(
        content: Row(
          children: [
            CircularProgressIndicator(),
            SizedBox(width: 20),
            Expanded(child: Tx('Building Before / After...')),
          ],
        ),
      ),
    );
    String? path;
    try {
      path = await CollageService.build(
        before: picked.first,
        after: picked.last,
      );
    } catch (_) {}
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (path == null) {
      _toast('Could not build the Before / After image.');
      return;
    }
    try {
      await Gal.putImage(
        path,
        album: StampData.albumFor(picked.last.data.project),
      );
    } catch (_) {}
    try {
      await SharePlus.instance.share(
        ShareParams(
          subject: 'Before / After',
          text: 'Before / After\n${picked.last.toSavedPhoto().shareText}',
          files: [XFile(path, mimeType: 'image/jpeg')],
        ),
      );
    } catch (_) {
      _toast('Saved to your gallery. Could not open the share sheet.');
    }
  }

  void _openPro() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProScreen(
          billing: widget.billing,
          entitlements: widget.entitlements,
        ),
      ),
    );
  }

  void _annotate(SavedPhoto photo) {
    if (!widget.entitlements.canAnnotate) {
      _openPro();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnnotateScreen(photo: photo, library: widget.library),
      ),
    );
  }

  void _open(LibraryItem it) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PhotoPreviewScreen(
          photo: it.toSavedPhoto(),
          onAnnotate: _annotate,
          annotateLocked: !widget.entitlements.canAnnotate,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _visible;
    return Scaffold(
      appBar: AppBar(
        leading: _selecting
            ? IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(_selected.clear),
              )
            : null,
        title: Tx(
          _selecting ? '${_selected.length} ${tr('selected')}' : 'Photos',
        ),
        actions: [
          if (_selecting) ...[
            IconButton(
              icon: const Icon(Icons.share),
              tooltip: tr('Share'),
              onPressed: _shareSelected,
            ),
            IconButton(
              icon: Icon(
                widget.entitlements.canMakeCollage
                    ? Icons.compare
                    : Icons.lock_outline,
              ),
              tooltip: tr('Before / After image'),
              onPressed: _makeCollage,
            ),
            IconButton(
              icon: const Icon(Icons.delete_outline),
              tooltip: tr('Remove from app'),
              onPressed: _deleteSelected,
            ),
          ],
          IconButton(
            icon: const Icon(Icons.verified_outlined),
            tooltip: tr('Check photo integrity'),
            onPressed: _checkIntegrity,
          ),
          PopupMenuButton<_ExportKind>(
            icon: Icon(
              widget.entitlements.canExport
                  ? Icons.file_download_outlined
                  : Icons.lock_outline,
            ),
            tooltip: tr('Export'),
            onSelected: _export,
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: _ExportKind.pdf,
                child: Tx('PDF report'),
              ),
              PopupMenuItem(
                value: _ExportKind.csv,
                child: Tx('CSV spreadsheet'),
              ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_projects.isNotEmpty) _buildFilters(),
                Expanded(
                  child: items.isEmpty
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.all(24),
                            child: Tx(
                              'No photos here yet. Photos you take with '
                              'SiteStamp appear in this list.',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(4),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 4,
                            crossAxisSpacing: 4,
                          ),
                          itemCount: items.length,
                          itemBuilder: (context, index) => _cell(items[index]),
                        ),
                ),
                Center(child: AdBanner(entitlements: widget.entitlements)),
                if (!widget.entitlements.isPro)
                  const Padding(
                    padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Tx(
                      'Free plan keeps your latest 50 photos in this list. '
                      'All photos stay in your phone gallery. Pro keeps '
                      'everything and adds PDF/CSV export.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildFilters() {
    final chips = <MapEntry<String?, String>>[
      const MapEntry(null, 'All'),
      const MapEntry('', 'Default'),
      for (final p in _projects) MapEntry(p, p),
    ];
    return SizedBox(
      height: 48,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: chips.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final c = chips[index];
          return ChoiceChip(
            label: Text(
              (c.key == null || c.key == '') ? tr(c.value) : c.value,
            ),
            selected: _filter == c.key,
            onSelected: (_) => setState(() {
              _filter = c.key;
              _selected.clear();
            }),
          );
        },
      ),
    );
  }

  Widget _cell(LibraryItem it) {
    final selected = _selected.contains(it.id);
    return GestureDetector(
      onTap: () => _selecting ? _toggle(it) : _open(it),
      onLongPress: () => _toggle(it),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.file(
            File(it.path),
            fit: BoxFit.cover,
            cacheWidth: 300,
            errorBuilder: (context, error, stack) =>
                const Icon(Icons.image_not_supported_outlined),
          ),
          if (selected)
            Container(
              color: const Color(0x66FF8F00),
              alignment: Alignment.topRight,
              padding: const EdgeInsets.all(6),
              child: const Icon(Icons.check_circle, color: Colors.white),
            ),
        ],
      ),
    );
  }
}
