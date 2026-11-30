-- Recibo conforme libera principal, orden de cambio y horas extra.
-- Transacción con ROLLBACK. No apunta a producción.
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/conforme_todos_los_cobros.sql

BEGIN;

DO $$
DECLARE
  v_worker uuid := gen_random_uuid();
  v_client uuid := gen_random_uuid();
  v_ahora text := to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
  v_estado text;
  v_n integer;
BEGIN
  INSERT INTO auth.users (id, aud, role, email, created_at, updated_at)
  VALUES
    (v_worker, 'authenticated', 'authenticated', 'conf-' || v_worker || '@prueba.test', now(), now()),
    (v_client, 'authenticated', 'authenticated', 'ccli-' || v_client || '@prueba.test', now(), now());
  INSERT INTO public.perfiles (id, nombre, correo, rol, estado_cuenta, creado_en)
  VALUES
    (v_worker, 'Trabajador conforme', 'conf-' || v_worker || '@prueba.test', 'trabajador', 'activo', v_ahora),
    (v_client, 'Cliente conforme', 'ccli-' || v_client || '@prueba.test', 'usuario', 'activo', v_ahora);
  INSERT INTO public.trabajos (
    id, id_usuario, id_trabajador, id_servicio, estado, direccion,
    latitud, longitud, creado_en, actualizado_en
  ) VALUES (
    'job-conforme-a', v_client, v_worker, 'svc-plomeria', 'esperando_aprobacion_cliente',
    'Cardonal 1', -41.4717, -72.9366, v_ahora, v_ahora
  );

  INSERT INTO public.fotos_trabajo (id, id_trabajo, ruta_foto, creado_en, tipo_medio)
  VALUES ('foto-conforme-a', 'job-conforme-a', 'evidencia.webp', v_ahora, 'foto');

  INSERT INTO public.pagos (
    id, id_trabajo, monto, estado, tipo_pago, moneda, creado_en, actualizado_en
  ) VALUES
    ('pago-conf-p', 'job-conforme-a', 20000, 'retenido', 'principal', 'CLP', now(), now()),
    ('pago-conf-o', 'job-conforme-a', 8000, 'retenido', 'orden_cambio', 'CLP', now(), now()),
    ('pago-conf-h', 'job-conforme-a', 5000, 'autorizado', 'horas_extra', 'CLP', now(), now());

  PERFORM set_config(
    'request.jwt.claims',
    json_build_object('sub', v_client, 'role', 'authenticated')::text,
    true
  );
  PERFORM set_config('request.jwt.claim.sub', v_client::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  PERFORM public.cerrar_trabajo_conforme('job-conforme-a');

  SELECT estado INTO v_estado FROM public.trabajos WHERE id = 'job-conforme-a';
  IF v_estado IS DISTINCT FROM 'completado' THEN
    RAISE EXCEPTION 'el trabajo no quedó completado: %', v_estado;
  END IF;

  SELECT count(*) INTO v_n
  FROM public.pagos
  WHERE id_trabajo = 'job-conforme-a'
    AND tipo_pago IN ('principal', 'orden_cambio', 'horas_extra')
    AND estado = 'liberado';
  IF v_n IS DISTINCT FROM 3 THEN
    RAISE EXCEPTION 'quedaron cobros sin liberar: % de 3', v_n;
  END IF;
END;
$$;

ROLLBACK;
