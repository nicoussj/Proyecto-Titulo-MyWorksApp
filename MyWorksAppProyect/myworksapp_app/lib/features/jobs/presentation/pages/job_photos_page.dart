import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/database/models/job_photo_model.dart';
import '../../../../core/database/repositories/job_photo_repository.dart';
import '../../../../core/database/repositories/job_repository.dart';
import '../../../../core/database/supabase_db.dart';
import '../../../../core/design_system/app_spacing.dart';
import '../../../../core/services/evidence_dhash.dart';
import '../../../../core/services/evidence_luma.dart';
import '../../../../core/services/evidence_metadata.dart';
import '../../../../core/services/evidence_trust.dart';
import '../../../../core/services/evidence_storage_path.dart';
import '../../../../core/services/evidence_uploader.dart';
import '../../../../core/services/evidence_video_limits.dart';
import '../../../../core/services/evidence_webp.dart';
import '../../../../core/utils/bytea_codec.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_snackbar.dart';
import '../../../../core/utils/error_handler.dart';
import '../../../../core/widgets/design_system/app_gradient_app_bar.dart';
import '../../../../core/widgets/design_system/empty_state_widget.dart';
import '../../../../core/widgets/evidence_photo_image.dart';
import 'evidence_shutter_camera_page.dart';

/// Misma cifra por defecto que `soporte_radio_evidencia_m` en Postgres.
const double _kRadioEvidenciaMetros = 500;

class JobPhotosPage extends StatefulWidget {
  final String jobId;
  final bool canAddPhotos;

  const JobPhotosPage({
    super.key,
    required this.jobId,
    this.canAddPhotos = true,
  });

  @override
  State<JobPhotosPage> createState() => _JobPhotosPageState();
}

class _JobPhotosPageState extends State<JobPhotosPage> {
  final JobPhotoRepository _photoRepository = JobPhotoRepository();
  final JobRepository _jobRepository = JobRepository();
  final EvidenceUploader _uploader = EvidenceUploader();
  final ImagePicker _imagePicker = ImagePicker();
  List<JobPhotoModel> _photos = [];
  final Map<String, String> _signedUrls = {};
  bool _isLoading = true;
  bool _uploading = false;
  double _uploadFraction = 0;
  String? _uploadError;
  _PendingEvidence? _pendingRetry;

  @override
  void initState() {
    super.initState();
    _loadPhotos();
  }

  Future<void> _loadPhotos() async {
    setState(() => _isLoading = true);
    try {
      final photos = await _photoRepository.getPhotosByJobId(widget.jobId);
      final signed = <String, String>{};
      for (final photo in photos) {
        if (!EvidenceStoragePath.isStoragePath(photo.photoPath)) continue;
        final url = await _uploader.signedUrl(photo.photoPath);
        if (url != null) signed[photo.id] = url;
      }
      if (!mounted) return;
      setState(() {
        _photos = photos;
        _signedUrls
          ..clear()
          ..addAll(signed);
        _isLoading = false;
      });
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _saveEvidence(
    XFile file,
    String mime, {
    _PendingEvidence? retryOf,
    String? mensajeExito,
    bool origenGaleria = true,
  }) async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) {
      throw StateError('Inicia sesión para subir evidencia');
    }
    final length = await file.length();
    final problem =
        EvidenceStoragePath.validate(mime: mime, byteLength: length);
    if (problem != null) {
      throw StateError(problem);
    }
    final fileId = retryOf?.fileId ?? const Uuid().v4();
    final persisted = retryOf?.persisted ?? false;
    setState(() {
      _uploading = true;
      _uploadFraction = persisted ? 1 : 0;
      _uploadError = null;
      _pendingRetry = _PendingEvidence(file, mime, fileId: fileId, persisted: persisted);
    });
    _AnalisisGaleria? analisis;
    try {
      if (!persisted) {
        if (origenGaleria) analisis = await _analizarGaleria(file, mime);
        if (mime.startsWith('video/')) {
          await _uploader.saveFile(
            jobId: widget.jobId,
            userId: userId,
            fileId: fileId,
            filePath: file.path,
            byteLength: length,
            mime: mime,
            origenCaptura: origenGaleria ? 'galeria' : null,
            onProgress: (progress) {
              if (!mounted) return;
              setState(() => _uploadFraction = progress.fraction);
            },
          );
        } else {
          final raw = analisis?.original ?? await file.readAsBytes();
          final webp = await encodeEvidenceWebp(raw);
          analisis?.hashWebp = sha256Hex(webp);
          await _uploader.save(
            jobId: widget.jobId,
            userId: userId,
            fileId: fileId,
            bytes: webp,
            mime: 'image/webp',
            imageWebp: webp,
            origenCaptura: origenGaleria ? 'galeria' : null,
            onProgress: (progress) {
              if (!mounted) return;
              setState(() => _uploadFraction = progress.fraction);
            },
          );
        }
      }
      final resultado = analisis == null
          ? null
          : await _registrarGaleria(fileId, analisis, esVideo: mime.startsWith('video/'));
      if (!mounted) return;
      setState(() => _pendingRetry = null);
      await _loadPhotos();
      if (!mounted) return;
      final sospechosa = resultado?.confianza == 'sospechosa';
      showAppSnackBar(
        context,
        sospechosa
            ? _mensajeSospechosa(resultado!)
            : mensajeExito ??
                (mime.startsWith('video/') ? 'Video agregado' : 'Foto agregada'),
        type: sospechosa
            ? AppSnackBarType.error
            : mensajeExito == null
                ? AppSnackBarType.success
                : AppSnackBarType.warning,
      );
    } catch (e) {
      if (!mounted) return;
      final msg = _mensajeEvidencia(e);
      setState(() => _uploadError = msg);
      showAppSnackBar(context, msg, type: AppSnackBarType.error);
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }


  /// Lee los metadatos del archivo original antes de convertirlo. Nunca lanza.
  Future<_AnalisisGaleria?> _analizarGaleria(XFile file, String mime) async {
    try {
      final original = await file.readAsBytes();
      final esVideo = mime.startsWith('video/');
      return _AnalisisGaleria(
        original: original,
        metadata: analizarMetadatosEvidencia(original),
        hashOriginal: sha256Hex(original),
        luma: esVideo ? null : await _lumaOpcional(original),
      );
    } catch (_) {
      return null;
    }
  }

  /// dHash opcional: si la imagen no se decodifica, igual se analizan los metadatos.
  Future<Uint8List?> _lumaOpcional(Uint8List original) async {
    try {
      return await luma9x8(original);
    } catch (_) {
      return null;
    }
  }

  /// El servidor decide no verificada / sospechosa; luego el detector de IA
  /// (Edge Function) revisa los píxeles. Si algo falla, la evidencia queda
  /// guardada como no verificada.
  Future<_ResultadoGaleria?> _registrarGaleria(
    String fileId,
    _AnalisisGaleria analisis, {
    required bool esVideo,
  }) async {
    _ResultadoGaleria? out;
    try {
      final r = await supabase.rpc('registrar_evidencia_galeria', params: {
        'p_id_foto': fileId,
        'p_id_trabajo': widget.jobId,
        'p_hash_original': analisis.hashOriginal,
        'p_hash_sha256': esVideo ? analisis.hashOriginal : analisis.hashWebp,
        'p_luma': analisis.luma == null ? null : encodeByteaHex(analisis.luma!),
        'p_metadata': analisis.metadata.toJson(),
      });
      out = _ResultadoGaleria.fromRpc(r);
    } catch (e) {
      debugPrint('registrar_evidencia_galeria: $e');
    }
    if (esVideo) return out;
    try {
      final res = await supabase.functions
          .invoke('detectar-ia-evidencia', body: {'id_foto': fileId})
          .timeout(const Duration(seconds: 40));
      final data = res.data;
      if (data is Map && data['ia'] == true) {
        out = _ResultadoGaleria(
          confianza: 'sospechosa',
          motivos: {...?out?.motivos, 'detector_ia'}.toList(),
          retenido: data['retenido'] == true || (out?.retenido ?? false),
        );
      }
    } catch (e) {
      debugPrint('detectar-ia-evidencia: $e');
    }
    return out;
  }

  String _mensajeSospechosa(_ResultadoGaleria r) {
    final motivo = r.motivos.isEmpty ? '' : ': ${evidenceReasonLabel(r.motivos.first)}';
    final extra = r.motivos.length > 1 ? ' (y ${r.motivos.length - 1} más)' : '';
    final pago = r.retenido
        ? '. El pago queda retenido hasta que un administrador la revise.'
        : '.';
    return 'Se subió, pero quedó como sospechosa$motivo$extra$pago';
  }

  /// GPS de la captura; `null` si no hay permiso, no hay señal o tarda mucho.
  /// La falta de GPS nunca bloquea la subida: la evidencia queda no verificada.
  Future<Position?> _gpsOpcional() async {
    try {
      var permiso = await Geolocator.checkPermission();
      if (permiso == LocationPermission.denied) {
        permiso = await Geolocator.requestPermission();
      }
      if (permiso == LocationPermission.denied ||
          permiso == LocationPermission.deniedForever) {
        return null;
      }
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
    } catch (_) {
      return null;
    }
  }

  /// Texto si la captura NO se puede verificar (sin GPS, lejos del trabajo o
  /// trabajo sin coordenadas); `null` si está dentro del radio (mismo umbral
  /// que el RPC). Nunca lanza: solo decide si va por la vía verificada.
  Future<String?> _motivoNoVerificable(Position? gps) async {
    if (gps == null) return 'sin ubicación del teléfono';
    try {
      final job = await _jobRepository.getJobById(widget.jobId);
      final jobLat = job?.latitude;
      final jobLng = job?.longitude;
      if (jobLat == null || jobLng == null) {
        return 'el trabajo no tiene ubicación';
      }
      final dist = Geolocator.distanceBetween(
        gps.latitude,
        gps.longitude,
        jobLat,
        jobLng,
      );
      if (dist <= _kRadioEvidenciaMetros) return null;
      final km = (dist / 1000).toStringAsFixed(1);
      return 'estás a $km km del lugar del trabajo';
    } catch (_) {
      return 'no se pudo comprobar la ubicación';
    }
  }

  /// Sube la captura sin procedencia verificada (mismo camino que la galería).
  Future<void> _guardarSinVerificar(
    XFile file,
    String mime,
    String motivo, {
    _PendingEvidence? retryOf,
  }) async {
    final esVideo = mime.startsWith('video/');
    if (retryOf?.persisted == true) {
      await _marcarNoVerificada(esVideo: esVideo);
      return;
    }
    await _saveEvidence(
      file,
      mime,
      retryOf: retryOf,
      origenGaleria: false,
      mensajeExito: esVideo
          ? 'El video quedó guardado, pero no cuenta como evidencia verificada ($motivo)'
          : 'La foto quedó guardada, pero no cuenta como evidencia verificada ($motivo)',
    );
  }

  /// La fila ya existe: solo se informa que quedó como no verificada.
  Future<void> _marcarNoVerificada({required bool esVideo}) async {
    if (!mounted) return;
    setState(() {
      _pendingRetry = null;
      _uploadError = null;
    });
    await _loadPhotos();
    if (!mounted) return;
    showAppSnackBar(
      context,
      esVideo
          ? 'El video quedó guardado, pero no cuenta como evidencia verificada'
          : 'La foto quedó guardada, pero no cuenta como evidencia verificada',
      type: AppSnackBarType.warning,
    );
  }

  List<String> _motivosRpc(Object? registro) {
    final m = registro is Map ? registro['motivos'] : null;
    return m is List ? m.map((e) => '$e').toList() : const [];
  }

  bool _esErrorFueraDeRadio(Object error) {
    final raw = error is StateError
        ? error.message.toLowerCase()
        : ErrorHandler.userMessageFor(error).toLowerCase();
    return raw.contains('fuera del radio') || raw.contains('gps fuera de radio');
  }

  String _mensajeEvidencia(Object error) => ErrorHandler.userMessage(
        error,
        fallback: 'No se pudo registrar la evidencia. Intenta de nuevo.',
      );

  bool _esErrorEvidenciaNoReintentable(Object error) {
    final raw = error is StateError
        ? error.message.toLowerCase()
        : ErrorHandler.userMessageFor(error).toLowerCase();
    return raw.contains('fuera del radio') ||
        raw.contains('gps fuera de radio') ||
        raw.contains('no se pudo verificar la foto') ||
        raw.contains('el hash no coincide') ||
        raw.contains('hash perceptual') ||
        raw.contains('falta la imagen') ||
        raw.contains('la captura tardó') ||
        raw.contains('fuera de la ventana') ||
        raw.contains('no tiene ubicación') ||
        raw.contains('no tiene coordenadas') ||
        raw.contains('verificación expiró');
  }

  Future<void> _descartarHuerfano({
    required String fileId,
    required String userId,
    required String mime,
  }) async {
    final path = EvidenceStoragePath.objectPath(
      jobId: widget.jobId,
      userId: userId,
      fileId: fileId,
      mime: mime,
    );
    try {
      await _photoRepository.deleteJobPhoto(fileId);
    } catch (_) {}
    try {
      await _uploader.removeStored(path);
    } catch (_) {}
  }

  /// Cámara de la app en el modo pedido (foto o video). La evidencia de cámara
  /// queda como "detalle"; el antes/después ya no se elige.
  Future<void> _capturar(EvidenceCameraMode mode) async {
    const tipo = 'detalle';
    if (kIsWeb) {
      if (!mounted) return;
      showAppSnackBar(
        context,
        'La cámara de evidencia verificada está en la app Android e iOS.',
        type: AppSnackBarType.error,
      );
      return;
    }
    try {
      final capture = await Navigator.of(context).push<EvidenceCapture>(
        MaterialPageRoute(
          builder: (_) => EvidenceShutterCameraPage(mode: mode),
        ),
      );
      if (capture == null) return;
      if (capture.isVideo) {
        await _registrarVideoCaptura(capture, tipo);
      } else {
        await _registrarCaptura(capture.file, tipo);
      }
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, _mensajeEvidencia(e),
          type: AppSnackBarType.error);
    }
  }

  Future<void> _registrarVideoCaptura(
    EvidenceCapture capture,
    String tipo, {
    _PendingEvidence? retryOf,
  }) async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) {
      throw StateError('Inicia sesión para subir evidencia');
    }
    final file = capture.file;
    final mime = _mimeFor(file, video: true);
    final length = await file.length();
    final duration = capture.duration ?? retryOf?.duration ?? Duration.zero;
    final limite = EvidenceVideoLimits.validate(
      byteLength: length,
      duration: duration,
      mime: mime,
    );
    if (limite != null) {
      throw StateError(limite);
    }
    final gps = await _gpsOpcional();
    final noVerificable = await _motivoNoVerificable(gps);
    if (gps == null || noVerificable != null) {
      await _guardarSinVerificar(
        file,
        mime,
        noVerificable ?? 'sin ubicación del teléfono',
        retryOf: retryOf,
      );
      return;
    }
    final fileId = retryOf?.fileId ?? const Uuid().v4();
    final nonce = retryOf?.nonce ??
        await supabase.rpc('pedir_nonce_evidencia', params: {
          'p_id_trabajo': widget.jobId,
        });
    final hash = await sha256OfBytesStream(file.openRead());
    final procedencia = EvidenceVideoProvenance.validate(
      nonce: '$nonce',
      hashSha256: hash,
      byteLength: length,
      duration: duration,
      mime: mime,
      lat: gps.latitude,
      lng: gps.longitude,
    );
    if (procedencia != null) {
      throw StateError(procedencia);
    }
    var persisted = retryOf?.persisted ?? false;
    setState(() {
      _uploading = true;
      _uploadFraction = persisted ? 0.8 : 0;
      _uploadError = null;
      _pendingRetry = _PendingEvidence(
        file,
        mime,
        tipo: tipo,
        verifiedVideo: true,
        duration: duration,
        fileId: fileId,
        nonce: '$nonce',
        persisted: persisted,
      );
    });
    try {
      if (!persisted) {
        await _uploader.saveFile(
          jobId: widget.jobId,
          userId: userId,
          fileId: fileId,
          filePath: file.path,
          byteLength: length,
          mime: mime,
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _uploadFraction = progress.fraction);
          },
        );
        persisted = true;
        if (mounted) {
          setState(() {
            _pendingRetry = _pendingRetry?.copyWith(persisted: true);
          });
        }
      }
      final duracionSeg =
          duration.inSeconds.clamp(1, EvidenceVideoLimits.maxDurationSecondsGrace);
      final registro = await supabase.rpc(
        'registrar_evidencia_video_captura',
        params: {
          'p_id_foto': fileId,
          'p_id_trabajo': widget.jobId,
          'p_nonce': nonce,
          'p_hash_sha256': hash,
          'p_lat': gps.latitude,
          'p_lng': gps.longitude,
          'p_tipo': tipo,
          'p_bytes': length,
          'p_duracion_seg': duracionSeg,
          'p_capturada_en': null,
        },
      );
      if (!mounted) return;
      setState(() => _pendingRetry = null);
      await _loadPhotos();
      if (!mounted) return;
      final confianza = registro is Map ? registro['confianza'] : null;
      showAppSnackBar(
        context,
        confianza == 'confiable'
            ? 'Video registrado con procedencia verificada'
            : 'El video quedó guardado, pero no cuenta como evidencia verificada',
        type: confianza == 'confiable'
            ? AppSnackBarType.success
            : AppSnackBarType.error,
      );
    } catch (e) {
      if (persisted && _esErrorFueraDeRadio(e)) {
        // El servidor midió otra distancia: el archivo ya está subido y queda
        // como no verificado, sin bloquear al usuario.
        await _marcarNoVerificada(esVideo: true);
        return;
      }
      final noReintentable = _esErrorEvidenciaNoReintentable(e);
      if (persisted && noReintentable) {
        await _descartarHuerfano(fileId: fileId, userId: userId, mime: mime);
        persisted = false;
      }
      if (!mounted) return;
      final msg = _mensajeEvidencia(e);
      setState(() {
        _uploadError = msg;
        _pendingRetry = noReintentable
            ? null
            : _PendingEvidence(
                file,
                mime,
                tipo: tipo,
                verifiedVideo: true,
                duration: duration,
                fileId: fileId,
                nonce: '$nonce',
                persisted: persisted,
              );
      });
      showAppSnackBar(context, msg, type: AppSnackBarType.error);
      await _loadPhotos();
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _registrarCaptura(
    XFile file,
    String tipo, {
    _PendingEvidence? retryOf,
  }) async {
    final userId = supabase.auth.currentUser?.id;
    if (userId == null) {
      throw StateError('Inicia sesión para subir evidencia');
    }
    final gps = await _gpsOpcional();
    final noVerificable = await _motivoNoVerificable(gps);
    if (gps == null || noVerificable != null) {
      await _guardarSinVerificar(
        file,
        _mimeFor(file, video: false),
        noVerificable ?? 'sin ubicación del teléfono',
        retryOf: retryOf,
      );
      return;
    }
    final original = await file.readAsBytes();
    final fileId = retryOf?.fileId ?? const Uuid().v4();
    final nonce = retryOf?.nonce ??
        await supabase.rpc('pedir_nonce_evidencia', params: {
          'p_id_trabajo': widget.jobId,
        });
    final webp = await encodeEvidenceWebp(original);
    final hashOriginal = sha256Hex(original);
    final hashWebp = sha256Hex(webp);
    final luma = await luma9x8(original);
    final perceptual = dhashDesdeLuma(luma);
    var persisted = retryOf?.persisted ?? false;
    setState(() {
      _uploading = true;
      _uploadFraction = persisted ? 0.8 : 0;
      _uploadError = null;
      _pendingRetry = _PendingEvidence(
        file,
        'image/webp',
        tipo: tipo,
        fileId: fileId,
        nonce: '$nonce',
        persisted: persisted,
      );
    });
    try {
      if (!persisted) {
        await _uploader.save(
          jobId: widget.jobId,
          userId: userId,
          fileId: fileId,
          bytes: webp,
          mime: 'image/webp',
          imageWebp: webp,
          onProgress: (progress) {
            if (!mounted) return;
            setState(() => _uploadFraction = progress.fraction);
          },
        );
        persisted = true;
        if (mounted) {
          setState(() {
            _pendingRetry = _pendingRetry?.copyWith(persisted: true);
          });
        }
      }
      final registro = await supabase.rpc('registrar_evidencia_captura', params: {
        'p_id_foto': fileId,
        'p_id_trabajo': widget.jobId,
        'p_nonce': nonce,
        'p_hash_sha256': hashWebp,
        'p_hash_original': hashOriginal,
        'p_luma': encodeByteaHex(luma),
        'p_lat': gps.latitude,
        'p_lng': gps.longitude,
        'p_tipo': tipo,
        'p_capturada_en': null,
        'p_hash_perceptual': perceptual,
      });
      if (!mounted) return;
      setState(() => _pendingRetry = null);
      await _loadPhotos();
      if (!mounted) return;
      final confianza = registro is Map ? registro['confianza'] : null;
      showAppSnackBar(
        context,
        confianza == 'confiable'
            ? 'Foto registrada con procedencia verificada'
            : _motivosRpc(registro).contains('trabajo_no_activo')
                ? 'La foto quedó guardada, pero no cuenta como verificada: el trabajo no está activo'
                : 'La foto quedó guardada, pero no cuenta como evidencia verificada',
        type: confianza == 'confiable'
            ? AppSnackBarType.success
            : AppSnackBarType.error,
      );
    } catch (e) {
      if (persisted && _esErrorFueraDeRadio(e)) {
        await _marcarNoVerificada(esVideo: false);
        return;
      }
      final noReintentable = _esErrorEvidenciaNoReintentable(e);
      // Negocio (GPS/hash): borra huérfano. Red/RPC transitorio: conserva fila y reusa fileId.
      if (persisted && noReintentable) {
        await _descartarHuerfano(
          fileId: fileId,
          userId: userId,
          mime: 'image/webp',
        );
        persisted = false;
      }
      if (!mounted) return;
      final msg = _mensajeEvidencia(e);
      setState(() {
        _uploadError = msg;
        _pendingRetry = noReintentable
            ? null
            : _PendingEvidence(
                file,
                'image/webp',
                tipo: tipo,
                fileId: fileId,
                nonce: '$nonce',
                persisted: persisted,
              );
      });
      showAppSnackBar(context, msg, type: AppSnackBarType.error);
      await _loadPhotos();
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  String _mimeFor(XFile file, {required bool video}) {
    final fromPicker = file.mimeType;
    if (fromPicker != null && fromPicker.isNotEmpty) return fromPicker;
    final lower = file.path.toLowerCase();
    if (video) return EvidenceStoragePath.videoMimeForPath(file.path);
    if (lower.endsWith('.mp4')) return 'video/mp4';
    if (lower.endsWith('.mov')) return 'video/quicktime';
    if (lower.endsWith('.webm')) return 'video/webm';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    return 'image/jpeg';
  }

  Future<void> _pickPhoto(ImageSource source) async {
    try {
      final XFile? image = await _imagePicker.pickImage(
        source: source,
        // Sin recomprimir: el análisis necesita el archivo original (EXIF/XMP/C2PA).
      );
      if (image == null) return;
      await _saveEvidence(image, _mimeFor(image, video: false));
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, _mensajeEvidencia(e),
          type: AppSnackBarType.error);
    }
  }

  Future<void> _pickVideo() async {
    try {
      final XFile? video = await _imagePicker.pickVideo(
        source: ImageSource.gallery,
        maxDuration: const Duration(minutes: 3),
      );
      if (video == null) return;
      await _saveEvidence(video, _mimeFor(video, video: true));
    } catch (e) {
      if (!mounted) return;
      showAppSnackBar(context, _mensajeEvidencia(e),
          type: AppSnackBarType.error);
    }
  }

  void _showAddEvidenceSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera),
              title: const Text('Tomar foto'),
              subtitle: const Text(
                'Con la cámara. Queda verificada si estás en el lugar.',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _capturar(EvidenceCameraMode.photo);
              },
            ),
            ListTile(
              leading: const Icon(Icons.videocam),
              title: const Text('Grabar video'),
              subtitle: const Text(
                'Con la cámara, hasta 30 s. Queda verificado si estás en el lugar.',
              ),
              onTap: () {
                Navigator.pop(ctx);
                _capturar(EvidenceCameraMode.video);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library),
              title: const Text('Subir imagen de la galería'),
              subtitle: const Text('Queda como no verificada'),
              onTap: () {
                Navigator.pop(ctx);
                _pickPhoto(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.video_library),
              title: const Text('Subir video de la galería'),
              subtitle: const Text('Queda como no verificado'),
              onTap: () {
                Navigator.pop(ctx);
                _pickVideo();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deletePhoto(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar evidencia'),
        content:
            const Text('¿Estás seguro de que quieres eliminar este archivo?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.error),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final photo = _photos.cast<JobPhotoModel?>().firstWhere(
            (item) => item?.id == id,
            orElse: () => null,
          );
      try {
        await _photoRepository.deleteJobPhoto(id);
      } catch (e) {
        if (!mounted) return;
        showAppSnackBar(
          context,
          ErrorHandler.userMessage(e, fallback: 'No se pudo eliminar la evidencia'),
          type: AppSnackBarType.error,
        );
        return;
      }
      if (photo != null && EvidenceStoragePath.isStoragePath(photo.photoPath)) {
        try {
          await _uploader.removeStored(photo.photoPath);
        } catch (_) {}
      }
      await _loadPhotos();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppGradientAppBar(
        title: const Text('Evidencia del trabajo'),
        actions: [
          if (widget.canAddPhotos)
            IconButton(
              icon: const Icon(Icons.add_a_photo),
              onPressed: _showAddEvidenceSheet,
              tooltip: 'Agregar evidencia',
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                if (_uploading || _uploadError != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LinearProgressIndicator(
                          value: _uploading ? _uploadFraction : 0,
                        ),
                        if (_uploadError != null) ...[
                          const SizedBox(height: 8),
                          Text(_uploadError!,
                              style: const TextStyle(color: AppColors.error)),
                          if (_pendingRetry != null)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton(
                                onPressed: _uploading
                                    ? null
                                    : () {
                                        final pending = _pendingRetry!;
                                        if (pending.tipo != null &&
                                            pending.verifiedVideo) {
                                          _registrarVideoCaptura(
                                            EvidenceCapture(
                                              file: pending.file,
                                              isVideo: true,
                                              duration: pending.duration,
                                            ),
                                            pending.tipo!,
                                            retryOf: pending,
                                          );
                                        } else if (pending.tipo != null) {
                                          _registrarCaptura(
                                            pending.file,
                                            pending.tipo!,
                                            retryOf: pending,
                                          );
                                        } else {
                                          _saveEvidence(
                                            pending.file,
                                            pending.mime,
                                            retryOf: pending,
                                          );
                                        }
                                      },
                                child: const Text('Reintentar'),
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                Expanded(
                  child: _photos.isEmpty
                      ? const EmptyStateWidget(
                          icon: Icons.photo_library,
                          title: 'Sin evidencia',
                          message:
                              'Toma la foto o el video con la cámara de la app para que quede verificado. La galería queda como no verificada, o como sospechosa si trae señales de IA o edición.',
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(AppSpacing.lg),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                          itemCount: _photos.length,
                          itemBuilder: (context, index) {
                            final photo = _photos[index];
                            return GestureDetector(
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (context) => _EvidenceViewer(
                                      photo: photo,
                                      signedUrl: _signedUrls[photo.id],
                                      onDelete: widget.canAddPhotos
                                          ? () => _deletePhoto(photo.id)
                                          : null,
                                    ),
                                  ),
                                );
                              },
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (photo.isVideo)
                                    const ColoredBox(
                                      color: AppColors.grayDark,
                                      child: Center(
                                        child: Icon(
                                          Icons.play_circle_fill,
                                          color: Colors.white,
                                          size: 48,
                                        ),
                                      ),
                                    )
                                  else if (photo.hasRenderablePhoto)
                                    EvidencePhotoImage(photo: photo)
                                  else
                                    _EvidenceThumb(
                                      path: photo.photoPath,
                                      signedUrl: _signedUrls[photo.id],
                                    ),
                                  if (photo.isVideo)
                                    Positioned(
                                      left: 6,
                                      bottom: 6,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black54,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.videocam,
                                                color: Colors.white, size: 14),
                                            SizedBox(width: 4),
                                            Text(
                                              'Video',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 11,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  Positioned(
                                    left: 4,
                                    top: 4,
                                    child: EvidenceTrustBadge(photo: photo),
                                  ),
                                  if (widget.canAddPhotos)
                                    Positioned(
                                      top: 4,
                                      right: 4,
                                      child: IconButton(
                                        tooltip: 'Eliminar',
                                        icon: const Icon(Icons.delete,
                                            color: AppColors.error),
                                        onPressed: () => _deletePhoto(photo.id),
                                        iconSize: 20,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
    );
  }
}

class _AnalisisGaleria {
  _AnalisisGaleria({
    required this.original,
    required this.metadata,
    required this.hashOriginal,
    this.luma,
  });
  final Uint8List original;
  final EvidenceMetadata metadata;
  final String hashOriginal;
  final Uint8List? luma;
  String? hashWebp;
}

class _ResultadoGaleria {
  const _ResultadoGaleria({
    required this.confianza,
    this.motivos = const [],
    this.retenido = false,
  });
  final String confianza;
  final List<String> motivos;
  final bool retenido;

  static _ResultadoGaleria? fromRpc(Object? r) {
    if (r is! Map) return null;
    final m = r['motivos'];
    return _ResultadoGaleria(
      confianza: '${r['confianza'] ?? 'no_verificada'}',
      motivos: m is List ? m.map((e) => '$e').toList() : const [],
      retenido: r['retenido'] == true,
    );
  }
}

/// Etiqueta Verificada / No verificada / Sospechosa sobre la miniatura.
class EvidenceTrustBadge extends StatelessWidget {
  const EvidenceTrustBadge({super.key, required this.photo});
  final JobPhotoModel photo;

  @override
  Widget build(BuildContext context) {
    final trust = evidenceTrustFrom(photo.confianza);
    final (color, icon) = switch (trust) {
      EvidenceTrust.verificada => (AppColors.success, Icons.verified),
      EvidenceTrust.sospechosa => (AppColors.error, Icons.warning_amber_rounded),
      EvidenceTrust.noVerificada => (Colors.black54, Icons.help_outline),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white, size: 12),
          const SizedBox(width: 3),
          Text(
            evidenceTrustLabel(trust),
            style: const TextStyle(color: Colors.white, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

/// Detalle de la confianza en el visor: motivos y si el pago está retenido.
class EvidenceTrustPanel extends StatelessWidget {
  const EvidenceTrustPanel({super.key, required this.photo});
  final JobPhotoModel photo;

  @override
  Widget build(BuildContext context) {
    final trust = evidenceTrustFrom(photo.confianza);
    final texto = switch (trust) {
      EvidenceTrust.verificada =>
        'Tomada con la cámara de la app, en el lugar y con el trabajo activo.',
      EvidenceTrust.noVerificada => photo.motivos.isEmpty
          ? 'Subida desde la galería o sin ubicación: no se puede comprobar dónde ni cuándo se tomó.'
          : 'No cuenta como verificada.',
      EvidenceTrust.sospechosa => photo.revision == 'aceptada'
          ? 'Un administrador la revisó y la aceptó.'
          : photo.revision == 'rechazada'
              ? 'Un administrador la revisó y la rechazó.'
              : 'En revisión por un administrador.',
    };
    final retiene = trust == EvidenceTrust.sospechosa &&
        photo.revision != 'aceptada' &&
        evidenceReasonsHoldFunds(photo.motivos);
    return Container(
      width: double.infinity,
      color: Colors.black87,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: [
            EvidenceTrustBadge(photo: photo),
            const SizedBox(width: 8),
            Expanded(
              child: Text(texto,
                  style: const TextStyle(color: Colors.white, fontSize: 12)),
            ),
          ]),
          for (final m in photo.motivos)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('• ${evidenceReasonLabel(m)}',
                  style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ),
          if (photo.iaPuntaje != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Detector de IA: ${(photo.iaPuntaje! * 100).round()} % de probabilidad de IA',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
          if (retiene)
            const Padding(
              padding: EdgeInsets.only(top: 6),
              child: Text(
                'El pago de este trabajo queda retenido hasta la revisión.',
                style: TextStyle(color: AppColors.warning, fontSize: 12),
              ),
            ),
        ],
      ),
    );
  }
}

class _PendingEvidence {
  const _PendingEvidence(
    this.file,
    this.mime, {
    this.tipo,
    this.verifiedVideo = false,
    this.duration,
    this.fileId,
    this.nonce,
    this.persisted = false,
  });
  final XFile file;
  final String mime;
  final String? tipo;
  final bool verifiedVideo;
  final Duration? duration;
  /// Mismo id en Reintentar → no crea otra fila/objeto.
  final String? fileId;
  final String? nonce;
  /// true si Storage+INSERT ya corrieron; el reintento solo reintenta la RPC.
  final bool persisted;

  _PendingEvidence copyWith({
    bool? persisted,
    String? fileId,
    String? nonce,
  }) {
    return _PendingEvidence(
      file,
      mime,
      tipo: tipo,
      verifiedVideo: verifiedVideo,
      duration: duration,
      fileId: fileId ?? this.fileId,
      nonce: nonce ?? this.nonce,
      persisted: persisted ?? this.persisted,
    );
  }
}

class _EvidenceThumb extends StatelessWidget {
  const _EvidenceThumb({required this.path, this.signedUrl});

  final String path;
  final String? signedUrl;

  @override
  Widget build(BuildContext context) {
    if (signedUrl != null) {
      return Image.network(
        signedUrl!,
        fit: BoxFit.cover,
        loadingBuilder: (context, child, loadingProgress) {
          if (loadingProgress == null) return child;
          return const ColoredBox(
            color: AppColors.grayDark,
            child: Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.brandOrange,
              ),
            ),
          );
        },
        errorBuilder: (context, error, stackTrace) => const ColoredBox(
          color: AppColors.grayDark,
          child: Icon(Icons.broken_image, color: Colors.white),
        ),
      );
    }
    if (!kIsWeb && !EvidenceStoragePath.isStoragePath(path)) {
      try {
        final file = File(path);
        if (file.existsSync()) {
          return Image.file(file, fit: BoxFit.cover);
        }
      } catch (_) {
        // Fall through to placeholder
      }
    }
    return const ColoredBox(
      color: AppColors.grayDark,
      child: Icon(Icons.broken_image, color: Colors.white),
    );
  }
}

class _EvidenceViewer extends StatefulWidget {
  final JobPhotoModel photo;
  final String? signedUrl;
  final VoidCallback? onDelete;

  const _EvidenceViewer({
    required this.photo,
    this.signedUrl,
    this.onDelete,
  });

  @override
  State<_EvidenceViewer> createState() => _EvidenceViewerState();
}

class _EvidenceViewerState extends State<_EvidenceViewer> {
  VideoPlayerController? _video;

  @override
  void initState() {
    super.initState();
    final url = widget.signedUrl;
    if (widget.photo.isVideo && url != null) {
      final controller = VideoPlayerController.networkUrl(Uri.parse(url));
      _video = controller;
      controller.initialize().then((_) {
        if (!mounted) return;
        setState(() {});
        controller.play();
      }).catchError((_) {
        if (!mounted) return;
        setState(() => _video = null);
      });
    }
  }

  @override
  void dispose() {
    _video?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: Text(widget.photo.isVideo ? 'Video' : 'Foto'),
        actions: [
          if (widget.onDelete != null)
            IconButton(
              tooltip: 'Eliminar',
              icon: const Icon(Icons.delete, color: AppColors.error),
              onPressed: () {
                // Cerrar primero el visor: si se hace después, el pop cierra
                // el diálogo de confirmación recién abierto.
                Navigator.pop(context);
                widget.onDelete!();
              },
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(child: EvidenceTrustPanel(photo: widget.photo)),
      body: Center(
        child: widget.photo.isVideo
            ? (_video != null && _video!.value.isInitialized
                ? AspectRatio(
                    aspectRatio: _video!.value.aspectRatio,
                    child: VideoPlayer(_video!),
                  )
                : const Icon(Icons.videocam, color: Colors.white, size: 72))
            : widget.photo.hasRenderablePhoto
                ? InteractiveViewer(
                    child: EvidencePhotoImage(
                      photo: widget.photo,
                      fit: BoxFit.contain,
                    ),
                  )
                : _EvidenceThumb(
                    path: widget.photo.photoPath,
                    signedUrl: widget.signedUrl,
                  ),
      ),
    );
  }
}
