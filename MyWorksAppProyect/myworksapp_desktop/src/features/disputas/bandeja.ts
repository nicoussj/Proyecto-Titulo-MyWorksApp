export type FilaBandeja = {
  prioridad?: string | null;
  asignado_a?: string | null;
  vence_en?: string | null;
};

const PESO: Record<string, number> = { alta: 0, media: 1, baja: 2 };

export function ordenarDisputas<T extends FilaBandeja>(filas: T[]): T[] {
  return [...filas].sort((a, b) => {
    const pesoA = PESO[a.prioridad ?? ''] ?? 3;
    const pesoB = PESO[b.prioridad ?? ''] ?? 3;
    if (pesoA !== pesoB) return pesoA - pesoB;
    return String(a.vence_en ?? '9999').localeCompare(String(b.vence_en ?? '9999'));
  });
}

export function filtrarDisputas<T extends FilaBandeja>(
  filas: T[],
  filtro: string,
  miId: string | null,
): T[] {
  if (filtro === 'todas') return filas;
  if (filtro === 'sin_asignar') return filas.filter((fila) => !fila.asignado_a);
  if (filtro === 'mias') return filas.filter((fila) => fila.asignado_a === miId);
  return filas.filter((fila) => fila.prioridad === filtro);
}

export function textoProcedencia(foto: {
  confianza?: string | null;
  tipo_evidencia?: string | null;
  distancia_metros?: number | null;
  duplicado?: boolean | null;
  origen_captura?: string | null;
  motivos_confianza?: string[] | null;
}): string {
  const confianza = foto.confianza === 'confiable'
    ? 'Verificada'
    : foto.confianza === 'sospechosa'
      ? `Sospechosa (${(foto.motivos_confianza ?? []).map(textoMotivo).join(', ') || 'sin motivo'})`
      : 'No verificada';
  const distancia = foto.distancia_metros == null
    ? 'sin GPS'
    : `${Math.round(Number(foto.distancia_metros))} m del trabajo`;
  const duplicado = foto.duplicado ? 'Duplicada' : 'Sin duplicado';
  const tipo = foto.tipo_evidencia || 'sin tipo';
  const origen = foto.origen_captura || 'origen desconocido';
  return `${confianza} · ${tipo} · ${origen} · ${distancia} · ${duplicado}`;
}

export const MOTIVOS_EVIDENCIA: Record<string, string> = {
  marca_ia: 'marca de IA en el archivo',
  detector_ia: 'detector de IA',
  editada_con_software: 'editada con software',
  sin_datos_de_camara: 'sin datos de cámara',
  fecha_fuera_de_ventana: 'fecha fuera del trabajo',
  sin_fecha_de_creacion: 'video sin fecha',
  gps_lejos_del_trabajo: 'GPS lejos del trabajo',
  duplicada: 'archivo repetido',
  trabajo_no_activo: 'trabajo no activo',
};

export function textoMotivo(codigo: string): string {
  return MOTIVOS_EVIDENCIA[codigo] ?? codigo;
}

/** La IA (marca o detector) retiene el pago hasta la revisión del admin. */
export function motivosRetienen(motivos: string[] | null | undefined): boolean {
  return (motivos ?? []).some((m) => m === 'marca_ia' || m === 'detector_ia');
}

/** Texto corto del detector para la ficha. */
export function textoDetector(fila: { ia_resultado?: string | null; ia_puntaje?: number | null }): string {
  switch (fila.ia_resultado) {
    case 'artificial':
    case 'real': {
      const pct = fila.ia_puntaje == null ? '—' : `${Math.round(Number(fila.ia_puntaje) * 100)} %`;
      return `Detector de IA: ${fila.ia_resultado === 'artificial' ? 'posible IA' : 'parece real'} (${pct} IA)`;
    }
    case 'sin_configurar':
      return 'Detector de IA: sin configurar (falta HF_TOKEN)';
    case 'error':
      return 'Detector de IA: no respondió';
    case 'no_aplica':
      return 'Detector de IA: no aplica (video o cámara)';
    default:
      return 'Detector de IA: sin resultado';
  }
}

