import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:myworksapp/core/utils/external_map_launcher.dart';
import 'package:myworksapp/core/widgets/job_location_map.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  const lat = -41.4693;
  const lng = -72.9424;
  late List<(Uri, LaunchMode)> intentos;
  late Future<bool> Function(Uri, LaunchMode) original;

  setUp(() {
    intentos = [];
    original = ExternalMapLauncher.launcher;
  });
  tearDown(() => ExternalMapLauncher.launcher = original);

  test('Google Maps abre con las coordenadas exactas sin consultar canLaunchUrl',
      () async {
    ExternalMapLauncher.launcher = (url, mode) async {
      intentos.add((url, mode));
      return true;
    };
    final ok = await ExternalMapLauncher.openGoogleMaps(lat, lng);
    expect(ok, isTrue);
    expect(intentos, hasLength(1));
    expect(intentos.first.$1.host, 'www.google.com');
    expect(intentos.first.$1.queryParameters['query'], '$lat,$lng');
    expect(intentos.first.$2, LaunchMode.externalApplication);
  });

  test('Waze sin la app cae al enlace web con las mismas coordenadas', () async {
    ExternalMapLauncher.launcher = (url, mode) async {
      intentos.add((url, mode));
      return url.scheme != 'waze';
    };
    final ok = await ExternalMapLauncher.openWaze(lat, lng);
    expect(ok, isTrue);
    expect(intentos.first.$1.scheme, 'waze');
    expect(intentos.first.$1.queryParameters['ll'], '$lat,$lng');
    expect(intentos[1].$1.host, 'waze.com');
    expect(intentos[1].$1.queryParameters['ll'], '$lat,$lng');
  });

  test('si el lanzamiento lanza excepción pasa al siguiente intento', () async {
    var n = 0;
    ExternalMapLauncher.launcher = (url, mode) async {
      n++;
      if (n < 3) throw Exception('sin actividad');
      return true;
    };
    expect(await ExternalMapLauncher.openWaze(lat, lng), isTrue);
    expect(n, 3);
  });

  test('si nada abre devuelve false', () async {
    ExternalMapLauncher.launcher = (url, mode) async => false;
    expect(await ExternalMapLauncher.openGoogleMaps(lat, lng), isFalse);
  });

  testWidgets('la hoja se cierra y avisa si no se pudo abrir el mapa',
      (t) async {
    ExternalMapLauncher.launcher = (url, mode) async => false;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: FilledButton(
            onPressed: () => ExternalMapLauncher.showNavigationChooser(ctx,
                latitude: lat, longitude: lng),
            child: const Text('navegar'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('navegar'));
    await t.pumpAndSettle();
    await t.tap(find.text('Waze'));
    await t.pumpAndSettle();
    expect(find.text('Abrir ubicación en'), findsNothing);
    expect(find.textContaining('No se pudo abrir el mapa'), findsOneWidget);
  });

  // Gabriel (28-nov): tocar el mapa no abría nada; FlutterMap se quedaba con el
  // toque y solo respondía la franja "Toca para navegar".
  testWidgets('tocar cualquier parte del mapa de vista previa abre el selector',
      (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: Center(
          child: JobLocationMap(latitude: lat, longitude: lng, height: 160),
        ),
      ),
    ));
    await t.pump();
    final arriba = t.getTopLeft(find.byType(FlutterMap)) + const Offset(40, 20);
    await t.tapAt(arriba);
    await t.pumpAndSettle();
    expect(find.text('Abrir ubicación en'), findsOneWidget);
    expect(find.text('Google Maps'), findsOneWidget);
    expect(find.text('Waze'), findsOneWidget);
  });
}
