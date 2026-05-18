import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../services/camera_with_gps.dart';
import '../services/orientation_service.dart';
import '../services/photo_processor.dart';
import '../widgets/bottom_bar.dart';
import '../widgets/error_ui.dart';
import '../widgets/gps_banner.dart';
import '../widgets/preview_box.dart';
import '../widgets/top_bar.dart';
import '../widgets/zoom_presets.dart';

class CameraPreviewPage extends StatefulWidget {
  const CameraPreviewPage({
    super.key,
    required this.cameras,
    this.allowGallery = true,
  });

  final List<CameraDescription> cameras;
  final bool allowGallery;

  @override
  State<CameraPreviewPage> createState() => _CameraPreviewPageState();
}

class _CameraPreviewPageState extends State<CameraPreviewPage>
    with WidgetsBindingObserver {
  late CameraController _ctl;
  int _camIdx = 0;
  bool _ready = false;
  bool _busy = false;
  bool _flash = false;

  static const DeviceOrientation _fixedOri = DeviceOrientation.portraitUp;
  bool _fourThree = false;

  bool _gpsOn = false;
  LocationPermission? _gpsPerm;
  Timer? _gpsT;
  Position? _warmPos;
  StreamSubscription<Position>? _posSub;

  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _curZoom = 1.0;
  double _baseZoom = 1.0;

  DeviceOrientation _deviceOri = DeviceOrientation.portraitUp;
  StreamSubscription<DeviceOrientation>? _oriSub;

  String? _err;

  DeviceOrientation get _curOri => _deviceOri;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);

    _pickBackCam();
    _checkGps();
    _initCam();
    _gpsT = Timer.periodic(const Duration(seconds: 3), (_) => _checkGps());
    unawaited(_startGpsWarmup());

    final oriService = OrientationService();
    oriService.start();
    _oriSub = oriService.stream.listen((ori) {
      // iOS preview rotates with the device, Android preview stays portrait —
      // so only iOS needs setState to trigger a rebuild.
      if (Platform.isIOS) {
        if (mounted) setState(() => _deviceOri = ori);
      } else {
        _deviceOri = ori;
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) async {
    if (!mounted) return;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
        if (_ready) {
          setState(() => _ready = false);
          try {
            await _ctl.dispose();
          } catch (_) {}
        }
        break;
      case AppLifecycleState.resumed:
        await _initCam();
        break;
      default:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _gpsT?.cancel();
    _oriSub?.cancel();
    _posSub?.cancel();
    try {
      _ctl.dispose();
    } catch (_) {}
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    super.dispose();
  }

  /// Pre-fetch a position so the shutter doesn't block on a fresh GPS fix.
  Future<void> _startGpsWarmup() async {
    try {
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) _warmPos = last;
    } catch (_) {}

    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.always &&
          perm != LocationPermission.whileInUse) {
        return;
      }
      _posSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen(
        (p) => _warmPos = p,
        onError: (_) {},
      );
    } catch (_) {}
  }

  Future<void> _checkGps() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    final perm = await Geolocator.checkPermission();
    if (!mounted) return;
    setState(() {
      _gpsOn = enabled;
      _gpsPerm = perm;
    });
  }

  bool get _canGps =>
      _gpsOn &&
      (_gpsPerm == LocationPermission.always ||
          _gpsPerm == LocationPermission.whileInUse);

  String? _gpsMsg() {
    if (!_gpsOn) return 'GPS is disabled…';
    if (_gpsPerm == LocationPermission.denied) return 'GPS permission denied…';
    if (_gpsPerm == LocationPermission.deniedForever) {
      return 'GPS permission permanently denied…';
    }
    return null;
  }

  void _pickBackCam() {
    final idx = widget.cameras.indexWhere(
      (c) => c.lensDirection == CameraLensDirection.back,
    );
    _camIdx = idx >= 0 ? idx : 0;
  }

  Future<void> _initCam() async {
    setState(() {
      _err = null;
      _ready = false;
    });
    try {
      _ctl = CameraController(
        widget.cameras[_camIdx],
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await _ctl.initialize();

      try {
        await _ctl.unlockCaptureOrientation();
      } catch (_) {}

      if (_flash) {
        try {
          await _ctl.setFlashMode(FlashMode.torch);
        } catch (_) {
          _flash = false;
        }
      }

      try {
        _minZoom = await _ctl.getMinZoomLevel();
        _maxZoom = await _ctl.getMaxZoomLevel();
        _curZoom = 1.0.clamp(_minZoom, _maxZoom).toDouble();
        await _ctl.setZoomLevel(_curZoom);
      } catch (_) {
        _minZoom = 1.0;
        _maxZoom = 1.0;
        _curZoom = 1.0;
      }

      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _err = 'Failed to initialise camera: $e';
        _ready = false;
      });
    }
  }

  Future<void> _shoot() async {
    if (_busy || !_ready) return;
    setState(() => _busy = true);
    try {
      final shot = await _ctl.takePicture();

      final path = await PhotoProcessor.process(
        shot: shot,
        fourThree: _fourThree,
        orientation: _curOri,
      );

      await _handleGps(path);

      // Pop before disposing — controller dispose takes hundreds of ms and
      // would otherwise add to perceived shutter latency. The widget's
      // own dispose() will still call _ctl.dispose() defensively.
      if (mounted) {
        setState(() => _ready = false);
        Navigator.pop(context, path);
      }
      unawaited(_ctl.dispose().catchError((_) {}));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Capture error: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _handleGps(String path) async {
    if (!_gpsOn) {
      await CameraWithGps.removeGps(path: path);
      return;
    }
    if (!_canGps) return;

    // Without this fallback chain a shutter press can hang for tens of seconds
    // in airplane mode / on a cold GPS fix. Try the warmed cache first, then
    // last-known, then a bounded getCurrentPosition.
    Position? pos = _warmPos;
    if (pos == null) {
      try {
        pos = await Geolocator.getLastKnownPosition();
      } catch (_) {}
    }
    if (pos == null) {
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 2),
          ),
        );
      } catch (_) {}
    }

    if (pos != null && (pos.latitude != 0.0 || pos.longitude != 0.0)) {
      await CameraWithGps.addGps(
          path: path, latitude: pos.latitude, longitude: pos.longitude);
    } else {
      await CameraWithGps.removeGps(path: path);
    }
  }

  Future<void> _switchCam() async {
    if (!_ready) return;
    final cur = widget.cameras[_camIdx];
    final next = widget.cameras.firstWhere(
      (c) => c.lensDirection != cur.lensDirection,
      orElse: () => cur,
    );
    if (next == cur) return;
    setState(() => _ready = false);
    try {
      await _ctl.dispose();
    } catch (_) {}
    _camIdx = widget.cameras.indexOf(next);
    await _initCam();
  }

  Future<void> _toggleFlash() async {
    if (!_ready) return;
    try {
      final m = _flash ? FlashMode.off : FlashMode.torch;
      await _ctl.setFlashMode(m);
      setState(() => _flash = !_flash);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Flash not available on this camera')));
      }
    }
  }

  Future<void> _pickGallery() async {
    try {
      final imgPath = await CameraWithGps.pickFromGallery();
      if (imgPath == null) return;
      Future.delayed(const Duration(milliseconds: 300), () {
        if (context.mounted) Navigator.pop(context, imgPath);
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Gallery error: $e')));
      }
    }
  }

  void _toggleRatio() => setState(() => _fourThree = !_fourThree);

  void _onScaleStart(ScaleStartDetails _) {
    _baseZoom = _curZoom;
  }

  Future<void> _onScaleUpdate(ScaleUpdateDetails d) async {
    if (!_ready || _maxZoom <= _minZoom) return;
    final z = (_baseZoom * d.scale).clamp(_minZoom, _maxZoom);
    if ((z - _curZoom).abs() < 0.01) return;
    try {
      await _ctl.setZoomLevel(z);
      if (mounted) setState(() => _curZoom = z);
    } catch (_) {}
  }

  Future<void> _setZoom(double z) async {
    if (!_ready) return;
    final clamped = z.clamp(_minZoom, _maxZoom).toDouble();
    try {
      await _ctl.setZoomLevel(clamped);
      if (mounted) setState(() => _curZoom = clamped);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final gps = _gpsMsg();
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          if (_err != null)
            ErrorUi(msg: _err!, retry: _initCam)
          else if (_ready)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onScaleStart: _onScaleStart,
              onScaleUpdate: _onScaleUpdate,
              child: PreviewBox(
                controller: _ctl,
                fourThree: _fourThree,
                orientation: _curOri,
              ),
            )
          else
            const Center(child: CircularProgressIndicator()),
          if (gps != null && _ready && _err == null) GpsBanner(message: gps),
          if (_ready && _err == null) ...[
            SafeArea(
              top: true,
              child: TopBar(
                orientation: _fixedOri,
                flash: _flash,
                fourThree: _fourThree,
                onClose: () => Navigator.pop(context),
                onToggleFlash: _toggleFlash,
                onToggleRatio: _toggleRatio,
              ),
            ),
            SafeArea(
              bottom: true,
              minimum: const EdgeInsets.only(bottom: 8),
              child: BottomBar(
                orientation: _fixedOri,
                busy: _busy,
                onShoot: () => unawaited(_shoot()),
                onGallery: () => unawaited(_pickGallery()),
                onSwitchCam: () => unawaited(_switchCam()),
                allowGallery: widget.allowGallery,
                above: ZoomPresets(
                  current: _curZoom,
                  min: _minZoom,
                  max: _maxZoom,
                  onSelect: (z) => unawaited(_setZoom(z)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
