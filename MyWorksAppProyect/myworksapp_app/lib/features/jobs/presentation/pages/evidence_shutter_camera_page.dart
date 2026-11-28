import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../../core/services/evidence_video_limits.dart';
import '../widgets/evidence_shutter_button.dart';

/// Resultado de la cámara de evidencia (foto o video tomados en la app).
class EvidenceCapture {
  const EvidenceCapture({
    required this.file,
    required this.isVideo,
    this.duration,
  });

  final XFile file;
  final bool isVideo;
  final Duration? duration;
}

/// Qué puede hacer la cámara de evidencia.
enum EvidenceCameraMode {
  /// Toque = foto, mantener = video (comportamiento original).
  photoOrVideo,

  /// Solo foto: un toque la toma.
  photo,

  /// Solo video: un toque empieza y otro toque detiene (máx. 30 s).
  video,
}

/// Vista previa con disparador: toque = foto, mantener = video (hasta 30 s).
///
/// Una presión de menos de [EvidenceVideoLimits.minDuration] siempre termina
/// en foto, también si el dedo se suelta antes de que la grabación arranque.
/// Cerrar o el botón atrás durante la grabación la cancelan sin guardar nada.
///
/// Orientación: solo [CameraController.lockCaptureOrientation] (buffer de
/// captura). No usa [SystemChrome.setPreferredOrientations] — eso muta la
/// Activity global y en algunos dispositivos dejó la app en pantalla negra
/// tras instalar 1.0.16+18.
class EvidenceShutterCameraPage extends StatefulWidget {
  const EvidenceShutterCameraPage({
    super.key,
    this.mode = EvidenceCameraMode.photoOrVideo,
  });

  final EvidenceCameraMode mode;

  @override
  State<EvidenceShutterCameraPage> createState() =>
      _EvidenceShutterCameraPageState();
}

class _EvidenceShutterCameraPageState extends State<EvidenceShutterCameraPage> {
  CameraController? _controller;
  String? _error;
  bool _busy = false;
  bool _recording = false;
  Duration _elapsed = Duration.zero;
  Timer? _ticker;
  Stopwatch? _watch;
  bool _stopping = false;
  bool _starting = false;

  /// El dedo se soltó mientras la grabación todavía estaba arrancando.
  bool _stopRequested = false;

  /// Se pidió cerrar mientras arrancaba o grababa: se descarta el video.
  bool _cancelRequested = false;

  /// En modo solo foto no se pide el micrófono.
  bool get _necesitaAudio => widget.mode != EvidenceCameraMode.photo;

  @override
  void initState() {
    super.initState();
    _abrirCamara();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    final controller = _controller;
    _controller = null;
    // dispose() del plugin es async; no bloqueamos el State.dispose.
    controller?.dispose();
    super.dispose();
  }

  Future<void> _abrirCamara() async {
    try {
      final camara = await Permission.camera.request();
      if (!camara.isGranted) {
        throw StateError('Se necesita el permiso de cámara para la evidencia.');
      }
      if (_necesitaAudio) {
        final microfono = await Permission.microphone.request();
        if (!microfono.isGranted) {
          throw StateError(
            'Se necesita el micrófono para grabar el video de evidencia.',
          );
        }
      }
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        throw StateError('Este dispositivo no tiene una cámara disponible.');
      }
      final back = cameras.firstWhere(
        (item) => item.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: _necesitaAudio,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await controller.initialize();
      // Solo el buffer de captura (no SystemChrome / Activity).
      try {
        await controller.lockCaptureOrientation(DeviceOrientation.portraitUp);
      } catch (_) {
        // Algunos dispositivos no soportan lock; el preview sigue usable.
      }
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Bad state: ', ''));
    }
  }

  String _reloj(Duration value) {
    final total = value.inSeconds;
    final minutes = (total ~/ 60).toString().padLeft(2, '0');
    final seconds = (total % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Future<void> _tomarFoto() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _busy ||
        _recording) {
      return;
    }
    setState(() => _busy = true);
    try {
      final file = await controller.takePicture();
      if (!mounted) return;
      Navigator.of(context).pop(EvidenceCapture(file: file, isVideo: false));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo tomar la foto.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _empezarVideo() async {
    final controller = _controller;
    if (controller == null ||
        !controller.value.isInitialized ||
        _busy ||
        _recording ||
        _stopping) {
      return;
    }
    _starting = true;
    _stopRequested = false;
    _cancelRequested = false;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await controller.startVideoRecording();
      final watch = Stopwatch()..start();
      _watch = watch;
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || !_recording) return;
        final elapsed = watch.elapsed;
        setState(() => _elapsed = elapsed);
        if (elapsed >= EvidenceVideoLimits.maxDuration) {
          _detenerVideo();
        }
      });
      _starting = false;
      if (!mounted) return;
      setState(() {
        _recording = true;
        _elapsed = Duration.zero;
        _busy = false;
      });
      if (_stopRequested || _cancelRequested) {
        // Se soltó o se canceló antes de que la grabación arrancara: no se
        // deja grabando sola.
        await _detenerVideo();
      }
    } catch (e) {
      _starting = false;
      _stopRequested = false;
      final cancelar = _cancelRequested;
      _cancelRequested = false;
      if (!mounted) return;
      if (cancelar) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _busy = false;
        _error = 'No se pudo empezar a grabar.';
      });
    }
  }

  Future<void> _borrarArchivo(XFile file) async {
    try {
      final f = File(file.path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Cerrar (X o atrás): si arranca o graba, detiene y descarta el video.
  Future<void> _cancelar() async {
    if (_starting || _recording || _stopping) {
      _cancelRequested = true;
      if (_recording && !_stopping) await _detenerVideo();
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<void> _detenerVideo() async {
    final controller = _controller;
    if (controller == null || _stopping) return;
    if (!_recording) {
      // Aún arrancando: se detiene apenas empiece (ver _empezarVideo).
      if (_starting) _stopRequested = true;
      return;
    }
    _stopping = true;
    _stopRequested = false;
    _ticker?.cancel();
    final duration = _watch?.elapsed ?? _elapsed;
    _watch?.stop();
    try {
      final file = await controller.stopVideoRecording();
      if (_cancelRequested) {
        _cancelRequested = false;
        // Borrar el temporal no bloquea la UI.
        unawaited(_borrarArchivo(file));
        if (!mounted) return;
        Navigator.of(context).pop();
        return;
      }
      if (!mounted) return;
      if (duration < EvidenceVideoLimits.minDuration &&
          widget.mode == EvidenceCameraMode.video) {
        // Modo solo video: un toque demasiado corto no se convierte en foto.
        unawaited(_borrarArchivo(file));
        if (!mounted) return;
        setState(() {
          _recording = false;
          _elapsed = Duration.zero;
          _error = 'El video es muy corto. Graba al menos 1 segundo.';
        });
        return;
      }
      if (duration < EvidenceVideoLimits.minDuration) {
        // Presión corta = foto: se descarta el video y se toma la foto.
        // Borrar el temporal no bloquea la UI.
        unawaited(_borrarArchivo(file));
        if (!mounted) return;
        setState(() {
          _recording = false;
          _elapsed = Duration.zero;
        });
        _stopping = false;
        await _tomarFoto();
        return;
      }
      Navigator.of(context).pop(
        EvidenceCapture(file: file, isVideo: true, duration: duration),
      );
    } catch (e) {
      if (!mounted) return;
      final cancelar = _cancelRequested;
      _cancelRequested = false;
      if (cancelar) {
        Navigator.of(context).pop();
        return;
      }
      setState(() {
        _recording = false;
        _elapsed = Duration.zero;
        _error = 'No se pudo detener la grabación.';
      });
    } finally {
      _stopping = false;
    }
  }

  String get _pista {
    switch (widget.mode) {
      case EvidenceCameraMode.photo:
        return 'Toca el botón para tomar la foto';
      case EvidenceCameraMode.video:
        return _recording
            ? 'Toca para detener (máx. 30 s)'
            : 'Toca el botón para empezar a grabar';
      case EvidenceCameraMode.photoOrVideo:
        return _recording
            ? 'Suelta para detener (máx. 30 s)'
            : 'Toca para foto · mantén para video';
    }
  }

  Widget _disparador() {
    switch (widget.mode) {
      case EvidenceCameraMode.photo:
        return EvidenceTapButton(
          key: EvidenceTapButton.photoKey,
          label: 'Tomar foto',
          onTap: _tomarFoto,
        );
      case EvidenceCameraMode.video:
        return EvidenceTapButton(
          key: EvidenceTapButton.videoKey,
          label: _recording ? 'Detener grabación' : 'Empezar a grabar',
          recording: _recording,
          red: true,
          onTap: _recording ? _detenerVideo : _empezarVideo,
        );
      case EvidenceCameraMode.photoOrVideo:
        return EvidenceShutterButton(
          onPhoto: _tomarFoto,
          onVideoStart: _empezarVideo,
          onVideoEnd: _detenerVideo,
          isRecording: _recording,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return PopScope(
      canPop: !_starting && !_recording && !_stopping,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancelar();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (controller != null && controller.value.isInitialized)
                // CameraPreview ya ajusta la proporción a la orientación del
                // teléfono; envolverlo en AspectRatio(aspectRatio) lo achataba
                // en una caja apaisada con el teléfono vertical.
                Center(child: CameraPreview(controller))
              else if (_error == null)
                const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              if (_error != null)
                Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 56, 16, 0),
                    child: Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              if (_recording)
                const Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: _RecordingBadge(),
                  ),
                ),
              if (_recording)
                Align(
                  alignment: Alignment.topCenter,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 48),
                    child: Text(
                      _reloj(_elapsed),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontFeatures: [FontFeature.tabularFigures()],
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              Align(
                alignment: Alignment.topLeft,
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white),
                  tooltip: 'Cerrar',
                  onPressed: _cancelar,
                ),
              ),
              // Con clave: al aparecer REC y el reloj arriba, el disparador
              // conserva su estado y suelta el video al levantar el dedo.
              Align(
                key: const ValueKey('evidence-shutter-panel'),
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _pista,
                        style: const TextStyle(color: Colors.white70),
                      ),
                      const SizedBox(height: 12),
                      _disparador(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RecordingBadge extends StatelessWidget {
  const _RecordingBadge();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        color: Color(0xE6E53935),
        borderRadius: BorderRadius.all(Radius.circular(8)),
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.fiber_manual_record, color: Colors.white, size: 14),
            SizedBox(width: 4),
            Text(
              'REC',
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
