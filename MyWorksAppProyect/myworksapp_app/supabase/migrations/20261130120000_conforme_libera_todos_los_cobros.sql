-- Recibo conforme solo liberaba el cobro principal. Una orden de cambio
-- o horas extra quedaba retenida con el trabajo ya completado.

CREATE OR REPLACE FUNCTION public.cerrar_trabajo_conforme(p_trabajo_id text)
RETURNS public.trabajos
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_row public.trabajos;
  v_pago public.pagos%ROWTYPE;
  v_cobro public.pagos%ROWTYPE;
  v_mode text;
  v_tier boolean := false;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'no autenticado';
  END IF;

  SELECT * INTO v_row
  FROM public.trabajos
  WHERE id::text = p_trabajo_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'trabajo no encontrado';
  END IF;
  IF v_row.id_usuario::text <> auth.uid()::text THEN
    RAISE EXCEPTION 'solo el cliente puede recibir conforme';
  END IF;
  IF v_row.estado <> 'esperando_aprobacion_cliente' THEN
    RAISE EXCEPTION 'el trabajo no espera tu conformidad';
  END IF;
  IF NOT public.trabajo_tiene_evidencia(v_row.id::text) THEN
    RAISE EXCEPTION 'falta la evidencia del especialista; el pago sigue retenido';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.disputas d
    WHERE d.id_trabajo::text = v_row.id::text
      AND public.disputa_esta_activa(d.estado)
  ) THEN
    RAISE EXCEPTION 'hay una disputa abierta; el pago sigue retenido';
  END IF;

  v_mode := COALESCE(v_row.modalidad_cobro::text, 'legado');
  BEGIN
    v_tier := COALESCE(v_row.metadatos_servicio::jsonb ->> 'request_type', '')
      = 'worker_tier_invitation';
  EXCEPTION WHEN others THEN
    v_tier := false;
  END;

  SELECT * INTO v_pago
  FROM public.pagos
  WHERE id_trabajo::text = v_row.id::text
    AND tipo_pago = 'principal'
    AND estado IN ('retenido', 'autorizado', 'liberado')
  ORDER BY creado_en DESC
  LIMIT 1
  FOR UPDATE;

  IF NOT FOUND AND (v_mode <> 'legado' OR v_tier) THEN
    RAISE EXCEPTION 'no hay un pago en garantia para liberar';
  END IF;

  FOR v_cobro IN
    SELECT *
    FROM public.pagos
    WHERE id_trabajo::text = v_row.id::text
      AND tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
      AND estado IN ('retenido', 'autorizado')
    ORDER BY creado_en
    FOR UPDATE
  LOOP
    PERFORM public.marcar_pago_liberado(
      v_cobro.id,
      auth.uid()::text,
      'CONFORME-' || left(replace(v_row.id::text, '-', ''), 16),
      'Liberado al recibir conforme el trabajo'
    );
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM public.pagos p
    WHERE p.id_trabajo::text = v_row.id::text
      AND p.tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
      AND p.estado IN ('retenido', 'autorizado', 'pendiente')
  ) THEN
    RAISE EXCEPTION 'quedo un cobro sin liberar';
  END IF;

  UPDATE public.trabajos
  SET
    estado = 'completado',
    actualizado_en = to_char(now() AT TIME ZONE 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US')
  WHERE id::text = p_trabajo_id
  RETURNING * INTO v_row;

  RETURN v_row;
END;
$$;

CREATE OR REPLACE FUNCTION public.aplicar_cierre_disputa(
  p_disputa_id text,
  p_operador text,
  p_decision text,
  p_resolucion text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_disputa public.disputas%ROWTYPE;
  v_job public.trabajos%ROWTYPE;
  v_pago public.pagos%ROWTYPE;
  v_cobro public.pagos%ROWTYPE;
  v_resolucion text;
  v_origen text := CASE
    WHEN p_operador IN ('sistema', 'acuerdo') THEN p_operador
    ELSE 'admin'
  END;
  v_resuelta uuid := CASE
    WHEN p_operador IS NULL OR p_operador IN ('sistema', 'acuerdo') THEN NULL
    ELSE p_operador::uuid
  END;
BEGIN
  IF p_decision NOT IN ('liberar', 'reembolsar') THEN
    RAISE EXCEPTION 'decision invalida';
  END IF;

  SELECT * INTO v_disputa
  FROM public.disputas
  WHERE id::text = p_disputa_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'disputa no encontrada';
  END IF;
  IF v_disputa.estado = 'resuelta' THEN
    RETURN jsonb_build_object('already', true, 'decision', p_decision);
  END IF;
  IF NOT public.disputa_esta_activa(v_disputa.estado) THEN
    RAISE EXCEPTION 'la disputa no esta abierta';
  END IF;

  SELECT * INTO v_job
  FROM public.trabajos
  WHERE id::text = v_disputa.id_trabajo::text
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'trabajo no encontrado';
  END IF;

  SELECT * INTO v_pago
  FROM public.pagos
  WHERE id_trabajo::text = v_job.id::text
    AND tipo_pago = 'principal'
  ORDER BY creado_en DESC
  LIMIT 1
  FOR UPDATE;

  v_resolucion := NULLIF(trim(COALESCE(p_resolucion, '')), '');
  IF v_resolucion IS NULL THEN
    RAISE EXCEPTION 'resolucion requerida';
  END IF;

  IF v_disputa.apelada_en IS NOT NULL
     AND v_pago.id IS NOT NULL
     AND v_pago.estado IN ('liberado', 'reembolsado') THEN
    IF (p_decision = 'reembolsar' AND v_pago.estado = 'liberado')
       OR (p_decision = 'liberar' AND v_pago.estado = 'reembolsado') THEN
      RAISE EXCEPTION 'el dinero ya se movió en el cierre automático';
    END IF;
    UPDATE public.disputas SET
      estado = 'resuelta',
      resolucion = v_resolucion,
      motivo_regla = 'apelacion_revisada',
      resuelta_por = COALESCE(v_resuelta, resuelta_por),
      resuelta_en = COALESCE(resuelta_en, now()),
      actualizado_en = now()
    WHERE id = v_disputa.id;
    RETURN jsonb_build_object(
      'dispute_id', v_disputa.id,
      'decision', p_decision,
      'estado', 'resuelta',
      'apelacion_revisada', true,
      'dinero', 'sin_cambio'
    );
  END IF;

  IF p_decision = 'liberar' THEN
    IF v_job.estado = 'cancelado' THEN
      RAISE EXCEPTION 'el trabajo esta cancelado; no se liberan fondos';
    END IF;
    IF v_pago.id IS NULL THEN
      RAISE EXCEPTION 'no hay pago para liberar';
    END IF;
    IF v_pago.estado NOT IN ('retenido', 'autorizado', 'liberado') THEN
      RAISE EXCEPTION 'Pago no liberable (estado %)', v_pago.estado;
    END IF;
    FOR v_cobro IN
      SELECT *
      FROM public.pagos
      WHERE id_trabajo::text = v_job.id::text
        AND tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
        AND estado IN ('retenido', 'autorizado')
      ORDER BY creado_en
      FOR UPDATE
    LOOP
      PERFORM public.marcar_pago_liberado(
        v_cobro.id,
        COALESCE(p_operador, 'sistema'),
        'DISPUTA-' || left(replace(v_disputa.id::text, '-', ''), 16),
        v_resolucion
      );
    END LOOP;

    IF EXISTS (
      SELECT 1
      FROM public.pagos p
      WHERE p.id_trabajo::text = v_job.id::text
        AND p.tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
        AND p.estado IN ('retenido', 'autorizado', 'pendiente')
    ) THEN
      RAISE EXCEPTION 'quedo un cobro sin liberar';
    END IF;

    IF v_job.estado <> 'completado' THEN
      UPDATE public.trabajos
      SET
        estado = 'completado',
        actualizado_en = to_char(now() AT TIME ZONE 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US')
      WHERE id = v_job.id;
    END IF;
  ELSE
    IF v_pago.id IS NULL THEN
      RAISE EXCEPTION 'no hay pago para reembolsar';
    END IF;
    IF EXISTS (
      SELECT 1 FROM public.pagos p
      WHERE p.id_trabajo::text = v_job.id::text
        AND p.tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
        AND p.estado = 'liberado'
    ) THEN
      RAISE EXCEPTION 'el pago ya fue liberado al profesional';
    END IF;
    UPDATE public.pagos SET
      estado = 'reembolsado',
      reembolsado_en = now(),
      actualizado_en = now()
    WHERE id_trabajo::text = v_job.id::text
      AND tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
      AND estado IN ('retenido', 'autorizado', 'pendiente');

    UPDATE public.trabajos SET
      estado = 'cancelado',
      estado_pago = 'reembolsado',
      actualizado_en = to_char(now() AT TIME ZONE 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.US')
    WHERE id = v_job.id;
  END IF;

  UPDATE public.disputas SET
    estado = 'resuelta',
    origen = v_origen,
    resolucion = v_resolucion,
    resuelta_por = v_resuelta,
    resuelta_en = now(),
    actualizado_en = now()
  WHERE id = v_disputa.id;

  RETURN jsonb_build_object(
    'dispute_id', v_disputa.id,
    'decision', p_decision,
    'estado', 'resuelta',
    'origen', v_origen
  );
END;
$$;
