const CLP = new Intl.NumberFormat('es-CL', {
  style: 'currency',
  currency: 'CLP',
  maximumFractionDigits: 0,
});

export function formatClp(value: number | null | undefined): string {
  if (value == null || Number.isNaN(value)) return '—';
  return CLP.format(Math.round(value));
}

const DATE_TIME = new Intl.DateTimeFormat('es-CL', {
  timeZone: 'America/Santiago',
  dateStyle: 'short',
  timeStyle: 'short',
});

export function formatDateTime(value: string | null | undefined): string {
  if (!value) return '—';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '—';
  return `${DATE_TIME.format(date)} CLT`;
}

const LABELS: Record<string, string> = {
  pendiente: 'Pendiente',
  respondido: 'Respondido',
  autorizado: 'Autorizado',
  retenido: 'Retenido',
  liberado: 'Liberado',
  reembolsado: 'Reembolsado',
  anulado: 'Anulado',
  fallido: 'Fallido',
  pagado_por_confirmar: 'Pagado por confirmar',
  ninguno: 'Sin pago',
  'sin pago': 'Sin pago',
  abierta: 'Abierta',
  abierto: 'Abierto',
  en_revision: 'En revisión',
  requiere_humano: 'Requiere una persona',
  reembolso_pendiente: 'Reembolso pendiente',
  resuelta: 'Resuelta',
  resuelto: 'Resuelto',
  verificado: 'Verificado',
  rechazado: 'Rechazado',
  activo: 'Activo',
  suspendido: 'Suspendido',
  bloqueado: 'Bloqueado',
  eliminado: 'Eliminado',
  usuario: 'Cliente',
  trabajador: 'Profesional',
  administrador: 'Administración',
  soporte: 'Soporte',
  qa: 'QA',
  principal: 'Pago principal',
  orden_cambio: 'Orden de cambio',
  vigente: 'Visible',
  excluida: 'Oculta',
  nuevo: 'Nuevo',
  reconocido: 'Revisado',
  ignorado: 'Ignorado',
  descartado: 'Descartado',
  revisado: 'Revisado',
  aceptado: 'Aceptado',
  en_camino: 'En camino',
  en_curso: 'En curso',
  completado: 'Completado',
  cancelado: 'Cancelado',
  expirado: 'Expirado',
  no_asistio: 'No asistió',
  esperando_pago: 'Esperando pago',
  esperando_cotizaciones: 'Esperando cotizaciones',
  cotizacion_seleccionada: 'Cotización elegida',
  esperando_aprobacion_cliente: 'Esperando conformidad',
  pausado_orden_cambio: 'Pausado por orden de cambio',
  reembolsar: 'Devolver el pago',
  liberar: 'Liberar al profesional',
  manual: 'Transferencia manual',
  khipu: 'Khipu',
  fintoc: 'Fintoc',
  alta: 'Alta',
  media: 'Media',
  baja: 'Baja',
  ok: 'Bien',
  aviso: 'Aviso',
  fallo: 'Fallo',
  rls: 'Reglas de acceso',
  advisors: 'Funciones internas',
  funciones_sin_auth: 'Procesos sin sesión',
  fuerza_bruta: 'Intentos de acceso',
  salud: 'Salud del servicio',
  cors: 'Orígenes',
  totp: 'Aplicación de códigos',
  verified: 'Verificado',
  unverified: 'Sin verificar',
  phone: 'Teléfono',
  login: 'Inicio de sesión',
  login_failed: 'Intento de acceso fallido',
  user_login_failed: 'Intento de acceso fallido',
  login_fallido: 'Intento de acceso fallido',
  mfa_fallido: 'Segundo factor fallido',
  token_refreshed: 'Sesión renovada',
  logout: 'Cierre de sesión',
  user_signedup: 'Alta de cuenta',
  user_signed_up: 'Alta de cuenta',
  job_accepted: 'Pedido aceptado',
  job_rejected: 'Pedido rechazado',
  job_cancelled: 'Pedido cancelado',
  job_cancelado: 'Pedido cancelado',
  job_completed: 'Pedido completado',
  job_completion_approved: 'Conformidad aprobada',
  job_completion_review: 'Pendiente de conformidad',
  job_en_camino: 'Profesional en camino',
  job_en_curso: 'Pedido en curso',
  job_rescheduled: 'Pedido reprogramado',
  new_job: 'Pedido nuevo',
  new_job_quote: 'Nueva cotización',
  new_message: 'Mensaje nuevo',
  worker_unavailable: 'Profesional no disponible',
  dispute_opened: 'Disputa abierta',
  evidencia_ia: 'Evidencia en revisión',
  trabajo: 'Pedido',
  admin_report_reviewed: 'Reporte revisado',
  admin_report_resolved: 'Reporte resuelto',
  admin_report_dismissed: 'Reporte descartado',
  admin_dispute_review: 'Disputa en revisión',
  admin_dispute_resolved: 'Disputa resuelta',
  local_push: 'Aviso local',
  pagos_retenidos_viejos: 'Pagos retenidos antiguos',
  logins_fallidos: 'Intentos de acceso fallidos',
  errores_app: 'Errores de la app',
  disputas_nuevas: 'Disputas nuevas',
  altas: 'Altas recientes',
  abuso_reportes: 'Reportes de abuso',
  reportes_usuario: 'Reportes por persona',
  banco_antes_retiro: 'Espera tras cambiar la cuenta bancaria',
  cuentas_misma_huella: 'Cuentas en el mismo dispositivo',
  disputas_serie: 'Disputas de la misma persona',
  rafaga_resenas: 'Ráfaga de reseñas',
  admin_requiere_aal2: 'Exigir segundo factor a la administración',
  demo_modo: 'Modo de demostración',
  defensa_automatica: 'Defensa automática',
  defensa_bloqueo: 'Bloqueo de acceso',
  defensa_pausar_pagos: 'Pausa de pagos',
  defensa_pausar_registros: 'Pausa de registros',
  defensa_solo_lectura: 'Solo lectura',
  respaldo_funcion_url: 'Dirección del respaldo',
  soporte_monto_max_auto: 'Monto máximo de resolución automática',
  soporte_plazo_apelacion_horas: 'Plazo de apelación (horas)',
  soporte_plazo_disputa_horas: 'Plazo para abrir una disputa (horas)',
  soporte_plazo_silencio_horas: 'Plazo de silencio en soporte (horas)',
  soporte_radio_evidencia_m: 'Radio de evidencia (metros)',
  soporte_reembolso_intentos_max: 'Intentos máximos de reembolso',
  soporte_reincidencia_max: 'Reincidencias máximas',
  soporte_umbral_detector_ia: 'Umbral del detector de evidencia',
  soporte_ventana_galeria_horas: 'Ventana de la galería (horas)',
  soporte_ventana_nonce_minutos: 'Ventana de seguridad de la evidencia (minutos)',
  activar_defensa: 'Activar defensa',
  aprobar_verificacion: 'Aprobar verificación',
  asignar_disputa: 'Asignar disputa',
  aviso_masivo: 'Aviso masivo',
  bloquear_cuenta: 'Bloquear cuenta',
  bloquear_ip: 'Bloquear IP',
  cambiar_rol: 'Cambiar rol',
  cerrar_sesion: 'Cerrar sesión',
  consultar_rut: 'Consultar RUT',
  crear_respaldo: 'Crear respaldo',
  desactivar_defensa: 'Desactivar defensa',
  desbloquear_ip: 'Desbloquear IP',
  descartar_reporte: 'Descartar reporte',
  devolver_pago: 'Devolver pago',
  editar_ajuste: 'Editar ajuste',
  editar_bandera: 'Editar ajuste',
  editar_servicio: 'Editar servicio',
  ejecutar_prueba: 'Ejecutar prueba',
  eliminar_datos: 'Eliminar datos',
  exportar_datos: 'Exportar datos',
  forzar_reset: 'Forzar cambio de clave',
  invitar_colaborador: 'Invitar colaborador',
  liberar_pago: 'Liberar pago',
  liquidar: 'Liquidar',
  marcar_error_revisado: 'Marcar error como revisado',
  marcar_resena: 'Marcar reseña',
  nota_interna: 'Nota interna',
  ocultar_resena: 'Ocultar reseña',
  pedir_correccion: 'Pedir corrección',
  prioridad_disputa: 'Cambiar prioridad de disputa',
  proponer_resena: 'Proponer reseña',
  reactivar_cuenta: 'Reactivar cuenta',
  reasignar_pedido: 'Reasignar pedido',
  rechazar_verificacion: 'Rechazar verificación',
  reconocer_incidente: 'Reconocer incidente',
  reenviar_invitacion: 'Reenviar invitación',
  resolver_disputa: 'Resolver disputa',
  resolver_ticket: 'Resolver ticket',
  responder_ticket: 'Responder ticket',
  restaurar_resena: 'Restaurar reseña',
  restaurar_respaldo: 'Restaurar respaldo',
  revisar_evidencia: 'Revisar evidencia',
  revisar_moderacion: 'Revisar moderación',
  revocar_invitacion: 'Revocar invitación',
  sancionar_reporte: 'Sancionar por reporte',
  suspender_cuenta: 'Suspender cuenta',
  umbral_seguridad: 'Cambiar umbral de seguridad',
  disputas: 'Disputas',
  pruebas_seguridad: 'Pruebas de seguridad',
  registros_error_app: 'Errores de la app',
  reportes: 'Reportes',
  app_config: 'Ajustes',
  umbrales_seguridad: 'Umbrales de seguridad',
  pagos: 'Pagos',
  trabajos: 'Pedidos',
  calificaciones: 'Reseñas',
  tickets_soporte: 'Tickets',
  perfiles: 'Cuentas',
  trabajadores: 'Trabajadores',
  servicios: 'Servicios',
  notificaciones: 'Avisos',
  incidentes_seguridad: 'Incidentes de seguridad',
  auditoria_consola: 'Bitácora',
  calidad: 'Calidad',
  conducta: 'Conducta',
  trabajo_incompleto: 'Trabajo incompleto',
  cerrajeria: 'Cerrajería',
  climatizacion: 'Climatización',
  construccion: 'Construcción',
  electricidad: 'Electricidad',
  ensamblaje: 'Ensamblaje',
  gasfiteria: 'Gasfitería',
  jardineria: 'Jardinería',
  limpieza: 'Limpieza',
  mudanza: 'Mudanza',
  pintura: 'Pintura',
  plomeria: 'Plomería',
  soporte_tecnico: 'Soporte técnico',
  android: 'Android',
  ios: 'iOS',
  web: 'Web',
  desktop: 'Escritorio',
  error: 'Error',
  auth: 'Acceso',
  Pedidos: 'Pedidos',
  Completados: 'Completados',
  Casos: 'Casos',
  Avisos: 'Avisos',
  Incidentes: 'Incidentes',
};

export function etiqueta(value: string | null | undefined): string {
  if (value == null) return '';
  const raw = value.trim();
  if (!raw) return '';
  const known = LABELS[raw] ?? LABELS[raw.toLowerCase()];
  if (known) return known;
  if (/[^\wáéíóúñÁÉÍÓÚÑ -]/.test(raw)) return raw;
  if (/\s/.test(raw) || /[ÁÉÍÓÚáéíóúñ]/.test(raw)) return raw;
  if (/^\d/.test(raw)) return raw;
  const spaced = raw.replace(/[_-]+/g, ' ').trim();
  if (!spaced) return raw;
  if (spaced === raw && /[A-Z]/.test(raw)) return raw;
  return spaced.charAt(0).toUpperCase() + spaced.slice(1);
}

export function statusLabel(value: string | null | undefined): string {
  const text = etiqueta(value);
  return text || 'Sin estado';
}

export function maskId(value: string | null | undefined): string {
  if (!value) return '—';
  if (value.length <= 8) return value;
  return `${value.slice(0, 4)}…${value.slice(-4)}`;
}

export function maskRut(value: string): string {
  const digits = value.replace(/\s/g, '');
  if (digits.length < 6) return '••••';
  return `${digits.slice(0, 2)}••••${digits.slice(-2)}`;
}

export function shortId(value: string): string {
  return value.length <= 8 ? value : value.slice(0, 8);
}
