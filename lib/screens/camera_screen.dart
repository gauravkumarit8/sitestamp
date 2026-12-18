import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import '../widgets/tx.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config.dart';
import '../l10n/app_language.dart';
import '../models/checklist.dart';
import '../models/photo_id.dart';
import '../models/saved_photo.dart';
import '../models/site_location.dart';
import '../models/stamp_data.dart';
import '../models/stamp_style.dart';
import '../services/address_service.dart';
import '../services/app_settings.dart';
import '../services/billing_service.dart';
import '../services/crash_log.dart';
import '../services/entitlements.dart';
import '../services/feedback.dart';
import '../services/location_service.dart';
import '../services/photo_library.dart';
import '../services/stamp_service.dart';
import '../widgets/gps_status_pill.dart';
import '../widgets/stamp_preview.dart';
import 'annotate_screen.dart';
import 'library_screen.dart';
import 'photo_preview_screen.dart';
import 'pro_screen.dart';

class CameraScreen extends StatefulWidget {
  const CameraScreen({
    super.key,
    required this.settings,
    required this.entitlements,
    required this.billing,
    required this.library,
  });

  final AppSettings settings;
  final Entitlements entitlements;
  final BillingService billing;
  final PhotoLibrary library;

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver {
  final LocationService _location = LocationService();
  final AddressService _address = AddressService();
  final TextEditingController _memo = TextEditingController();

  List<CameraDescription> _cameras = const [];
  CameraController? _controller;
  int _cameraIndex = 0;
  FlashMode _flash = FlashMode.auto;
  bool _initializing = false;
  bool _saving = false;
  String? _error;

  // zoom / focus / shutter feedback
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _zoom = 1.0;
  double _baseZoom = 1.0;
  Offset? _focusPoint;
  Timer? _focusTimer;
  bool _shutterFlash = false;
  SavedPhoto? _lastPhoto;
  int? _selectedStep; // step chosen by the user; null = next unfinished step
  int _timerSeconds = 0; // self-timer: 0 (off), 3 or 10
  int? _countdown; // seconds left while counting down
  Timer? _countdownTimer;
  String? _suggestedProject; // project whose job site we are standing in
  String? _dismissedProject; // suggestion the user closed

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _location.latest.addListener(_onFix);
    _location.start(); // pre-warm GPS immediately
    widget.library.addListener(_refreshLatest);
    _refreshLatest();
    _initCamera();
  }

  Future<void> _refreshLatest() async {
    final items = await widget.library.list();
    if (!mounted) return;
    setState(() {
      _lastPhoto = items.isEmpty ? null : items.first.toSavedPhoto();
    });
  }

  bool get _addressEnabled =>
      widget.settings.showAddress && widget.entitlements.canShowAddress;

  void _onFix() {
    final p = _location.latest.value;
    if (p != null && _addressEnabled) {
      _address.update(p); // background lookup, never blocks capture
    }
    if (p != null) _checkSiteSuggestion(p);
  }

  void _checkSiteSuggestion(Position p) {
    if (!mounted || !widget.entitlements.canUseProjects || p.accuracy > 75) return;
    final match = suggestProject(
      projects: widget.settings.projects,
      siteFor: widget.settings.siteFor,
      current: widget.settings.project,
      lat: p.latitude,
      lon: p.longitude,
    );
    if (match == null) {
      if (_suggestedProject != null || _dismissedProject != null) {
        setState(() {
          _suggestedProject = null;
          _dismissedProject = null;
        });
      }
      return;
    }
    if (match == _dismissedProject || match == _suggestedProject) return;
    setState(() => _suggestedProject = match);
  }

  void _acceptSuggestion() {
    final name = _suggestedProject;
    if (name == null) return;
    widget.settings.selectProject(name);
    setState(() {
      _suggestedProject = null;
      _selectedStep = null;
    });
  }

  void _dismissSuggestion() {
    setState(() {
      _dismissedProject = _suggestedProject;
      _suggestedProject = null;
    });
  }

  void _annotatePhoto(SavedPhoto photo) {
    if (!widget.entitlements.canAnnotate) {
      _openProScreen();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AnnotateScreen(photo: photo, library: widget.library),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusTimer?.cancel();
    _countdownTimer?.cancel();
    widget.library.removeListener(_refreshLatest);
    _location.latest.removeListener(_onFix);
    _address.dispose();
    _location.dispose();
    _memo.dispose();
    _controller?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      final c = _controller;
      if (c != null && !_saving) {
        _controller = null;
        if (mounted) setState(() {});
        c.dispose();
      }
      _location.stop();
    } else if (state == AppLifecycleState.resumed) {
      _location.restart();
      if (_controller == null && !_initializing) _initCamera();
    }
  }

  Future<void> _initCamera() async {
    if (_initializing) return;
    _initializing = true;
    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
        final back = _cameras.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
        );
        _cameraIndex = back >= 0 ? back : 0;
      }
      if (_cameras.isEmpty) {
        _setError('No camera found on this device.');
        return;
      }
      final c = CameraController(
        _cameras[_cameraIndex],
        ResolutionPreset.high, // avoids RAM spikes on budget devices
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await c.initialize();
      await c.lockCaptureOrientation(DeviceOrientation.portraitUp);
      try {
        await c.setFlashMode(_flash);
      } catch (_) {} // front cameras often have no flash
      try {
        _minZoom = await c.getMinZoomLevel();
        _maxZoom = await c.getMaxZoomLevel();
        // Cap pinch zoom: very high digital zoom makes poor proof photos.
        if (_maxZoom > 8.0) _maxZoom = 8.0;
        _zoom = _minZoom;
      } catch (_) {
        _minZoom = _maxZoom = _zoom = 1.0;
      }
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _controller = c;
        _error = null;
      });
    } on CameraException catch (e) {
      _setError('Camera error: ${e.description ?? e.code}');
    } catch (e) {
      _setError('Camera error: $e');
    } finally {
      _initializing = false;
    }
  }

  Future<void> _focusAt(Offset p, Size size) async {
    FocusScope.of(context).unfocus(); // dismiss keyboard on preview tap
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final point = Offset(
      (p.dx / size.width).clamp(0.0, 1.0).toDouble(),
      (p.dy / size.height).clamp(0.0, 1.0).toDouble(),
    );
    setState(() => _focusPoint = p);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _focusPoint = null);
    });
    try {
      await c.setFocusPoint(point);
      await c.setExposurePoint(point);
    } catch (_) {} // not supported on every camera
  }

  Future<void> _setZoom(double z) async {
    final c = _controller;
    if (c == null || !c.value.isInitialized) return;
    final clamped = z.clamp(_minZoom, _maxZoom).toDouble();
    if ((clamped - _zoom).abs() < 0.01) return;
    setState(() => _zoom = clamped);
    try {
      await c.setZoomLevel(clamped);
    } catch (_) {}
  }

  void _cycleTimer() {
    setState(() {
      _timerSeconds = _timerSeconds == 0 ? 3 : (_timerSeconds == 3 ? 10 : 0);
    });
  }

  void _onShutterTap() {
    if (_countdown != null) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
      setState(() => _countdown = null);
      return;
    }
    if (_timerSeconds == 0) {
      _capture();
      return;
    }
    setState(() => _countdown = _timerSeconds);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      final left = (_countdown ?? 0) - 1;
      if (left <= 0) {
        t.cancel();
        _countdownTimer = null;
        setState(() => _countdown = null);
        _capture();
      } else {
        setState(() => _countdown = left);
      }
    });
  }

  /// Large photos need Pro; everyone else falls back to Standard.
  PhotoSize _effectivePhotoSize() {
    final p = widget.settings.photoSize;
    if (p == PhotoSize.large && !widget.entitlements.isPro) {
      return PhotoSize.standard;
    }
    return p;
  }

  void _setError(String msg) {
    if (mounted) setState(() => _error = msg);
  }

  Future<void> _switchCamera() async {
    if (_cameras.length < 2 || _saving || _initializing) return;
    final current = _cameras[_cameraIndex].lensDirection;
    final target = current == CameraLensDirection.back
        ? CameraLensDirection.front
        : CameraLensDirection.back;
    final idx = _cameras.indexWhere((c) => c.lensDirection == target);
    if (idx < 0) return;

    final old = _controller;
    setState(() {
      _controller = null;
      _cameraIndex = idx;
    });
    await old?.dispose();
    await _initCamera();
  }

  Future<void> _cycleFlash() async {
    final next = switch (_flash) {
      FlashMode.auto => FlashMode.always,
      FlashMode.always => FlashMode.off,
      _ => FlashMode.auto,
    };
    setState(() => _flash = next);
    try {
      await _controller?.setFlashMode(next);
    } catch (_) {}
  }

  IconData get _flashIcon => switch (_flash) {
        FlashMode.always => Icons.flash_on,
        FlashMode.off => Icons.flash_off,
        _ => Icons.flash_auto,
      };

  Future<void> _capture() async {
    final c = _controller;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) return;
    if (_saving) return;
    setState(() {
      _saving = true;
      _shutterFlash = true;
    });
    HapticFeedback.mediumImpact();
    Future<void>.delayed(const Duration(milliseconds: 140), () {
      if (mounted) setState(() => _shutterFlash = false);
    });

    try {
      // Make sure we can save BEFORE taking the picture.
      final ok = await Gal.hasAccess(toAlbum: true) ||
          await Gal.requestAccess(toAlbum: true);
      if (!ok) {
        _toast('Photo library access is needed to save pictures.');
        return;
      }

      // Snapshot GPS + time at the moment of the tap.
      final fix = _location.freshFix();
      final activeProject =
          widget.entitlements.canUseProjects ? widget.settings.project : '';
      final site = (widget.entitlements.canUseGeofence && activeProject.isNotEmpty)
          ? widget.settings.siteFor(activeProject)
          : null;
      final double? siteDistance = (site != null && fix != null)
          ? site.distanceTo(fix.latitude, fix.longitude)
          : null;
      final checklist =
          widget.entitlements.canUseChecklists ? widget.settings.activeChecklist : null;
      final stepIdx = checklist == null ? null : _currentStepIndex();
      final stepLabel =
          (checklist != null && stepIdx != null) ? checklist.stepLabel(stepIdx) : '';
      final data = _location.snapshot(
        format: widget.settings.stampFormat,
        step: stepLabel,
        photoId: PhotoId.generate(),
        siteDistanceM: siteDistance,
        siteRadiusM: site?.radius,
        branding: widget.entitlements.showBranding,
        locationMode: widget.settings.locationMode,
        project: widget.entitlements.canUseProjects ? widget.settings.project : '',
        company: widget.entitlements.canUseStampText
            ? widget.settings.companyName
            : '',
        reference: widget.entitlements.canUseStampText
            ? widget.settings.reference
            : '',
        inspector: widget.entitlements.canUseStampText
            ? widget.settings.inspector
            : '',
        time: DateTime.now(),
        memo: _memo.text.trim(),
        address: (_addressEnabled && fix != null)
            ? _address.addressFor(fix)
            : null,
      );

      final shot = await c.takePicture();
      final item = await StampService.stampAndSave(
        rawPath: shot.path,
        data: data,
        style: widget.entitlements.canCustomizeStamp
            ? widget.settings.stampStyle
            : const StampStyle(),
        library: widget.library,
        libraryLimit: widget.entitlements.libraryLimit,
        maxSide: _effectivePhotoSize().maxSide,
      );
      await widget.settings.addRecentMemo(data.memo);
      if (checklist != null && stepIdx != null) {
        await widget.settings.markStepDone(activeProject, stepIdx);
        if (mounted) setState(() => _selectedStep = null);
      }
      if (mounted && item != null) {
        setState(() => _lastPhoto = item.toSavedPhoto());
      }
      _toast(data.hasFix
          ? 'Saved to gallery'
          : 'Saved (no GPS fix - location not stamped)');
    } catch (e) {
      _toast('Could not save photo: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Tx(msg),
          duration: const Duration(milliseconds: 1800),
        ),
      );
  }

  Future<void> _onPillTap() async {
    if (!_location.serviceEnabled.value) {
      await Geolocator.openLocationSettings();
    }
    await _location.restart();
  }

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: LayoutBuilder(
              builder: (context, constraints) => GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _focusAt(d.localPosition, constraints.biggest),
                onScaleStart: (_) => _baseZoom = _zoom,
                onScaleUpdate: (d) {
                  if (d.pointerCount >= 2) _setZoom(_baseZoom * d.scale);
                },
                child: _buildPreview(),
              ),
            ),
          ),
          // Rule-of-thirds grid (optional)
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: widget.settings,
                builder: (context, _) => widget.settings.showGrid
                    ? CustomPaint(painter: _GridPainter())
                    : const SizedBox.shrink(),
              ),
            ),
          ),
          // Focus ring
          if (_focusPoint != null)
            Positioned(
              left: _focusPoint!.dx - 32,
              top: _focusPoint!.dy - 32,
              child: IgnorePointer(
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: const Color(0xFFFFCA28), width: 2),
                  ),
                ),
              ),
            ),
          // Self-timer countdown
          if (_countdown != null)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: Text(
                    '$_countdown',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 140,
                      fontWeight: FontWeight.w700,
                      shadows: [Shadow(blurRadius: 12, color: Colors.black)],
                    ),
                  ),
                ),
              ),
            ),
          // Shutter flash
          Positioned.fill(
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: _shutterFlash ? 0.55 : 0.0,
                duration: const Duration(milliseconds: 90),
                child: const ColoredBox(color: Colors.white),
              ),
            ),
          ),
          // Top bar: pinned to the top so it can never stretch the Stack
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        heightFactor: 1.0,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GpsStatusPill(
                              location: _location,
                              onTap: _onPillTap,
                            ),
                            _buildPlaceLabel(),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _RoundButton(icon: _flashIcon, onTap: _cycleFlash),
                    const SizedBox(width: 8),
                    _RoundButton(
                      icon: Icons.cameraswitch_outlined,
                      onTap: _switchCamera,
                    ),
                    const SizedBox(width: 8),
                    _RoundButton(icon: Icons.tune, onTap: _openSettings),
                  ],
                ),
              ),
            ),
          ),
          // Bottom controls
          Positioned(
            left: 0,
            right: 0,
            bottom: keyboard,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_zoom - _minZoom > 0.05)
                      Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Tx(
                          '${(_zoom / _minZoom).toStringAsFixed(1)}x',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (_suggestedProject != null)
                      Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
                        decoration: BoxDecoration(
                          color: const Color(0xCC000000),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF43A047)),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.place,
                              size: 18,
                              color: Color(0xFF43A047),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${tr('You are at a job site. Switch project?')}  '
                                '$_suggestedProject',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: _acceptSuggestion,
                              child: const Tx('Switch'),
                            ),
                            IconButton(
                              icon: const Icon(
                                Icons.close,
                                size: 18,
                                color: Colors.white70,
                              ),
                              onPressed: _dismissSuggestion,
                            ),
                          ],
                        ),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          _buildProjectChip(),
                          _buildChecklistChip(),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    _buildMemoChips(),
                    const SizedBox(height: 8),
                    ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _memo,
                      builder: (context, value, _) => TextField(
                        controller: _memo,
                        maxLength: 120,
                        maxLines: 2,
                        minLines: 1,
                        textInputAction: TextInputAction.done,
                        style: const TextStyle(color: Colors.white),
                        decoration: InputDecoration(
                          hintText: tr('Custom note / memo (optional)'),
                          counterText: '',
                          filled: true,
                          fillColor: const Color(0x99000000),
                          suffixIcon: value.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.clear),
                                  onPressed: _memo.clear,
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _buildLastPhotoThumb(),
                          ),
                        ),
                        _ShutterButton(busy: _saving, onTap: _onShutterTap),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _RoundButton(
                              icon: _timerSeconds == 0
                                  ? Icons.timer_off_outlined
                                  : (_timerSeconds == 3
                                      ? Icons.timer_3
                                      : Icons.timer_10),
                              onTap: _cycleTimer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaceLabel() {
    return ValueListenableBuilder<String?>(
      valueListenable: _address.current,
      builder: (context, value, _) {
        if (value == null || !_addressEnabled) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 4, left: 4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                shadows: [Shadow(blurRadius: 4, color: Colors.black)],
              ),
            ),
          ),
        );
      },
    );
  }

  void _openLibrary() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LibraryScreen(
          library: widget.library,
          entitlements: widget.entitlements,
          billing: widget.billing,
        ),
      ),
    );
  }

  Widget _buildLastPhotoThumb() {
    final photo = _lastPhoto;
    final frame = BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: Colors.white, width: 2),
      color: const Color(0x66000000),
    );
    if (photo == null) {
      return GestureDetector(
        onTap: _openLibrary,
        child: Container(
          width: 56,
          height: 56,
          decoration: frame,
          child: const Icon(Icons.photo_library_outlined, color: Colors.white),
        ),
      );
    }
    return GestureDetector(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PhotoPreviewScreen(
            photo: photo,
            onAllPhotos: _openLibrary,
            onAnnotate: _annotatePhoto,
            annotateLocked: !widget.entitlements.canAnnotate,
          ),
        ),
      ),
      child: Container(
        width: 56,
        height: 56,
        decoration: frame,
        clipBehavior: Clip.antiAlias,
        child: Image.file(
          File(photo.path),
          fit: BoxFit.cover,
          cacheWidth: 160,
          errorBuilder: (context, error, stack) =>
              const Icon(Icons.image_not_supported_outlined),
        ),
      ),
    );
  }

  List<String> _sampleStampLines(bool pro) {
    final fix = _location.freshFix();
    return StampData(
      time: DateTime.now(),
      memo: 'Sample note',
      latitude: fix?.latitude ?? 28.6139,
      longitude: fix?.longitude ?? 77.2090,
      altitude: fix?.altitude ?? 215,
      accuracy: fix?.accuracy ?? 5,
      format: widget.settings.stampFormat,
      address: widget.settings.showAddress ? 'Sample Street, City, State' : null,
      locationMode: widget.settings.locationMode,
      project: pro ? widget.settings.project : '',
      company: pro ? widget.settings.companyName : '',
      reference: pro ? widget.settings.reference : '',
      inspector: pro ? widget.settings.inspector : '',
      branding: !pro,
    ).toLines();
  }

  Widget _buildProjectChip() {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.settings,
        widget.entitlements,
        _location.latest,
        AppLanguage.instance,
      ]),
      builder: (context, _) {
        final pro = widget.entitlements.canUseProjects;
        final name = widget.settings.project;
        var label = (pro && name.isNotEmpty) ? name : tr('SiteStamp album');
        final site = (pro && name.isNotEmpty) ? widget.settings.siteFor(name) : null;
        final fix = _location.freshFix();
        if (site != null) {
          if (fix == null) {
            label += '  •  ${tr('locating...')}';
          } else {
            final d = site.distanceTo(fix.latitude, fix.longitude);
            label += d <= site.radius
                ? '  •  ${tr('On site')}'
                : '  •  ${StampData.formatDistance(d)} ${tr('away')}';
          }
        }
        return ActionChip(
          avatar: Icon(
            pro ? Icons.folder_outlined : Icons.lock_outline,
            size: 18,
            color: Colors.white,
          ),
          label: Text(label),
          labelStyle: const TextStyle(color: Colors.white),
          backgroundColor: const Color(0x99000000),
          onPressed: pro ? _openProjects : _openProScreen,
        );
      },
    );
  }

  /// Which step the next photo belongs to (null if no checklist or all done).
  int? _currentStepIndex() {
    final c = widget.settings.activeChecklist;
    if (c == null) return null;
    final project =
        widget.entitlements.canUseProjects ? widget.settings.project : '';
    final sel = _selectedStep;
    if (sel != null && sel >= 0 && sel < c.steps.length) return sel;
    return widget.settings.nextStepIndex(project);
  }

  Widget _buildChecklistChip() {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.settings,
        widget.entitlements,
        AppLanguage.instance,
      ]),
      builder: (context, _) {
        final pro = widget.entitlements.canUseChecklists;
        final c = pro ? widget.settings.activeChecklist : null;
        var label = tr('Checklist');
        if (pro && c != null) {
          final project =
              widget.entitlements.canUseProjects ? widget.settings.project : '';
          final done = widget.settings.completedSteps(project).length;
          final idx = _currentStepIndex();
          label = idx == null
              ? '${c.name}: ${tr('all')} ${c.steps.length} ${tr('done')}'
              : '${tr('Step')} ${idx + 1}/${c.steps.length}: ${c.steps[idx]}  ($done ${tr('done')})';
        }
        return ActionChip(
          avatar: Icon(
            pro ? Icons.checklist : Icons.lock_outline,
            size: 18,
            color: Colors.white,
          ),
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 230),
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          labelStyle: const TextStyle(color: Colors.white),
          backgroundColor: const Color(0x99000000),
          onPressed: pro ? _openChecklist : _openProScreen,
        );
      },
    );
  }

  Future<void> _openChecklist() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: AnimatedBuilder(
            animation: widget.settings,
            builder: (ctx, _) {
              final st = widget.settings;
              final project =
                  widget.entitlements.canUseProjects ? st.project : '';
              final active = st.activeChecklist;
              final done = st.completedSteps(project);
              final current = _currentStepIndex();
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    title: const Tx('Photo checklist'),
                    subtitle: Tx(
                      active == null
                          ? 'Pick a checklist. Each photo is tagged with its step.'
                          : 'Tap a step to shoot it next. Steps tick off when '
                              'you take the photo.',
                    ),
                  ),
                  for (final c in st.checklists)
                    ListTile(
                      leading: Icon(
                        c.id == active?.id
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(c.name),
                      subtitle: Tx('${c.steps.length} steps'),
                      trailing: c.builtIn
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.delete_outline),
                              tooltip: tr('Delete this checklist'),
                              onPressed: () => st.removeChecklist(c.id),
                            ),
                      onTap: () {
                        st.setActiveChecklist(c.id);
                        setState(() => _selectedStep = null);
                      },
                    ),
                  if (active != null) ...[
                    const Divider(),
                    for (var i = 0; i < active.steps.length; i++)
                      ListTile(
                        dense: true,
                        selected: i == current,
                        leading: Icon(
                          done.contains(i)
                              ? Icons.check_circle
                              : Icons.radio_button_unchecked,
                          color: done.contains(i) ? const Color(0xFF43A047) : null,
                        ),
                        title: Tx('${i + 1}. ${active.steps[i]}'),
                        onTap: () {
                          setState(() => _selectedStep = i);
                          Navigator.of(ctx).pop();
                        },
                      ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.restart_alt),
                          label: const Tx('Start over'),
                          onPressed: () {
                            st.resetProgress(project);
                            setState(() => _selectedStep = null);
                          },
                        ),
                        TextButton.icon(
                          icon: const Icon(Icons.block),
                          label: const Tx('Turn off'),
                          onPressed: () {
                            st.setActiveChecklist(null);
                            setState(() => _selectedStep = null);
                            Navigator.of(ctx).pop();
                          },
                        ),
                      ],
                    ),
                  ],
                  ListTile(
                    leading: const Icon(Icons.add),
                    title: const Tx('New checklist'),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await _newChecklistDialog();
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _newChecklistDialog() async {
    final name = TextEditingController();
    final steps = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Tx('New checklist'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                maxLength: 40,
                decoration: InputDecoration(labelText: tr('Checklist name')),
              ),
              TextField(
                controller: steps,
                minLines: 5,
                maxLines: 10,
                decoration: InputDecoration(
                  labelText: tr('Steps (one photo per line)'),
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Tx('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Tx('Create'),
          ),
        ],
      ),
    );
    final parsed = Checklist.parseSteps(steps.text);
    if (ok == true && parsed.isNotEmpty) {
      await widget.settings.addChecklist(name.text, parsed);
      if (mounted) setState(() => _selectedStep = null);
    } else if (ok == true) {
      _toast('Add at least one step.');
    }
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      name.dispose();
      steps.dispose();
    });
  }

  Future<void> _openProjects() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: AnimatedBuilder(
            animation: widget.settings,
            builder: (ctx, _) {
              final current = widget.settings.project;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const ListTile(
                    title: Tx('Project (gallery album)'),
                    subtitle: Tx(
                      'Photos are saved to an album named after the project.',
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      current.isEmpty
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                    ),
                    title: const Tx('Default (SiteStamp)'),
                    onTap: () {
                      widget.settings.selectProject('');
                      Navigator.of(ctx).pop();
                    },
                  ),
                  for (final p in widget.settings.projects)
                    ListTile(
                      leading: Icon(
                        p == current
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                      ),
                      title: Text(p),
                      subtitle: Text(
                        widget.settings.siteFor(p) == null
                            ? StampData.albumFor(p)
                            : '${StampData.albumFor(p)}\nSite set, radius '
                                '${widget.settings.siteFor(p)!.radius.round()} m',
                      ),
                      isThreeLine: widget.settings.siteFor(p) != null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(
                              widget.settings.siteFor(p) == null
                                  ? Icons.add_location_alt_outlined
                                  : Icons.edit_location_alt_outlined,
                            ),
                            tooltip: tr('Set job site (geofence)'),
                            onPressed: () async {
                              Navigator.of(ctx).pop();
                              await _setSiteDialog(p);
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            tooltip: tr('Remove from list (photos stay in gallery)'),
                            onPressed: () => widget.settings.removeProject(p),
                          ),
                        ],
                      ),
                      onTap: () {
                        widget.settings.selectProject(p);
                        Navigator.of(ctx).pop();
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.add),
                    title: const Tx('New project'),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await _newProjectDialog();
                    },
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _setSiteDialog(String project) async {
    final fix = _location.freshFix();
    final existing = widget.settings.siteFor(project);
    var radius = existing?.radius ?? 100.0;
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Tx('Job site for "$project"'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Tx(
                fix == null
                    ? 'Waiting for a GPS fix. Stand at the site and try again.'
                    : 'Use my current position (±${fix.accuracy.round()} m) '
                        'as the site point. Photos taken farther away than the '
                        'radius are flagged on the photo.',
              ),
              if (existing != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Tx(
                    'Current site: ${existing.lat.toStringAsFixed(5)}, '
                    '${existing.lon.toStringAsFixed(5)}  '
                    '(${existing.radius.round()} m)',
                  ),
                ),
              const SizedBox(height: 12),
              const Tx('Allowed radius'),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                children: [
                  for (final r in const [50.0, 100.0, 200.0, 500.0])
                    ChoiceChip(
                      label: Tx('${r.round()} m'),
                      selected: radius == r,
                      onSelected: (_) => setLocal(() => radius = r),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.of(ctx).pop('clear'),
                child: const Tx('Remove site'),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Tx('Cancel'),
            ),
            FilledButton(
              onPressed: fix == null ? null : () => Navigator.of(ctx).pop('save'),
              child: const Tx('Set here'),
            ),
          ],
        ),
      ),
    );
    if (result == 'save' && fix != null) {
      await widget.settings.setSite(
        project,
        SiteLocation(lat: fix.latitude, lon: fix.longitude, radius: radius),
      );
    } else if (result == 'clear') {
      await widget.settings.setSite(project, null);
    }
  }

  Future<void> _editStampText() async {
    final st = widget.settings;
    final company = TextEditingController(text: st.companyName);
    final reference = TextEditingController(text: st.reference);
    final inspector = TextEditingController(text: st.inspector);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Tx('Company and job details'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: company,
                maxLength: 40,
                decoration: InputDecoration(labelText: tr('Company name')),
              ),
              TextField(
                controller: reference,
                maxLength: 30,
                decoration: InputDecoration(labelText: tr('Job / reference no.')),
              ),
              TextField(
                controller: inspector,
                maxLength: 30,
                decoration: InputDecoration(labelText: tr('Inspector name')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Tx('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Tx('Save'),
          ),
        ],
      ),
    );
    if (saved == true) {
      await st.setStampText(
        company: company.text,
        reference: reference.text,
        inspector: inspector.text,
      );
    }
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      company.dispose();
      reference.dispose();
      inspector.dispose();
    });
  }

  Future<void> _newProjectDialog() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Tx('New project'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 30,
          decoration: InputDecoration(hintText: tr('e.g. Tower A, Site 12')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Tx('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text),
            child: const Tx('Create'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 500), controller.dispose);
    if (name != null && name.trim().isNotEmpty) {
      await widget.settings.addProject(name);
    }
  }

  Widget _buildMemoChips() {
    return AnimatedBuilder(
      animation: Listenable.merge([
        widget.settings,
        widget.entitlements,
        AppLanguage.instance,
      ]),
      builder: (context, _) {
        final recents =
            widget.settings.recentMemos.take(widget.entitlements.maxRecentMemos).toList();
        final all = <String>[
          ...recents,
          ...AppSettings.defaultPresets.where((p) => !recents.contains(p)),
        ];
        return SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: all.length,
            separatorBuilder: (context, index) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final text = all[index];
              final isRecent = recents.contains(text);
              return InputChip(
                label: Text(isRecent ? text : tr(text)),
                labelStyle: const TextStyle(color: Colors.white),
                backgroundColor: const Color(0x99000000),
                onPressed: () {
                  _memo.value = TextEditingValue(
                    text: text,
                    selection: TextSelection.collapsed(offset: text.length),
                  );
                },
                onDeleted:
                    isRecent ? () => widget.settings.removeRecentMemo(text) : null,
              );
            },
          ),
        );
      },
    );
  }

  void _openProScreen() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ProScreen(
          billing: widget.billing,
          entitlements: widget.entitlements,
        ),
      ),
    );
  }

  Future<void> _openPrivacyPolicy() async {
    try {
      final ok = await launchUrl(
        Uri.parse(kPrivacyPolicyUrl),
        mode: LaunchMode.externalApplication,
      );
      if (!ok) _toast('Could not open the privacy policy.');
    } catch (_) {
      _toast('Could not open the privacy policy.');
    }
  }

  Future<void> _emailSupport({bool withDetails = false}) async {
    final fix = _location.freshFix();
    final gps = fix == null
        ? 'no fresh fix'
        : '±${fix.accuracy.round()} m'
            '${_location.mockSeenRecently ? ', mock flagged' : ''}'
            '${_location.clockMismatch ? ', clock mismatch' : ''}';
    final lastError = withDetails ? await CrashLog.last() : '';
    final body = withDetails
        ? buildFeedbackBody(
            androidVersion: Platform.operatingSystemVersion,
            isPro: widget.entitlements.isPro,
            language: AppLanguage.instance.code,
            photoSize: widget.settings.photoSize.name,
            gps: gps,
            placeName: widget.settings.showAddress
                ? widget.settings.locationMode.name
                : 'off',
            lastError: lastError,
          )
        : '';
    try {
      final ok = await launchUrl(
        feedbackUri(
          to: kSupportEmail,
          subject: withDetails ? 'SiteStamp feedback $kAppVersion' : 'SiteStamp support',
          body: body,
        ),
      );
      if (!ok) _toast('No email app found. Write to $kSupportEmail');
    } catch (_) {
      _toast('No email app found. Write to $kSupportEmail');
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: AnimatedBuilder(
            animation: Listenable.merge([widget.settings, widget.entitlements]),
            builder: (ctx, _) {
              final pro = widget.entitlements.isPro;
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Row(
                      children: [
                        const Icon(Icons.language, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: SegmentedButton<String>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(value: 'en', label: Text('English')),
                              ButtonSegment(value: 'hi', label: Text('हिन्दी')),
                            ],
                            selected: {AppLanguage.instance.code},
                            onSelectionChanged: (s) =>
                                widget.settings.setLanguage(s.first),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SwitchListTile(
                    title: const Tx('Show place name on photo'),
                    subtitle: const Tx(
                      'Looks up the street address (needs internet). If it '
                      'fails, the photo is stamped with GPS coordinates instead.',
                    ),
                    value: widget.settings.showAddress,
                    onChanged: (v) => widget.settings.setShowAddress(v),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: SegmentedButton<StampLocationMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: StampLocationMode.addressFirst,
                          label: Tx('Name'),
                        ),
                        ButtonSegment(
                          value: StampLocationMode.both,
                          label: Tx('Name + GPS'),
                        ),
                        ButtonSegment(
                          value: StampLocationMode.coordinatesOnly,
                          label: Tx('GPS only'),
                        ),
                      ],
                      selected: {widget.settings.locationMode},
                      onSelectionChanged: (s) =>
                          widget.settings.setLocationMode(s.first),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Tx('Stamp format'),
                        const SizedBox(height: 8),
                        SegmentedButton<TimeFormat>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: TimeFormat.h24,
                              label: Tx('24-hour'),
                            ),
                            ButtonSegment(
                              value: TimeFormat.h12,
                              label: Tx('12-hour'),
                            ),
                          ],
                          selected: {widget.settings.stampFormat.time},
                          onSelectionChanged: (s) => widget.settings.setStampFormat(
                            widget.settings.stampFormat.copyWith(time: s.first),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<CoordFormat>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: CoordFormat.decimal,
                              label: Tx('Decimal'),
                            ),
                            ButtonSegment(
                              value: CoordFormat.dms,
                              label: Tx('Deg-min-sec'),
                            ),
                          ],
                          selected: {widget.settings.stampFormat.coords},
                          onSelectionChanged: (s) => widget.settings.setStampFormat(
                            widget.settings.stampFormat.copyWith(coords: s.first),
                          ),
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<AltitudeUnit>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: AltitudeUnit.meters,
                              label: Tx('Metres'),
                            ),
                            ButtonSegment(
                              value: AltitudeUnit.feet,
                              label: Tx('Feet'),
                            ),
                          ],
                          selected: {widget.settings.stampFormat.altitude},
                          onSelectionChanged: (s) => widget.settings.setStampFormat(
                            widget.settings.stampFormat.copyWith(altitude: s.first),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Center(
                      child: SizedBox(
                        width: 150,
                        child: StampPreview(
                          lines: _sampleStampLines(pro),
                          style: pro
                              ? widget.settings.stampStyle
                              : const StampStyle(),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (!pro) ...[
                              const Icon(Icons.lock_outline, size: 16),
                              const SizedBox(width: 6),
                            ],
                            Tx(pro
                                ? 'Stamp position, size and theme'
                                : 'Stamp position, size and theme (Pro)'),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<StampPosition>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: StampPosition.bottom,
                              label: Tx('Bottom'),
                            ),
                            ButtonSegment(
                              value: StampPosition.top,
                              label: Tx('Top'),
                            ),
                          ],
                          selected: {widget.settings.stampStyle.position},
                          onSelectionChanged: pro
                              ? (s) => widget.settings.setStampPosition(s.first)
                              : null,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<StampSize>(
                          showSelectedIcon: false,
                          segments: const [
                            ButtonSegment(
                              value: StampSize.small,
                              label: Tx('Small'),
                            ),
                            ButtonSegment(
                              value: StampSize.medium,
                              label: Tx('Medium'),
                            ),
                            ButtonSegment(
                              value: StampSize.large,
                              label: Tx('Large'),
                            ),
                          ],
                          selected: {widget.settings.stampStyle.size},
                          onSelectionChanged: pro
                              ? (s) => widget.settings.setStampSize(s.first)
                              : null,
                        ),
                        const SizedBox(height: 8),
                        SegmentedButton<StampTheme>(
                          showSelectedIcon: false,
                          segments: [
                            for (final t in StampTheme.values)
                              ButtonSegment(value: t, label: Tx(t.label)),
                          ],
                          selected: {widget.settings.stampStyle.theme},
                          onSelectionChanged: pro
                              ? (s) => widget.settings.setStampTheme(s.first)
                              : null,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Tx('Photo size'),
                        const SizedBox(height: 8),
                        SegmentedButton<PhotoSize>(
                          showSelectedIcon: false,
                          segments: [
                            const ButtonSegment(
                              value: PhotoSize.small,
                              label: Tx('Small'),
                            ),
                            const ButtonSegment(
                              value: PhotoSize.standard,
                              label: Tx('Standard'),
                            ),
                            ButtonSegment(
                              value: PhotoSize.large,
                              label: Tx(pro ? 'Large' : 'Large (Pro)'),
                            ),
                          ],
                          selected: {_effectivePhotoSize()},
                          onSelectionChanged: (s) {
                            if (s.first == PhotoSize.large && !pro) {
                              Navigator.of(ctx).pop();
                              _openProScreen();
                            } else {
                              widget.settings.setPhotoSize(s.first);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  ListTile(
                    leading: Icon(
                      pro ? Icons.business_outlined : Icons.lock_outline,
                    ),
                    title: const Tx('Company and job details'),
                    subtitle: Tx(
                      pro
                          ? (widget.settings.companyName.isEmpty &&
                                  widget.settings.reference.isEmpty &&
                                  widget.settings.inspector.isEmpty
                              ? 'Print your company, job no. and inspector on every photo.'
                              : [
                                  widget.settings.companyName,
                                  widget.settings.reference,
                                  widget.settings.inspector,
                                ].where((e) => e.isNotEmpty).join('  |  '))
                          : 'Pro: print your company, job no. and inspector on every photo.',
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      if (pro) {
                        _editStampText();
                      } else {
                        _openProScreen();
                      }
                    },
                  ),
                  SwitchListTile(
                    title: const Tx('Grid lines'),
                    subtitle: const Tx('Rule-of-thirds guide while framing.'),
                    value: widget.settings.showGrid,
                    onChanged: (v) => widget.settings.setShowGrid(v),
                  ),
                  ListTile(
                    leading: Icon(pro ? Icons.verified : Icons.workspace_premium),
                    title: Tx(pro ? 'SiteStamp Pro' : 'Upgrade to SiteStamp Pro'),
                    subtitle: Tx(
                      pro
                          ? 'No ads, no branding, company details, themes, '
                              'projects, Before/After and export.'
                          : 'No ads, no "Made with SiteStamp" line, your '
                              'company details on every photo, themes, '
                              'projects, Before/After images and PDF/CSV export.',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _openProScreen();
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.privacy_tip_outlined),
                    title: const Tx('Privacy policy'),
                    trailing: const Icon(Icons.open_in_new, size: 18),
                    onTap: _openPrivacyPolicy,
                  ),
                  ListTile(
                    leading: const Icon(Icons.rate_review_outlined),
                    title: const Tx('Send feedback'),
                    subtitle: const Tx('Opens your email app with app details filled in.'),
                    onTap: () => _emailSupport(withDetails: true),
                  ),
                  ListTile(
                    leading: const Icon(Icons.mail_outline),
                    title: const Tx('Contact support'),
                    subtitle: const Text(kSupportEmail),
                    onTap: _emailSupport,
                  ),
                  if (kDebugMode)
                    SwitchListTile(
                      title: const Tx('Pro (testing only)'),
                      subtitle: const Tx('Only visible in debug builds.'),
                      value: pro,
                      onChanged: (v) => widget.entitlements.setDebugPro(v),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPreview() {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Tx(_error!, textAlign: TextAlign.center),
        ),
      );
    }
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return const Center(child: CircularProgressIndicator());
    }
    final ps = c.value.previewSize;
    if (ps == null) return CameraPreview(c);
    // previewSize is reported in landscape; we are portrait-locked.
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          width: ps.height,
          height: ps.width,
          child: CameraPreview(c),
        ),
      ),
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0x99000000),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
      ),
    );
  }
}

class _ShutterButton extends StatelessWidget {
  const _ShutterButton({required this.busy, required this.onTap});
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: busy ? null : onTap,
      child: Container(
        width: 76,
        height: 76,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        child: Container(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: busy ? Colors.grey : Colors.white,
          ),
          child: busy
              ? const Padding(
                  padding: EdgeInsets.all(18),
                  child: CircularProgressIndicator(strokeWidth: 3),
                )
              : null,
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1;
    for (var i = 1; i <= 2; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
