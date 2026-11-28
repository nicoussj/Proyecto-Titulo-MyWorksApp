/** Etiqueta de confianza de la evidencia (igual que en la app y la consola). */
const MOTIVOS: Record<string, string> = {
  marca_ia: 'trae una marca de contenido generado por IA',
  detector_ia: 'el detector de IA la clasificó como generada por IA',
  editada_con_software: 'fue editada con un programa de edición',
  sin_datos_de_camara: 'no trae datos de cámara',
  fecha_fuera_de_ventana: 'la fecha no corresponde al trabajo',
  sin_fecha_de_creacion: 'el video no trae fecha de creación',
  gps_lejos_del_trabajo: 'el GPS del archivo está lejos del trabajo',
  duplicada: 'el archivo ya se había subido',
  trabajo_no_activo: 'se tomó con el trabajo inactivo',
};

export function etiquetaConfianza(confianza: string | null, motivos: string[] = []): string {
  if (confianza === 'confiable') return 'Verificada';
  if (confianza === 'sospechosa') {
    const texto = motivos.map((m) => MOTIVOS[m] ?? m).join('; ');
    return texto ? `Sospechosa: ${texto}` : 'Sospechosa';
  }
  return 'No verificada';
}
