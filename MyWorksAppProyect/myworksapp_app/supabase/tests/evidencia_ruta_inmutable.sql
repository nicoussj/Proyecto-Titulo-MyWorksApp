-- La ruta y el tipo de medio de una evidencia ya registrada no se reescriben
-- por UPDATE autenticado. Una aceptación del admin no se borra al volver a marcar.
-- Transacción con ROLLBACK. No apunta a producción.
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/evidencia_ruta_inmutable.sql

BEGIN;

DO $$
DECLARE
  v_worker uuid := gen_random_uuid();
  v_client uuid := gen_random_uuid();
  v_ahora text := to_char(now() AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
  v_ruta text;
  v_tipo text;
  v_revision text;
BEGIN
  INSERT INTO auth.users (id, aud, role, email, created_at, updated_at)
  VALUES
    (v_worker, 'authenticated', 'authenticated', 'ruta-' || v_worker || '@prueba.test', now(), now()),
    (v_client, 'authenticated', 'authenticated', 'rcli-' || v_client || '@prueba.test', now(), now());
  INSERT INTO public.perfiles (id, nombre, correo, rol, estado_cuenta, creado_en)
  VALUES
    (v_worker, 'Trabajador ruta', 'ruta-' || v_worker || '@prueba.test', 'trabajador', 'activo', v_ahora),
    (v_client, 'Cliente ruta', 'rcli-' || v_client || '@prueba.test', 'usuario', 'activo', v_ahora);
  INSERT INTO public.trabajos (
    id, id_usuario, id_trabajador, id_servicio, estado, direccion,
    latitud, longitud, creado_en, actualizado_en
  ) VALUES
    ('job-ruta-a', v_client, v_worker, 'svc-plomeria', 'en_curso', 'Cardonal 1',
      -41.4717, -72.9366, v_ahora, v_ahora);

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  INSERT INTO public.fotos_trabajo (
    id, id_trabajo, ruta_foto, creado_en, tipo_medio, confianza, origen_captura
  ) VALUES (
    'foto-ruta-a', 'job-ruta-a', 'job-ruta-a/' || v_worker || '/original.mp4',
    v_ahora, 'video', 'confiable', 'camara_app'
  );
  PERFORM set_config('mwa.evidencia_servidor', '0', true);

  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_worker, 'role', 'authenticated')::text, true);
  PERFORM set_config('request.jwt.claim.sub', v_worker::text, true);
  PERFORM set_config('request.jwt.claim.role', 'authenticated', true);

  UPDATE public.fotos_trabajo
  SET ruta_foto = 'job-ruta-a/' || v_worker || '/falsa.mp4',
      tipo_medio = 'foto',
      confianza = 'no_verificada'
  WHERE id = 'foto-ruta-a';

  SELECT ruta_foto, tipo_medio INTO v_ruta, v_tipo
  FROM public.fotos_trabajo WHERE id = 'foto-ruta-a';
  IF v_ruta IS DISTINCT FROM 'job-ruta-a/' || v_worker || '/original.mp4' THEN
    RAISE EXCEPTION 'la ruta se reescribió: %', v_ruta;
  END IF;
  IF v_tipo IS DISTINCT FROM 'video' THEN
    RAISE EXCEPTION 'el tipo de medio se reescribió: %', v_tipo;
  END IF;
  IF (SELECT confianza FROM public.fotos_trabajo WHERE id = 'foto-ruta-a') IS DISTINCT FROM 'confiable' THEN
    RAISE EXCEPTION 'la confianza se reescribió';
  END IF;

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET confianza = 'sospechosa',
      motivos_confianza = ARRAY['marca_ia'],
      revision = 'aceptada',
      nota_revision = 'Revisada por administración',
      revisada_en = now()
  WHERE id = 'foto-ruta-a';

  PERFORM public.marcar_evidencia_sospechosa('foto-ruta-a', ARRAY['detector_ia'], 'detector');

  SELECT revision INTO v_revision FROM public.fotos_trabajo WHERE id = 'foto-ruta-a';
  IF v_revision IS DISTINCT FROM 'aceptada' THEN
    RAISE EXCEPTION 'la revisión aceptada se perdió: %', v_revision;
  END IF;
  IF public.trabajo_retenido_por_evidencia('job-ruta-a') THEN
    RAISE EXCEPTION 'el pago volvió a retenerse después de la aceptación';
  END IF;
END;
$$;

ROLLBACK;
