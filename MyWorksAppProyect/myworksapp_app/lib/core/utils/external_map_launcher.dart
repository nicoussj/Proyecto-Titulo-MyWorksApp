import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import 'platform_support.dart';

/// Abre la ubicación en apps de navegación externas (Google Maps, Waze, Apple Maps).
///
/// No se usa `canLaunchUrl` como condición: en Android 11+ devuelve `false`
/// si el manifiesto no declara `<queries>` y la acción quedaba en silencio.
/// Se intenta abrir directo y, si no hay app que lo resuelva, se cae al
/// navegador con la misma coordenada.
class ExternalMapLauncher {
  ExternalMapLauncher._();

  /// Punto de reemplazo para pruebas. Devuelve `true` si se abrió.
  @visibleForTesting
  static Future<bool> Function(Uri url, LaunchMode mode) launcher =
      (url, mode) => launchUrl(url, mode: mode);

  static Uri googleMapsUri(double latitude, double longitude) => Uri.parse(
        'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude',
      );

  static Uri wazeAppUri(double latitude, double longitude) =>
      Uri.parse('waze://?ll=$latitude,$longitude&navigate=yes');

  static Uri wazeWebUri(double latitude, double longitude) =>
      Uri.parse('https://waze.com/ul?ll=$latitude,$longitude&navigate=yes');

  static Uri appleMapsUri(double latitude, double longitude) =>
      Uri.parse('https://maps.apple.com/?daddr=$latitude,$longitude');

  static Future<void> showNavigationChooser(
    BuildContext context, {
    required double latitude,
    required double longitude,
  }) async {
    if (!context.mounted) return;
    // El mensajero se toma antes de abrir/cerrar la hoja para poder avisar
    // aunque el contexto de la hoja ya no exista.
    final messenger = ScaffoldMessenger.maybeOf(context);

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Abrir ubicación en',
                  style: Theme.of(sheetContext).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const SizedBox(height: 8),
                ListTile(
                  leading: const Icon(Icons.map_outlined),
                  title: const Text('Google Maps'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _avisarSiFalla(
                      messenger,
                      openGoogleMaps(latitude, longitude),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.navigation_outlined),
                  title: const Text('Waze'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _avisarSiFalla(
                      messenger,
                      openWaze(latitude, longitude),
                    );
                  },
                ),
                if (AppPlatform.isIOS)
                  ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: const Text('Apple Maps'),
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _avisarSiFalla(
                        messenger,
                        openAppleMaps(latitude, longitude),
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Future<void> _avisarSiFalla(
    ScaffoldMessengerState? messenger,
    Future<bool> abierto,
  ) async {
    final ok = await abierto;
    if (ok || messenger == null || !messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: const Text(
          'No se pudo abrir el mapa. Revisa que tengas un navegador o la app instalada.',
        ),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Google Maps con las coordenadas exactas. Sin la app, abre el navegador.
  static Future<bool> openGoogleMaps(double latitude, double longitude) =>
      _openFirst([
        (googleMapsUri(latitude, longitude), LaunchMode.externalApplication),
        (googleMapsUri(latitude, longitude), LaunchMode.platformDefault),
        (googleMapsUri(latitude, longitude), LaunchMode.inAppBrowserView),
      ]);

  /// Waze con las coordenadas exactas. Sin la app, abre waze.com en el navegador.
  static Future<bool> openWaze(double latitude, double longitude) =>
      _openFirst([
        (wazeAppUri(latitude, longitude), LaunchMode.externalApplication),
        (wazeWebUri(latitude, longitude), LaunchMode.externalApplication),
        (wazeWebUri(latitude, longitude), LaunchMode.platformDefault),
        (wazeWebUri(latitude, longitude), LaunchMode.inAppBrowserView),
      ]);

  static Future<bool> openAppleMaps(double latitude, double longitude) =>
      _openFirst([
        (appleMapsUri(latitude, longitude), LaunchMode.externalApplication),
        (appleMapsUri(latitude, longitude), LaunchMode.platformDefault),
      ]);

  /// Prueba cada intento en orden; una excepción o `false` pasa al siguiente.
  static Future<bool> _openFirst(List<(Uri, LaunchMode)> attempts) async {
    for (final (url, mode) in attempts) {
      try {
        if (await launcher(url, mode)) return true;
      } catch (e) {
        debugPrint('ExternalMapLauncher: no se abrió $url ($mode): $e');
      }
    }
    return false;
  }
}
