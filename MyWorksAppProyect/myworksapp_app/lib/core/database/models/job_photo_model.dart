import 'dart:typed_data';

import '../../utils/bytea_codec.dart';

class JobPhotoModel {
  static const String mediaPhoto = 'foto';
  static const String mediaVideo = 'video';

  final String id;
  final String jobId;
  final String photoPath;
  final String mediaType;
  final DateTime createdAt;
  final Uint8List? webpBytes;

  /// confiable | no_verificada | sospechosa (lo decide el servidor).
  final String? confianza;
  final List<String> motivos;

  /// aceptada | rechazada | null (revisión del admin).
  final String? revision;
  final String? iaResultado;
  final double? iaPuntaje;

  JobPhotoModel({
    required this.id,
    required this.jobId,
    required this.photoPath,
    this.mediaType = mediaPhoto,
    required this.createdAt,
    this.webpBytes,
    this.confianza,
    this.motivos = const [],
    this.revision,
    this.iaResultado,
    this.iaPuntaje,
  });

  bool get isVideo => mediaType == mediaVideo;

  bool get hasRenderablePhoto =>
      !isVideo && webpBytes != null && webpBytes!.isNotEmpty;

  Map<String, dynamic> toMap() {
    final map = <String, dynamic>{
      'id': id,
      'id_trabajo': jobId,
      'ruta_foto': photoPath.isEmpty ? 'evidencia.webp' : photoPath,
      'tipo_medio': mediaType,
      'creado_en': createdAt.toIso8601String(),
    };
    if (webpBytes != null && webpBytes!.isNotEmpty) {
      map['imagen_webp'] = encodeByteaHex(webpBytes!);
    }
    return map;
  }

  factory JobPhotoModel.fromMap(Map<String, dynamic> map) {
    final motivos = map['motivos_confianza'];
    return JobPhotoModel(
      id: map['id'] as String,
      jobId: map['id_trabajo'] as String,
      photoPath: (map['ruta_foto'] as String?) ?? 'evidencia.webp',
      mediaType: (map['tipo_medio'] as String?) ?? mediaPhoto,
      createdAt: DateTime.parse(map['creado_en'] as String),
      webpBytes: decodeBytea(map['imagen_webp']),
      confianza: map['confianza'] as String?,
      motivos: motivos is List
          ? motivos.map((e) => '$e').toList(growable: false)
          : const [],
      revision: map['revision'] as String?,
      iaResultado: map['ia_resultado'] as String?,
      iaPuntaje: (map['ia_puntaje'] as num?)?.toDouble(),
    );
  }
}
