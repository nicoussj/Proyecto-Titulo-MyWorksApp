/// Textos de confianza de la evidencia, iguales en app, web y consola.
enum EvidenceTrust { verificada, noVerificada, sospechosa }

EvidenceTrust evidenceTrustFrom(String? confianza) => switch (confianza) {
      'confiable' => EvidenceTrust.verificada,
      'sospechosa' => EvidenceTrust.sospechosa,
      _ => EvidenceTrust.noVerificada,
    };

String evidenceTrustLabel(EvidenceTrust trust) => switch (trust) {
      EvidenceTrust.verificada => 'Verificada',
      EvidenceTrust.noVerificada => 'No verificada',
      EvidenceTrust.sospechosa => 'Sospechosa',
    };

const Map<String, String> _motivos = {
  'marca_ia': 'El archivo trae una marca de contenido generado por IA',
  'detector_ia': 'El detector de IA la clasificó como generada por IA',
  'editada_con_software': 'Fue editada con un programa de edición',
  'sin_datos_de_camara':
      'No trae datos de cámara (captura de pantalla, descarga o imagen generada)',
  'fecha_fuera_de_ventana': 'La fecha de captura no corresponde al trabajo',
  'sin_fecha_de_creacion': 'El video no trae fecha de creación',
  'gps_lejos_del_trabajo': 'El GPS del archivo está lejos del lugar del trabajo',
  'duplicada': 'El mismo archivo o imagen ya se había subido',
  'trabajo_no_activo': 'Se tomó cuando el trabajo no estaba activo',
};

String evidenceReasonLabel(String code) => _motivos[code] ?? code;

/// Motivos que retienen el pago hasta que el admin revise.
bool evidenceReasonsHoldFunds(Iterable<String> motivos) =>
    motivos.contains('marca_ia') || motivos.contains('detector_ia');
