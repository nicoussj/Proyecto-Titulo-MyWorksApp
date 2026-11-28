import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:myworksapp/core/services/evidence_storage_path.dart';
import 'package:myworksapp/features/jobs/presentation/pages/evidence_shutter_camera_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myworksapp/features/jobs/presentation/pages/job_photos_page.dart';

import 'support/fake_plugins.dart';
import 'support/fake_supabase.dart';
import 'support/model_samples.dart';
import 'support/widget_harness.dart';

const _job = 'job-fotos-1';

List<Map<String, dynamic>> _fotos() => [
      {
        'id': 'f1',
        'id_trabajo': _job,
        'ruta_foto': '$_job/$fakeUserId/f1.webp',
        'tipo_medio': 'foto',
        'creado_en': '2026-11-20T10:00:00Z',
      },
      {
        'id': 'f2',
        'id_trabajo': _job,
        'ruta_foto': '$_job/$fakeUserId/f2.mp4',
        'tipo_medio': 'video',
        'creado_en': '2026-11-20T11:00:00Z',
      },
      {
        'id': 'f3',
        'id_trabajo': _job,
        'ruta_foto': 'local/legado.jpg',
        'tipo_medio': 'foto',
        'creado_en': '2026-11-20T12:00:00Z',
      },
    ];

/// Trabajo con coordenadas; el GPS falso de las pruebas está en Puerto Montt.
Map<String, dynamic> _trabajoEn(double lat, double lng) => {
      ...sampleJobModel,
      'id': _job,
      'latitud': lat,
      'longitud': lng,
    };

Future<void> _step(WidgetTester t, [int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 250));
  }
}

Future<void> _abrirHoja(WidgetTester t) async {
  final add = find.byTooltip('Agregar evidencia');
  if (add.evaluate().isEmpty) return;
  await t.tap(add);
  await _step(t, 3);
}

Future<void> _elegir(WidgetTester t, String texto) async {
  await _abrirHoja(t);
  final f = find.text(texto);
  if (f.evaluate().isEmpty) return;
  await t.tap(f.first);
  await _step(t, 8);
}

void main() {
  testWidgets('galería: foto y video se suben y aparecen', (t) async {
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      setup: (b) => b.tables['fotos_trabajo'] = [],
      script: (t) async {
        await _elegir(t, 'Subir imagen de la galería');
        await _elegir(t, 'Subir video de la galería');
        fakePickerReturnsImage = false;
        await _elegir(t, 'Subir imagen de la galería');
        await _elegir(t, 'Subir video de la galería');
      },
    );
  });

  testWidgets('subida falla y se reintenta', (t) async {
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      setup: (b) {
        b.tables['fotos_trabajo'] = [];
        b.failing.add('storage');
      },
      script: (t) async {
        await _elegir(t, 'Subir imagen de la galería');
        final retry = find.text('Reintentar');
        if (retry.evaluate().isNotEmpty) {
          await t.tap(retry.first);
          await _step(t, 8);
        }
        await _elegir(t, 'Subir video de la galería');
        if (retry.evaluate().isNotEmpty) {
          await t.tap(retry.first);
          await _step(t, 8);
        }
      },
    );
  });

  // PNG real de 1x1: la luma de la foto verificada necesita decodificarla.
  const png =
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
  String archivo(String nombre, List<int> bytes) {
    final d = Directory('${Directory.systemTemp.path}/mwa_test_captura')
      ..createSync(recursive: true);
    return (File('${d.path}/$nombre')..writeAsBytesSync(bytes)).path;
  }

  Future<void> capturar(WidgetTester t, String op, EvidenceCapture? c) async {
    await _elegir(t, op);
    final nav = t.state<NavigatorState>(find.byType(Navigator).first);
    if (nav.canPop()) nav.pop(c);
    await _step(t, 10);
  }

  for (final falla in [false, true]) {
    testWidgets('cámara de evidencia: foto y video verificados (falla=$falla)',
        (t) async {
      await smokeWidget(
        t,
        () => const JobPhotosPage(jobId: _job),
        interact: false,
        setup: (b) {
          b.tables['fotos_trabajo'] = [];
          b.tables['trabajos'] = [_trabajoEn(-41.4693, -72.9424)];
          if (falla) b.failing.add('storage');
        },
        script: (t) async {
          final foto = XFile(archivo('cap.png', base64Decode(png)));
          final video = XFile(archivo('cap.mp4', List<int>.filled(4096, 7)));
          await capturar(t, 'Tomar foto', null);
          await capturar(t, 'Tomar foto',
              EvidenceCapture(file: foto, isVideo: false));
          await capturar(
              t,
              'Grabar video',
              EvidenceCapture(
                  file: video,
                  isVideo: true,
                  duration: const Duration(seconds: 5)));
          await capturar(
              t,
              'Tomar foto',
              EvidenceCapture(
                  file: video,
                  isVideo: true,
                  duration: const Duration(milliseconds: 100)));
          final retry = find.text('Reintentar');
          if (retry.evaluate().isNotEmpty) {
            await t.tap(retry.first);
            await _step(t, 10);
          }
          await capturar(t, 'Tomar foto',
              EvidenceCapture(file: foto, isVideo: false));
          if (retry.evaluate().isNotEmpty) {
            await t.tap(retry.first);
            await _step(t, 10);
          }
        },
      );
    });
  }

  // B4/B5: el video de galería se declaraba siempre video/mp4 (un .mov quedaba
  // como .mp4 y un .3gp se subía mal etiquetado) y el origen quedaba
  // 'desconocido' en vez de 'galeria'.
  testWidgets(
      'galería: el tipo del video sale de su extensión y el origen es galería',
      (t) async {
    final dir = Directory('${Directory.systemTemp.path}/mwa_test_galeria')
      ..createSync(recursive: true);
    final mov = File('${dir.path}/clip.mov')
      ..writeAsBytesSync(List<int>.filled(4096, 3));
    final tresgp = File('${dir.path}/clip.3gp')
      ..writeAsBytesSync(List<int>.filled(4096, 3));
    addTearDown(() => fakePickerVideoPath = null);
    var fin = false;
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      setup: (b) => b.tables['fotos_trabajo'] = [],
      script: (t) async {
        final b = FakeBackend.instance;
        fakePickerVideoPath = mov.path;
        await _elegir(t, 'Subir video de la galería');
        await _step(t, 8);
        final subidas = b
            .calls('/storage/v1/object/evidencias/')
            .where((r) => r.method == 'POST')
            .map((r) => r.url.path)
            .toList();
        expect(subidas.length, 1);
        expect(subidas.single, endsWith('.mov'));
        final filas = b
            .calls('/rest/v1/fotos_trabajo')
            .where((r) => r.method == 'POST')
            .map((r) => r.json)
            .toList();
        expect(filas.length, 1);
        final fila = (filas.single is List ? filas.single.first : filas.single)
            as Map<String, dynamic>;
        expect(fila['tipo_medio'], 'video');
        expect(fila['origen_captura'], 'galeria');
        expect(fila['ruta_foto'], endsWith('.mov'));

        b.requests.clear();
        fakePickerVideoPath = tresgp.path;
        await _elegir(t, 'Subir video de la galería');
        expect(
          b
              .calls('/storage/v1/object/evidencias/')
              .where((r) => r.method == 'POST'),
          isEmpty,
        );
        expect(
          b.calls('/rest/v1/fotos_trabajo').where((r) => r.method == 'POST'),
          isEmpty,
        );
        // El .3gp se declara video/3gpp y validate lo rechaza con aviso.
        expect(
          EvidenceStoragePath.validate(
            mime: EvidenceStoragePath.videoMimeForPath(tresgp.path),
            byteLength: 4096,
          ),
          contains('Solo se aceptan'),
        );

        b.requests.clear();
        fakePickerVideoPath = null;
        await _elegir(t, 'Subir imagen de la galería');
        // Lectura de metadatos + dHash antes de subir: más vueltas de reloj.
        await _step(t, 8);
        final foto = b
            .calls('/rest/v1/fotos_trabajo')
            .where((r) => r.method == 'POST')
            .map((r) => r.json)
            .toList();
        expect(foto.length, 1);
        final filaFoto = (foto.single is List ? foto.single.first : foto.single)
            as Map<String, dynamic>;
        expect(filaFoto['tipo_medio'], 'foto');
        expect(filaFoto['origen_captura'], 'galeria');
        fin = true;
      },
    );
    // smokeWidget guarda los fallos del guion en vez de lanzarlos.
    expect(fin, isTrue,
        reason: lastSmokeErrors.map((e) => '$e'.split('\n').first).join(' | '));
  });

  testWidgets('la hoja ofrece exactamente 4 opciones de evidencia', (t) async {
    var fin = false;
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      setup: (b) => b.tables['fotos_trabajo'] = [],
      script: (t) async {
        await _abrirHoja(t);
        for (final op in [
          'Tomar foto',
          'Grabar video',
          'Subir imagen de la galería',
          'Subir video de la galería',
        ]) {
          expect(find.text(op), findsOneWidget, reason: op);
        }
        expect(find.textContaining('antes'), findsNothing);
        expect(find.textContaining('después'), findsNothing);
        expect(find.text('Detalle del trabajo'), findsNothing);
        fin = true;
      },
    );
    expect(fin, isTrue,
        reason: lastSmokeErrors.map((e) => '$e'.split('\n').first).join(' | '));
  });

  // Gabriel (28-nov): "fuera del radio de evidencia (20.0 km)" bloqueaba la
  // subida. Ahora la evidencia se sube igual y queda como no verificada.
  for (final lejos in [true, false]) {
    testWidgets(
        'cámara ${lejos ? 'lejos del trabajo' : 'sin coordenadas del trabajo'}: '
        'foto y video se suben como no verificados', (t) async {
      var fin = false;
      await smokeWidget(
        t,
        () => const JobPhotosPage(jobId: _job),
        interact: false,
        setup: (b) {
          b.tables['fotos_trabajo'] = [];
          b.tables['trabajos'] = [
            if (lejos) _trabajoEn(-33.4489, -70.6693) else {...sampleJobModel, 'id': _job, 'latitud': null, 'longitud': null},
          ];
        },
        script: (t) async {
          final b = FakeBackend.instance;
          final foto = XFile(archivo('lejos.png', base64Decode(png)));
          final video = XFile(archivo('lejos.mp4', List<int>.filled(4096, 7)));
          await capturar(t, 'Tomar foto',
              EvidenceCapture(file: foto, isVideo: false));
          await capturar(
              t,
              'Grabar video',
              EvidenceCapture(
                  file: video,
                  isVideo: true,
                  duration: const Duration(seconds: 5)));
          expect(find.textContaining('fuera del radio'), findsNothing);
          final filas = [
            for (final r in b
                .calls('/rest/v1/fotos_trabajo')
                .where((r) => r.method == 'POST'))
              (r.json is List ? r.json.first : r.json) as Map<String, dynamic>,
          ];
          expect(filas.map((f) => f['tipo_medio']).toList(), ['foto', 'video']);
          // Nunca pasa por la vía verificada (sin nonce ni RPC de captura).
          expect(b.calls('pedir_nonce_evidencia'), isEmpty);
          expect(b.calls('registrar_evidencia_captura'), isEmpty);
          expect(b.calls('registrar_evidencia_video_captura'), isEmpty);
          fin = true;
        },
      );
      expect(fin, isTrue,
          reason:
              lastSmokeErrors.map((e) => '$e'.split('\n').first).join(' | '));
    });
  }

  // Regresión B4: el botón Eliminar del visor abre la confirmación y, al
  // confirmar, borra la evidencia (antes el pop cerraba el diálogo).
  for (final confirmar in [false, true]) {
    testWidgets('visor: eliminar evidencia (confirmar=$confirmar)', (t) async {
      late FakeBackend b;
      await smokeWidget(
        t,
        () => const JobPhotosPage(jobId: _job),
        interact: false,
        setup: (backend) {
          b = backend;
          b.tables['fotos_trabajo'] = _fotos();
        },
        script: (t) async {
          await _step(t, 4);
          final grid = find.descendant(
            of: find.byType(GridView),
            matching: find.byType(GestureDetector),
          );
          expect(grid, findsWidgets);
          await t.tap(grid.first, warnIfMissed: false);
          await _step(t, 4);
          await t.tap(find.byTooltip('Eliminar').last);
          await _step(t, 3);
          expect(find.text('Eliminar evidencia'), findsOneWidget);
          await t.tap(find.text(confirmar ? 'Eliminar' : 'Cancelar').last);
          await _step(t, 6);
          expect(find.text('Eliminar evidencia'), findsNothing);
        },
      );
      final ids = [for (final r in b.tables['fotos_trabajo']!) r['id']];
      expect(ids.length, confirmar ? 2 : 3);
    });
  }

  testWidgets('etiquetas: verificada, no verificada y sospechosa con motivo y retención',
      (t) async {
    var fin = false;
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      setup: (b) => b.tables['fotos_trabajo'] = [
        {..._fotos()[0], 'confianza': 'confiable'},
        {..._fotos()[1], 'confianza': 'no_verificada'},
        {
          ..._fotos()[2],
          'confianza': 'sospechosa',
          'motivos_confianza': ['marca_ia', 'sin_datos_de_camara'],
          'ia_puntaje': 0.93,
        },
      ],
      script: (t) async {
        await _step(t, 4);
        expect(find.text('Verificada'), findsOneWidget);
        expect(find.text('No verificada'), findsOneWidget);
        expect(find.text('Sospechosa'), findsOneWidget);
        await t.tap(find.text('Sospechosa'), warnIfMissed: false);
        await _step(t, 4);
        expect(
          find.text('• El archivo trae una marca de contenido generado por IA'),
          findsOneWidget,
        );
        expect(find.textContaining('93 %'), findsOneWidget);
        expect(find.textContaining('queda retenido'), findsOneWidget);
        fin = true;
      },
    );
    expect(fin, isTrue,
        reason: lastSmokeErrors.map((e) => '$e'.split('\n').first).join(' | '));
  });

  testWidgets('galería: el servidor la marca sospechosa y se avisa la retención',
      (t) async {
    var fin = false;
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      setup: (b) {
        b.tables['fotos_trabajo'] = [];
        b.rpc('registrar_evidencia_galeria', {
          'confianza': 'sospechosa',
          'motivos': ['marca_ia'],
          'retenido': true,
        });
      },
      script: (t) async {
        final b = FakeBackend.instance;
        await _elegir(t, 'Subir imagen de la galería');
        await _step(t, 8);
        final llamadas = b.calls('/rest/v1/rpc/registrar_evidencia_galeria').toList();
        expect(llamadas, hasLength(1));
        final body = llamadas.single.json as Map<String, dynamic>;
        expect(body['p_metadata'], isA<Map<String, dynamic>>());
        expect(body['p_hash_original'], matches(RegExp(r'^[0-9a-f]{64}$')));
        expect(b.calls('/functions/v1/detectar-ia-evidencia'), isNotEmpty);
        expect(find.textContaining('quedó como sospechosa'), findsOneWidget);
        expect(find.textContaining('El pago queda retenido'), findsOneWidget);
        fin = true;
      },
    );
    expect(fin, isTrue,
        reason: lastSmokeErrors.map((e) => '$e'.split('\n').first).join(' | '));
  });
  testWidgets('solo lectura y carga con error', (t) async {
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job, canAddPhotos: false),
      interact: false,
      setup: (b) => b.failing.add('fotos_trabajo'),
    );
  });

  testWidgets('sin sesión: la subida avisa', (t) async {
    await smokeWidget(
      t,
      () => const JobPhotosPage(jobId: _job),
      interact: false,
      signedIn: false,
      script: (t) => _elegir(t, 'Subir imagen de la galería'),
    );
  });
}
