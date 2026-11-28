import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:myworksapp/core/services/evidence_metadata.dart';

Uint8List _f(String name) =>
    File('test/fixtures/evidencia/$name').readAsBytesSync();

void main() {
  group('analizador de metadatos de evidencia', () {
    test('foto con EXIF de cámara: marca, modelo, fecha con zona y GPS', () {
      final m = analizarMetadatosEvidencia(_f('camara.jpg'));
      expect(m.formato, 'jpeg');
      expect(m.tieneExif, isTrue);
      expect(m.marca, 'Google');
      expect(m.modelo, 'Pixel 8');
      expect(m.fechaCaptura, DateTime.utc(2026, 11, 28, 17, 3, 5));
      expect(m.lat, closeTo(-41.46, 0.001));
      expect(m.lng, closeTo(-72.93, 0.001));
      expect(m.marcasIa, isEmpty);
      expect(m.editores, isEmpty);
      expect(m.motivosLocales, isEmpty);
      final json = m.toJson();
      expect(json['camara'], {'marca': 'Google', 'modelo': 'Pixel 8'});
      expect(json['gps'], isNotNull);
    });

    test('foto sin EXIF: sin datos de cámara', () {
      final m = analizarMetadatosEvidencia(_f('sin_exif.jpg'));
      expect(m.tieneExif, isFalse);
      expect(m.metadatosLegibles, isTrue);
      expect(m.motivosLocales, ['sin_datos_de_camara']);
    });

    test('XMP con DigitalSourceType trainedAlgorithmicMedia: marca de IA', () {
      final m = analizarMetadatosEvidencia(_f('ia_xmp.jpg'));
      expect(m.marcasIa, isNotEmpty);
      expect(m.marcasIa.first, contains('IPTC'));
      expect(m.motivosLocales, containsAll(['marca_ia', 'sin_datos_de_camara']));
    });

    test('Software de edición (Photoshop)', () {
      final m = analizarMetadatosEvidencia(_f('photoshop.jpg'));
      expect(m.marca, 'Canon');
      expect(m.software, contains('Photoshop'));
      expect(m.editores, ['Adobe Photoshop']);
      expect(m.marcasIa, isEmpty);
      expect(m.motivosLocales, ['editada_con_software']);
    });

    test('C2PA / JUMBF con acción de IA', () {
      final m = analizarMetadatosEvidencia(_f('c2pa_ia.jpg'));
      expect(m.c2pa, isTrue);
      expect(m.marcasIa, containsAll([
        'IPTC DigitalSourceType: generado/compuesto con IA',
        'OpenAI',
      ]));
    });

    test('PNG con parámetros de Stable Diffusion', () {
      final m = analizarMetadatosEvidencia(_f('sd.png'));
      expect(m.formato, 'png');
      expect(m.marcasIa, contains('Parámetros de generación (Stable Diffusion)'));
    });

    test('video MP4: fecha de creación del contenedor', () {
      final m = analizarMetadatosEvidencia(_f('video_fecha.mp4'));
      expect(m.esVideo, isTrue);
      expect(m.fechaCaptura, DateTime.utc(2026, 11, 28, 17, 3, 5));
      expect(m.editores, isEmpty);
      expect(m.motivosLocales, isEmpty);
    });

    test('video re-codificado con FFmpeg y sin fecha', () {
      final m = analizarMetadatosEvidencia(_f('video_lavf.mp4'));
      expect(m.esVideo, isTrue);
      expect(m.editores, ['FFmpeg (re-codificado)']);
      expect(m.motivosLocales, contains('editada_con_software'));
    });

    test('bytes basura o vacíos no lanzan', () {
      expect(analizarMetadatosEvidencia(Uint8List(0)).metadatosLegibles, isFalse);
      final roto = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF, 1, 2]);
      expect(() => analizarMetadatosEvidencia(roto), returnsNormally);
    });

    test('fecha EXIF sin zona usa la hora local del teléfono', () {
      final f = parseFechaExif('2026:11:28 10:00:00');
      expect(f, DateTime(2026, 11, 28, 10).toUtc());
      expect(parseFechaExif('0000:00:00 00:00:00'), isNull);
      expect(parseFechaExif('2026:11:28 10:00:00', '+02:00'),
          DateTime.utc(2026, 11, 28, 8));
    });
  });
}
