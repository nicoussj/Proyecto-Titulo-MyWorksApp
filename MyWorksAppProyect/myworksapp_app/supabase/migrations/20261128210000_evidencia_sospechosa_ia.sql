-- Evidencia sospechosa: análisis de metadatos de la galería (IA, edición,
-- fecha, GPS, duplicados), "verificada" solo con el trabajo activo y una
-- cola de revisión para la consola. Aditiva: no borra filas ni columnas.

ALTER TYPE public.accion_auditoria_consola ADD VALUE IF NOT EXISTS 'revisar_evidencia';

BEGIN;

INSERT INTO public.app_config (clave, valor)
VALUES ('soporte_ventana_galeria_horas', '24'),
       ('soporte_umbral_detector_ia', '0.8')
ON CONFLICT (clave) DO NOTHING;

ALTER TABLE public.fotos_trabajo
  ADD COLUMN IF NOT EXISTS motivos_confianza text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS revision text,
  ADD COLUMN IF NOT EXISTS nota_revision text,
  ADD COLUMN IF NOT EXISTS revisada_por uuid,
  ADD COLUMN IF NOT EXISTS revisada_en timestamptz,
  ADD COLUMN IF NOT EXISTS ia_resultado text,
  ADD COLUMN IF NOT EXISTS ia_puntaje numeric,
  ADD COLUMN IF NOT EXISTS ia_modelo text,
  ADD COLUMN IF NOT EXISTS ia_analizada_en timestamptz;

-- Amplía el CHECK (no restringe filas existentes).
ALTER TABLE public.fotos_trabajo DROP CONSTRAINT IF EXISTS fotos_trabajo_confianza_chk;
ALTER TABLE public.fotos_trabajo
  ADD CONSTRAINT fotos_trabajo_confianza_chk
  CHECK (confianza IN ('confiable', 'no_verificada', 'sospechosa'));

DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fotos_trabajo_revision_chk') THEN
    ALTER TABLE public.fotos_trabajo
      ADD CONSTRAINT fotos_trabajo_revision_chk
      CHECK (revision IS NULL OR revision IN ('aceptada', 'rechazada'));
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fotos_trabajo_ia_resultado_chk') THEN
    ALTER TABLE public.fotos_trabajo
      ADD CONSTRAINT fotos_trabajo_ia_resultado_chk
      CHECK (ia_resultado IS NULL OR ia_resultado IN ('artificial', 'real', 'sin_configurar', 'error', 'no_aplica'));
  END IF;
END $$;

CREATE INDEX IF NOT EXISTS fotos_trabajo_sospechosa_idx
  ON public.fotos_trabajo (creado_en DESC)
  WHERE confianza = 'sospechosa';
CREATE INDEX IF NOT EXISTS fotos_trabajo_hash_original_idx
  ON public.fotos_trabajo (hash_original)
  WHERE hash_original IS NOT NULL;

COMMENT ON COLUMN public.fotos_trabajo.confianza IS
  'confiable: cámara de la app, nonce, hash, GPS dentro del radio y trabajo activo. no_verificada: galería/web sin señales raras. sospechosa: la galería trae marcas de IA o edición, fecha/GPS fuera del trabajo, sin datos de cámara o archivo repetido.';
COMMENT ON COLUMN public.fotos_trabajo.motivos_confianza IS
  'Códigos que explican la confianza (marca_ia, editada_con_software, sin_datos_de_camara, fecha_fuera_de_ventana, gps_lejos_del_trabajo, duplicada, trabajo_no_activo...).';

-- El trigger sigue impidiendo que el cliente fije la procedencia a mano.
CREATE OR REPLACE FUNCTION public.fotos_trabajo_bloquear_procedencia()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $$
BEGIN
  IF current_setting('mwa.evidencia_servidor', true) = '1' THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'INSERT' THEN
    NEW.confianza := 'no_verificada';
    NEW.motivos_confianza := '{}';
    NEW.revision := NULL;
    NEW.nota_revision := NULL;
    NEW.revisada_por := NULL;
    NEW.revisada_en := NULL;
    NEW.ia_analizada_en := NULL;
    NEW.ia_modelo := NULL;
    NEW.ia_puntaje := NULL;
    NEW.ia_resultado := NULL;
    NEW.duplicado := false;
    NEW.duplicado_de := NULL;
    NEW.nonce := NULL;
    NEW.hash_sha256 := NULL;
    NEW.hash_perceptual := NULL;
    NEW.hash_original := NULL;
    NEW.metadata_original := NULL;
    NEW.distancia_metros := NULL;
    NEW.recibida_en := now();
    IF NEW.origen_captura IS DISTINCT FROM 'web_archivo'
       AND NEW.origen_captura IS DISTINCT FROM 'galeria' THEN
      NEW.origen_captura := 'desconocido';
    END IF;
    RETURN NEW;
  END IF;
  NEW.confianza := OLD.confianza;
  NEW.motivos_confianza := OLD.motivos_confianza;
  NEW.revision := OLD.revision;
  NEW.nota_revision := OLD.nota_revision;
  NEW.revisada_por := OLD.revisada_por;
  NEW.revisada_en := OLD.revisada_en;
  NEW.ia_analizada_en := OLD.ia_analizada_en;
  NEW.ia_modelo := OLD.ia_modelo;
  NEW.ia_puntaje := OLD.ia_puntaje;
  NEW.ia_resultado := OLD.ia_resultado;
  NEW.duplicado := OLD.duplicado;
  NEW.duplicado_de := OLD.duplicado_de;
  NEW.nonce := OLD.nonce;
  NEW.hash_sha256 := OLD.hash_sha256;
  NEW.hash_original := OLD.hash_original;
  NEW.hash_perceptual := OLD.hash_perceptual;
  NEW.distancia_metros := OLD.distancia_metros;
  NEW.origen_captura := OLD.origen_captura;
  NEW.latitud := OLD.latitud;
  NEW.longitud := OLD.longitud;
  NEW.capturada_en := OLD.capturada_en;
  NEW.recibida_en := OLD.recibida_en;
  NEW.metadata_original := OLD.metadata_original;
  NEW.imagen_webp := OLD.imagen_webp;
  NEW.tipo_evidencia := OLD.tipo_evidencia;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.fotos_trabajo_bloquear_procedencia() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.evidencia_trabajo_activo(p_estado text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
SET search_path TO 'public'
AS $$
  SELECT COALESCE(p_estado, '') IN ('aceptado', 'en_camino', 'en_curso', 'esperando_aprobacion_cliente');
$$;

-- Desde #135 la cámara guarda todo como 'detalle': también cuentan dos
-- capturas confiables de cualquier tipo (antes solo antes+después).
CREATE OR REPLACE FUNCTION public.trabajo_tiene_evidencia_confiable(p_trabajo_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  WITH ok AS (
    SELECT f.tipo_evidencia
    FROM public.fotos_trabajo f
    WHERE f.id_trabajo::text = p_trabajo_id
      AND f.confianza = 'confiable'
      AND f.origen_captura = 'camara_app'
      AND COALESCE(f.duplicado, false) = false
      AND f.distancia_metros IS NOT NULL
      AND f.distancia_metros <= public.soporte_numero('soporte_radio_evidencia_m', 500)
  )
  SELECT (EXISTS (SELECT 1 FROM ok WHERE tipo_evidencia = 'antes')
          AND EXISTS (SELECT 1 FROM ok WHERE tipo_evidencia = 'despues'))
      OR (SELECT count(*) FROM ok) >= 2;
$$;

-- Cámara: igual que antes, pero el trabajo debe estar activo.
CREATE OR REPLACE FUNCTION public.registrar_evidencia_captura(p_id_foto text, p_id_trabajo text, p_nonce text, p_hash_sha256 text, p_hash_original text, p_luma bytea, p_lat double precision, p_lng double precision, p_tipo text, p_capturada_en timestamp with time zone, p_hash_perceptual text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_nonce public.evidencia_nonces%ROWTYPE;
  v_foto public.fotos_trabajo%ROWTYPE;
  v_job_lat double precision;
  v_job_lng double precision;
  v_dist numeric;
  v_radio numeric;
  v_hash text;
  v_dhash text;
  v_prev_id text;
  v_prev_trabajo text;
  v_tipo text := lower(btrim(COALESCE(p_tipo, '')));
  v_confianza text := 'confiable';
  v_motivo text := 'procedencia_ok';
  v_estado text;
  v_motivos text[] := '{}';
BEGIN
  IF v_uid IS NULL OR NOT public.es_parte_trabajo(p_id_trabajo) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF v_tipo NOT IN ('antes', 'despues', 'detalle') THEN
    RAISE EXCEPTION 'tipo de evidencia no permitido';
  END IF;
  IF p_hash_sha256 IS NULL OR lower(p_hash_sha256) !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'hash sha256 invalido';
  END IF;
  IF p_lat IS NULL OR p_lng IS NULL
     OR p_lat < -90 OR p_lat > 90 OR p_lng < -180 OR p_lng > 180 THEN
    RAISE EXCEPTION 'falta el gps de la captura';
  END IF;

  SELECT * INTO v_nonce
  FROM public.evidencia_nonces
  WHERE nonce = btrim(COALESCE(p_nonce, ''))
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'nonce desconocido';
  END IF;
  IF v_nonce.usado_en IS NOT NULL THEN
    RAISE EXCEPTION 'nonce ya usado';
  END IF;
  IF v_nonce.expira_en <= now() THEN
    RAISE EXCEPTION 'nonce vencido';
  END IF;
  IF v_nonce.id_trabajo::text <> btrim(p_id_trabajo) OR v_nonce.id_usuario <> v_uid THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF p_capturada_en IS NOT NULL AND (
    p_capturada_en < v_nonce.creado_en - interval '1 minute'
    OR p_capturada_en > now() + interval '2 minutes'
  ) THEN
    RAISE EXCEPTION 'la captura está fuera de la ventana de tiempo';
  END IF;

  SELECT * INTO v_foto
  FROM public.fotos_trabajo
  WHERE id::text = btrim(p_id_foto)
    AND id_trabajo::text = btrim(p_id_trabajo);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'la evidencia no está registrada';
  END IF;
  IF v_foto.imagen_webp IS NULL OR octet_length(v_foto.imagen_webp) < 12 THEN
    RAISE EXCEPTION 'falta la imagen para verificar el hash';
  END IF;

  v_hash := encode(extensions.digest(v_foto.imagen_webp, 'sha256'), 'hex');
  IF v_hash IS DISTINCT FROM lower(p_hash_sha256) THEN
    RAISE EXCEPTION 'el hash no coincide con el archivo';
  END IF;

  v_dhash := public.dhash_desde_luma(p_luma);
  IF p_hash_perceptual IS NOT NULL AND lower(p_hash_perceptual) <> v_dhash THEN
    RAISE EXCEPTION 'el hash perceptual no coincide';
  END IF;

  SELECT t.latitud, t.longitud, t.estado INTO v_job_lat, v_job_lng, v_estado
  FROM public.trabajos t
  WHERE t.id::text = btrim(p_id_trabajo);
  IF v_job_lat IS NULL OR v_job_lng IS NULL THEN
    RAISE EXCEPTION 'el trabajo no tiene coordenadas';
  END IF;
  v_dist := public.distancia_metros(p_lat, p_lng, v_job_lat, v_job_lng);
  v_radio := public.soporte_numero('soporte_radio_evidencia_m', 500);
  IF v_dist > v_radio THEN
    RAISE EXCEPTION 'gps fuera de radio';
  END IF;

  SELECT f.id::text, f.id_trabajo::text INTO v_prev_id, v_prev_trabajo
  FROM public.fotos_trabajo f
  WHERE f.id::text <> btrim(p_id_foto)
    AND f.hash_perceptual IS NOT NULL
    AND public.distancia_hamming_hex(f.hash_perceptual, v_dhash) <= 10
  ORDER BY f.creado_en
  LIMIT 1;

  IF v_prev_id IS NOT NULL THEN
    v_confianza := 'no_verificada';
    v_motivo := 'evidencia_duplicada';
    v_motivos := array_append(v_motivos, 'duplicada');
  END IF;

  -- Verificada exige además que el trabajo esté en curso (aceptado hasta la aprobación).
  IF NOT public.evidencia_trabajo_activo(v_estado) THEN
    v_confianza := 'no_verificada';
    v_motivo := 'trabajo_no_activo';
    v_motivos := array_append(v_motivos, 'trabajo_no_activo');
  END IF;

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET origen_captura = 'camara_app',
      tipo_evidencia = v_tipo,
      latitud = p_lat,
      longitud = p_lng,
      capturada_en = COALESCE(p_capturada_en, now()),
      recibida_en = now(),
      hash_sha256 = v_hash,
      hash_original = CASE
        WHEN p_hash_original IS NOT NULL AND lower(p_hash_original) ~ '^[0-9a-f]{64}$'
          THEN lower(p_hash_original)
        ELSE hash_original
      END,
      hash_perceptual = v_dhash,
      nonce = v_nonce.nonce,
      confianza = v_confianza,
      motivos_confianza = v_motivos,
      distancia_metros = v_dist,
      duplicado = v_prev_id IS NOT NULL,
      duplicado_de = v_prev_id
  WHERE id::text = btrim(p_id_foto);

  INSERT INTO public.evidencia_procedencia (
    id_foto, id_trabajo, origen_captura, tipo_evidencia,
    hash_sha256, hash_original, hash_perceptual,
    latitud, longitud, distancia_metros,
    capturada_en, recibida_en, nonce, confianza, motivo, duplicado_de
  ) VALUES (
    btrim(p_id_foto), btrim(p_id_trabajo), 'camara_app', v_tipo,
    v_hash, NULLIF(lower(COALESCE(p_hash_original, '')), ''), v_dhash,
    p_lat, p_lng, v_dist,
    COALESCE(p_capturada_en, now()), now(), v_nonce.nonce, v_confianza, v_motivo, v_prev_id
  );

  UPDATE public.evidencia_nonces
  SET usado_en = now(), id_foto = btrim(p_id_foto)
  WHERE id = v_nonce.id;

  IF v_prev_id IS NOT NULL THEN
    PERFORM public.registrar_alerta_evidencia_duplicada(
      btrim(p_id_foto), btrim(p_id_trabajo), v_prev_id, v_prev_trabajo, v_dhash
    );
  END IF;

  RETURN jsonb_build_object(
    'confianza', v_confianza,
    'distancia_metros', v_dist,
    'hash_perceptual', v_dhash,
    'duplicado', v_prev_id IS NOT NULL,
    'motivo', v_motivo,
    'motivos', to_jsonb(v_motivos)
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.registrar_evidencia_video_captura(p_id_foto text, p_id_trabajo text, p_nonce text, p_hash_sha256 text, p_lat double precision, p_lng double precision, p_tipo text, p_bytes integer, p_duracion_seg integer, p_capturada_en timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_nonce public.evidencia_nonces%ROWTYPE;
  v_foto public.fotos_trabajo%ROWTYPE;
  v_job_lat double precision;
  v_job_lng double precision;
  v_dist numeric;
  v_radio numeric;
  v_prev_id text;
  v_prev_trabajo text;
  v_tipo text := lower(btrim(COALESCE(p_tipo, '')));
  v_confianza text := 'confiable';
  v_motivo text := 'procedencia_ok';
  v_estado text;
  v_motivos text[] := '{}';
  v_hash text := lower(btrim(COALESCE(p_hash_sha256, '')));
BEGIN
  IF v_uid IS NULL OR NOT public.es_parte_trabajo(p_id_trabajo) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF v_tipo NOT IN ('antes', 'despues', 'detalle') THEN
    RAISE EXCEPTION 'tipo de evidencia no permitido';
  END IF;
  IF v_hash !~ '^[0-9a-f]{64}$' THEN
    RAISE EXCEPTION 'hash sha256 invalido';
  END IF;
  IF p_lat IS NULL OR p_lng IS NULL
     OR p_lat < -90 OR p_lat > 90 OR p_lng < -180 OR p_lng > 180 THEN
    RAISE EXCEPTION 'falta el gps de la captura';
  END IF;
  IF p_bytes IS NULL OR p_bytes <= 0 THEN
    RAISE EXCEPTION 'el video está vacío';
  END IF;
  IF p_bytes > 20971520 THEN
    RAISE EXCEPTION 'el video supera el tope de 20 MB';
  END IF;
  IF p_duracion_seg IS NULL OR p_duracion_seg < 1 THEN
    RAISE EXCEPTION 'el video es demasiado corto';
  END IF;
  IF p_duracion_seg > 31 THEN
    RAISE EXCEPTION 'el video no puede durar más de 30 segundos';
  END IF;

  SELECT * INTO v_nonce
  FROM public.evidencia_nonces
  WHERE nonce = btrim(COALESCE(p_nonce, ''))
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'nonce desconocido';
  END IF;
  IF v_nonce.usado_en IS NOT NULL THEN
    RAISE EXCEPTION 'nonce ya usado';
  END IF;
  IF v_nonce.expira_en <= now() THEN
    RAISE EXCEPTION 'nonce vencido';
  END IF;
  IF v_nonce.id_trabajo::text <> btrim(p_id_trabajo) OR v_nonce.id_usuario <> v_uid THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF p_capturada_en IS NOT NULL AND (
    p_capturada_en < v_nonce.creado_en - interval '1 minute'
    OR p_capturada_en > now() + interval '2 minutes'
  ) THEN
    RAISE EXCEPTION 'la captura está fuera de la ventana de tiempo';
  END IF;

  SELECT * INTO v_foto
  FROM public.fotos_trabajo
  WHERE id::text = btrim(p_id_foto)
    AND id_trabajo::text = btrim(p_id_trabajo);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'la evidencia no está registrada';
  END IF;
  IF COALESCE(v_foto.tipo_medio, '') <> 'video' THEN
    RAISE EXCEPTION 'la evidencia no es un video';
  END IF;
  IF v_foto.ruta_foto IS NULL OR btrim(v_foto.ruta_foto) = '' THEN
    RAISE EXCEPTION 'falta la ruta del video';
  END IF;
  IF NOT EXISTS (
    SELECT 1
    FROM storage.objects o
    WHERE o.bucket_id = 'evidencias'
      AND o.name = v_foto.ruta_foto
  ) THEN
    RAISE EXCEPTION 'el video no está en el almacenamiento';
  END IF;

  SELECT t.latitud, t.longitud, t.estado INTO v_job_lat, v_job_lng, v_estado
  FROM public.trabajos t
  WHERE t.id::text = btrim(p_id_trabajo);
  IF v_job_lat IS NULL OR v_job_lng IS NULL THEN
    RAISE EXCEPTION 'el trabajo no tiene coordenadas';
  END IF;
  v_dist := public.distancia_metros(p_lat, p_lng, v_job_lat, v_job_lng);
  v_radio := public.soporte_numero('soporte_radio_evidencia_m', 500);
  IF v_dist > v_radio THEN
    RAISE EXCEPTION 'gps fuera de radio';
  END IF;

  SELECT f.id::text, f.id_trabajo::text INTO v_prev_id, v_prev_trabajo
  FROM public.fotos_trabajo f
  WHERE f.id::text <> btrim(p_id_foto)
    AND f.hash_sha256 IS NOT NULL
    AND lower(f.hash_sha256) = v_hash
  ORDER BY f.creado_en
  LIMIT 1;

  IF v_prev_id IS NOT NULL THEN
    v_confianza := 'no_verificada';
    v_motivo := 'evidencia_duplicada';
    v_motivos := array_append(v_motivos, 'duplicada');
  END IF;

  -- Verificada exige además que el trabajo esté en curso (aceptado hasta la aprobación).
  IF NOT public.evidencia_trabajo_activo(v_estado) THEN
    v_confianza := 'no_verificada';
    v_motivo := 'trabajo_no_activo';
    v_motivos := array_append(v_motivos, 'trabajo_no_activo');
  END IF;

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET origen_captura = 'camara_app',
      tipo_evidencia = v_tipo,
      latitud = p_lat,
      longitud = p_lng,
      capturada_en = COALESCE(p_capturada_en, now()),
      recibida_en = now(),
      hash_sha256 = v_hash,
      duracion_segundos = p_duracion_seg,
      nonce = v_nonce.nonce,
      confianza = v_confianza,
      motivos_confianza = v_motivos,
      distancia_metros = v_dist,
      duplicado = v_prev_id IS NOT NULL,
      duplicado_de = v_prev_id
  WHERE id::text = btrim(p_id_foto);

  INSERT INTO public.evidencia_procedencia (
    id_foto, id_trabajo, origen_captura, tipo_evidencia,
    hash_sha256, hash_original, hash_perceptual,
    latitud, longitud, distancia_metros,
    capturada_en, recibida_en, nonce, confianza, motivo, duplicado_de
  ) VALUES (
    btrim(p_id_foto), btrim(p_id_trabajo), 'camara_app', v_tipo,
    v_hash, NULL, NULL,
    p_lat, p_lng, v_dist,
    COALESCE(p_capturada_en, now()), now(), v_nonce.nonce, v_confianza, v_motivo, v_prev_id
  );

  UPDATE public.evidencia_nonces
  SET usado_en = now(), id_foto = btrim(p_id_foto)
  WHERE id = v_nonce.id;

  RETURN jsonb_build_object(
    'confianza', v_confianza,
    'distancia_metros', v_dist,
    'duracion_segundos', p_duracion_seg,
    'duplicado', v_prev_id IS NOT NULL,
    'motivo', v_motivo,
    'motivos', to_jsonb(v_motivos)
  );
END;
$function$;

-- Retención: hay evidencia marcada como IA sin aprobar por el admin.
CREATE OR REPLACE FUNCTION public.trabajo_retenido_por_evidencia(p_trabajo_id text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.fotos_trabajo f
    WHERE f.id_trabajo::text = btrim(COALESCE(p_trabajo_id, ''))
      AND f.confianza = 'sospechosa'
      AND f.revision IS DISTINCT FROM 'aceptada'
      AND f.motivos_confianza && ARRAY['marca_ia', 'detector_ia']::text[]
  );
$$;

-- Marca una evidencia como sospechosa, deja traza y avisa al admin si hay IA.
CREATE OR REPLACE FUNCTION public.marcar_evidencia_sospechosa(
  p_id_foto text,
  p_motivos text[],
  p_origen text
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_foto public.fotos_trabajo%ROWTYPE;
  v_motivos text[];
  v_ia boolean;
  v_detalle text;
BEGIN
  SELECT * INTO v_foto FROM public.fotos_trabajo WHERE id::text = btrim(p_id_foto) FOR UPDATE;
  IF NOT FOUND OR COALESCE(array_length(p_motivos, 1), 0) = 0 THEN
    RETURN;
  END IF;
  SELECT COALESCE(array_agg(DISTINCT m ORDER BY m), '{}') INTO v_motivos
  FROM unnest(COALESCE(v_foto.motivos_confianza, '{}') || p_motivos) AS m;
  v_ia := v_motivos && ARRAY['marca_ia', 'detector_ia']::text[];
  v_detalle := 'Evidencia sospechosa (' || array_to_string(v_motivos, ', ') || ')';

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET confianza = 'sospechosa',
      motivos_confianza = v_motivos,
      revision = NULL,
      nota_revision = NULL,
      revisada_por = NULL,
      revisada_en = NULL
  WHERE id = v_foto.id;

  INSERT INTO public.evidencia_procedencia (
    id_foto, id_trabajo, origen_captura, tipo_evidencia, hash_sha256, hash_original,
    hash_perceptual, recibida_en, confianza, motivo, duplicado_de
  ) VALUES (
    v_foto.id::text, v_foto.id_trabajo::text, v_foto.origen_captura, v_foto.tipo_evidencia,
    v_foto.hash_sha256, v_foto.hash_original, v_foto.hash_perceptual, now(), 'sospechosa',
    p_origen || ':' || array_to_string(v_motivos, ','), v_foto.duplicado_de
  );

  INSERT INTO public.alertas_evidencia (tipo, id_foto, id_trabajo, hash_perceptual, detalle)
  VALUES (
    CASE WHEN v_ia THEN 'evidencia_ia' ELSE 'evidencia_sospechosa' END,
    v_foto.id::text, v_foto.id_trabajo::text, v_foto.hash_perceptual, v_detalle
  );

  IF v_ia THEN
    INSERT INTO public.notificaciones (id, id_usuario, tipo, titulo, cuerpo, id_relacionado, leido, creado_en)
    SELECT gen_random_uuid()::text, p.id, 'evidencia_ia',
           'Evidencia con posible IA: fondos retenidos',
           'El trabajo ' || left(v_foto.id_trabajo::text, 8) || ' tiene una evidencia marcada como posible IA ('
             || array_to_string(v_motivos, ', ') || '). El pago no se libera hasta que la revises en Evidencia sospechosa.',
           v_foto.id_trabajo::text, 0,
           to_char(now() AT TIME ZONE 'utc', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
    FROM public.perfiles p
    WHERE p.rol IN ('administrador', 'soporte')
      AND p.estado_cuenta IN ('activo', 'active');
  END IF;
END;
$$;

-- Galería del celular: el cliente manda lo que leyó del archivo original
-- (EXIF/XMP/C2PA/contenedor). El servidor decide con la ventana del trabajo,
-- el radio, los duplicados y las marcas declaradas.
CREATE OR REPLACE FUNCTION public.registrar_evidencia_galeria(
  p_id_foto text,
  p_id_trabajo text,
  p_hash_original text,
  p_hash_sha256 text,
  p_luma bytea,
  p_metadata jsonb
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_foto public.fotos_trabajo%ROWTYPE;
  v_job public.trabajos%ROWTYPE;
  v_meta jsonb := COALESCE(p_metadata, '{}'::jsonb);
  v_motivos text[] := '{}';
  v_hash text;
  v_hash_original text := CASE
    WHEN p_hash_original ~* '^[0-9a-f]{64}$' THEN lower(p_hash_original) ELSE NULL END;
  v_dhash text;
  v_prev_id text;
  v_prev_trabajo text;
  v_es_video boolean;
  v_fecha timestamptz;
  v_inicio timestamptz;
  v_lat double precision;
  v_lng double precision;
  v_dist numeric;
  v_confianza text;
BEGIN
  IF v_uid IS NULL OR NOT public.es_parte_trabajo(p_id_trabajo) THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF jsonb_typeof(v_meta) <> 'object' OR octet_length(v_meta::text) > 16000 THEN
    RAISE EXCEPTION 'metadatos invalidos';
  END IF;

  SELECT * INTO v_foto
  FROM public.fotos_trabajo
  WHERE id::text = btrim(p_id_foto)
    AND id_trabajo::text = btrim(p_id_trabajo)
  FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'la evidencia no está registrada';
  END IF;
  IF v_foto.origen_captura IS DISTINCT FROM 'galeria' THEN
    RAISE EXCEPTION 'solo se analiza evidencia de la galería';
  END IF;
  IF v_foto.hash_original IS NOT NULL OR v_foto.metadata_original IS NOT NULL THEN
    RAISE EXCEPTION 'la evidencia ya fue analizada';
  END IF;

  SELECT * INTO v_job FROM public.trabajos t WHERE t.id::text = btrim(p_id_trabajo);
  v_es_video := COALESCE(v_foto.tipo_medio, '') = 'video';

  IF v_foto.imagen_webp IS NOT NULL AND octet_length(v_foto.imagen_webp) >= 12 THEN
    v_hash := encode(extensions.digest(v_foto.imagen_webp, 'sha256'), 'hex');
    IF p_hash_sha256 IS NOT NULL AND lower(p_hash_sha256) IS DISTINCT FROM v_hash THEN
      RAISE EXCEPTION 'el hash no coincide con el archivo';
    END IF;
  ELSIF p_hash_sha256 ~* '^[0-9a-f]{64}$' THEN
    v_hash := lower(p_hash_sha256);
  END IF;

  -- 1) Marcas de IA o de edición declaradas en el archivo.
  IF jsonb_typeof(v_meta->'marcas_ia') = 'array' AND jsonb_array_length(v_meta->'marcas_ia') > 0 THEN
    v_motivos := array_append(v_motivos, 'marca_ia');
  END IF;
  IF jsonb_typeof(v_meta->'editores') = 'array' AND jsonb_array_length(v_meta->'editores') > 0 THEN
    v_motivos := array_append(v_motivos, 'editada_con_software');
  END IF;

  -- 2) Sin datos de cámara (solo fotos cuyo formato se pudo leer).
  IF NOT v_es_video
     AND COALESCE((v_meta->>'metadatos_legibles')::boolean, false)
     AND COALESCE(NULLIF(btrim(v_meta#>>'{camara,marca}'), ''), NULLIF(btrim(v_meta#>>'{camara,modelo}'), '')) IS NULL THEN
    v_motivos := array_append(v_motivos, 'sin_datos_de_camara');
  END IF;

  -- 3) Fecha de captura / creación dentro de la ventana del trabajo.
  BEGIN
    v_fecha := NULLIF(v_meta->>'fecha_captura', '')::timestamptz;
  EXCEPTION WHEN others THEN
    v_fecha := NULL;
  END;
  BEGIN
    v_inicio := NULLIF(v_job.creado_en, '')::timestamptz
      - make_interval(hours => GREATEST(public.soporte_numero('soporte_ventana_galeria_horas', 24)::integer, 0));
  EXCEPTION WHEN others THEN
    v_inicio := NULL;
  END;
  IF v_fecha IS NOT NULL THEN
    IF (v_inicio IS NOT NULL AND v_fecha < v_inicio) OR v_fecha > now() + interval '10 minutes' THEN
      v_motivos := array_append(v_motivos, 'fecha_fuera_de_ventana');
    END IF;
  ELSIF v_es_video THEN
    v_motivos := array_append(v_motivos, 'sin_fecha_de_creacion');
  END IF;

  -- 4) GPS del archivo cerca del trabajo (si el archivo lo trae).
  BEGIN
    v_lat := (v_meta#>>'{gps,lat}')::double precision;
    v_lng := (v_meta#>>'{gps,lng}')::double precision;
  EXCEPTION WHEN others THEN
    v_lat := NULL;
    v_lng := NULL;
  END;
  IF v_lat BETWEEN -90 AND 90 AND v_lng BETWEEN -180 AND 180
     AND v_job.latitud IS NOT NULL AND v_job.longitud IS NOT NULL THEN
    v_dist := public.distancia_metros(v_lat, v_lng, v_job.latitud, v_job.longitud);
    IF v_dist > public.soporte_numero('soporte_radio_evidencia_m', 500) THEN
      v_motivos := array_append(v_motivos, 'gps_lejos_del_trabajo');
    END IF;
  END IF;

  -- 5) Mismo archivo (hash exacto) o misma imagen (dHash) ya subida.
  IF v_hash_original IS NOT NULL THEN
    SELECT f.id::text, f.id_trabajo::text INTO v_prev_id, v_prev_trabajo
    FROM public.fotos_trabajo f
    WHERE f.id::text <> btrim(p_id_foto)
      AND (f.hash_original = v_hash_original OR (v_es_video AND f.hash_sha256 = v_hash_original))
    ORDER BY f.creado_en
    LIMIT 1;
  END IF;
  IF v_prev_id IS NULL AND p_luma IS NOT NULL AND NOT v_es_video THEN
    v_dhash := public.dhash_desde_luma(p_luma);
    SELECT f.id::text, f.id_trabajo::text INTO v_prev_id, v_prev_trabajo
    FROM public.fotos_trabajo f
    WHERE f.id::text <> btrim(p_id_foto)
      AND f.hash_perceptual IS NOT NULL
      AND public.distancia_hamming_hex(f.hash_perceptual, v_dhash) <= 10
    ORDER BY f.creado_en
    LIMIT 1;
  ELSIF p_luma IS NOT NULL AND NOT v_es_video THEN
    v_dhash := public.dhash_desde_luma(p_luma);
  END IF;
  IF v_prev_id IS NOT NULL THEN
    v_motivos := array_append(v_motivos, 'duplicada');
  END IF;

  v_confianza := CASE WHEN array_length(v_motivos, 1) > 0 THEN 'sospechosa' ELSE 'no_verificada' END;

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET tipo_evidencia = CASE WHEN v_es_video THEN 'video' ELSE 'detalle' END,
      recibida_en = now(),
      hash_sha256 = v_hash,
      hash_original = v_hash_original,
      hash_perceptual = COALESCE(v_dhash, hash_perceptual),
      latitud = v_lat,
      longitud = v_lng,
      distancia_metros = v_dist,
      capturada_en = v_fecha,
      metadata_original = v_meta,
      confianza = 'no_verificada',
      motivos_confianza = '{}',
      duplicado = v_prev_id IS NOT NULL,
      duplicado_de = v_prev_id
  WHERE id = v_foto.id;

  IF v_confianza = 'sospechosa' THEN
    PERFORM public.marcar_evidencia_sospechosa(btrim(p_id_foto), v_motivos, 'metadatos');
  ELSE
    INSERT INTO public.evidencia_procedencia (
      id_foto, id_trabajo, origen_captura, tipo_evidencia, hash_sha256, hash_original,
      hash_perceptual, latitud, longitud, distancia_metros, capturada_en, recibida_en, confianza, motivo
    ) VALUES (
      btrim(p_id_foto), btrim(p_id_trabajo), 'galeria',
      CASE WHEN v_es_video THEN 'video' ELSE 'detalle' END,
      v_hash, v_hash_original, v_dhash, v_lat, v_lng, v_dist, v_fecha, now(), 'no_verificada', 'galeria_sin_senales'
    );
  END IF;

  IF v_prev_id IS NOT NULL AND v_dhash IS NOT NULL THEN
    PERFORM public.registrar_alerta_evidencia_duplicada(
      btrim(p_id_foto), btrim(p_id_trabajo), v_prev_id, v_prev_trabajo, v_dhash
    );
  END IF;

  RETURN jsonb_build_object(
    'confianza', v_confianza,
    'motivos', to_jsonb(v_motivos),
    'distancia_metros', v_dist,
    'duplicado', v_prev_id IS NOT NULL,
    'retenido', public.trabajo_retenido_por_evidencia(btrim(p_id_trabajo))
  );
END;
$$;

-- Resultado del detector de IA (Edge Function con service_role).
CREATE OR REPLACE FUNCTION public.registrar_resultado_detector_ia(
  p_id_foto text,
  p_resultado text,
  p_puntaje numeric,
  p_modelo text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_foto public.fotos_trabajo%ROWTYPE;
  v_umbral numeric := public.soporte_numero('soporte_umbral_detector_ia', 0.8);
  v_resultado text := lower(btrim(COALESCE(p_resultado, '')));
  v_ia boolean;
BEGIN
  IF COALESCE(auth.role(), '') <> 'service_role' THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF v_resultado NOT IN ('artificial', 'real', 'sin_configurar', 'error', 'no_aplica') THEN
    RAISE EXCEPTION 'resultado de detector invalido';
  END IF;
  SELECT * INTO v_foto FROM public.fotos_trabajo WHERE id::text = btrim(p_id_foto) FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'la evidencia no está registrada';
  END IF;

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET ia_resultado = v_resultado,
      ia_puntaje = CASE WHEN p_puntaje BETWEEN 0 AND 1 THEN round(p_puntaje, 4) ELSE NULL END,
      ia_modelo = left(p_modelo, 120),
      ia_analizada_en = now()
  WHERE id = v_foto.id;

  v_ia := v_resultado = 'artificial' AND COALESCE(p_puntaje, 0) >= v_umbral;
  IF v_ia THEN
    PERFORM public.marcar_evidencia_sospechosa(btrim(p_id_foto), ARRAY['detector_ia'], 'detector');
  END IF;

  RETURN jsonb_build_object(
    'ia', v_ia,
    'umbral', v_umbral,
    'retenido', public.trabajo_retenido_por_evidencia(v_foto.id_trabajo::text)
  );
END;
$$;

-- La liberación del pago (cualquier camino: conformidad, cron, consola,
-- Edge Function) se frena en la base mientras haya evidencia IA sin aprobar.
CREATE OR REPLACE FUNCTION public.pagos_retener_por_evidencia()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF NEW.estado = 'liberado'
     AND OLD.estado IS DISTINCT FROM 'liberado'
     AND public.trabajo_retenido_por_evidencia(NEW.id_trabajo::text) THEN
    RAISE EXCEPTION 'hay evidencia con posible IA en revisión; el pago sigue retenido';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS pagos_retener_por_evidencia ON public.pagos;
CREATE TRIGGER pagos_retener_por_evidencia
  BEFORE UPDATE OF estado ON public.pagos
  FOR EACH ROW
  EXECUTE FUNCTION public.pagos_retener_por_evidencia();

-- Cola de la consola.
CREATE OR REPLACE FUNCTION public.consola_evidencia_sospechosa(p_incluir_revisadas boolean DEFAULT false)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF public.rol_consola() IS NULL OR public.rol_consola() NOT IN ('administrador', 'soporte') THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(x ORDER BY x->>'creado_en' DESC)
    FROM (
      SELECT jsonb_build_object(
        'id', f.id,
        'id_trabajo', f.id_trabajo,
        'tipo_medio', f.tipo_medio,
        'ruta_foto', f.ruta_foto,
        'origen_captura', f.origen_captura,
        'confianza', f.confianza,
        'motivos', to_jsonb(f.motivos_confianza),
        'metadata', f.metadata_original,
        'ia_resultado', f.ia_resultado,
        'ia_puntaje', f.ia_puntaje,
        'ia_modelo', f.ia_modelo,
        'revision', f.revision,
        'nota_revision', f.nota_revision,
        'revisada_en', f.revisada_en,
        'creado_en', f.creado_en,
        'estado_trabajo', t.estado,
        'estado_pago', (
          SELECT p.estado FROM public.pagos p
          WHERE p.id_trabajo::text = f.id_trabajo::text AND p.tipo_pago = 'principal'
          ORDER BY p.creado_en DESC LIMIT 1
        ),
        'retenido', public.trabajo_retenido_por_evidencia(f.id_trabajo::text),
        'imagen_base64', CASE
          WHEN f.imagen_webp IS NOT NULL AND octet_length(f.imagen_webp) <= 600000
            THEN encode(f.imagen_webp, 'base64') ELSE NULL END
      ) AS x
      FROM public.fotos_trabajo f
      LEFT JOIN public.trabajos t ON t.id::text = f.id_trabajo::text
      WHERE f.confianza = 'sospechosa'
        AND (p_incluir_revisadas OR f.revision IS NULL)
      ORDER BY f.creado_en DESC
      LIMIT 100
    ) s
  ), '[]'::jsonb);
END;
$$;

CREATE OR REPLACE FUNCTION public.consola_revisar_evidencia(
  p_id_foto text,
  p_decision text,
  p_motivo text
) RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_foto public.fotos_trabajo%ROWTYPE;
  v_decision text := lower(btrim(COALESCE(p_decision, '')));
  v_nota text := left(btrim(COALESCE(p_motivo, '')), 1000);
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF v_decision NOT IN ('aceptada', 'rechazada') THEN
    RAISE EXCEPTION 'decision invalida';
  END IF;
  IF char_length(v_nota) < 10 THEN
    RAISE EXCEPTION 'motivo demasiado corto';
  END IF;
  SELECT * INTO v_foto FROM public.fotos_trabajo WHERE id::text = btrim(p_id_foto) FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Evidencia no encontrada';
  END IF;
  IF v_foto.confianza <> 'sospechosa' THEN
    RAISE EXCEPTION 'la evidencia no está marcada como sospechosa';
  END IF;

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET revision = v_decision,
      nota_revision = v_nota,
      revisada_por = auth.uid(),
      revisada_en = now()
  WHERE id = v_foto.id;

  INSERT INTO public.evidencia_procedencia (
    id_foto, id_trabajo, origen_captura, tipo_evidencia, hash_sha256, hash_original,
    hash_perceptual, recibida_en, confianza, motivo
  ) VALUES (
    v_foto.id::text, v_foto.id_trabajo::text, v_foto.origen_captura, v_foto.tipo_evidencia,
    v_foto.hash_sha256, v_foto.hash_original, v_foto.hash_perceptual, now(), 'sospechosa',
    'revision_admin:' || v_decision
  );

  PERFORM public.registrar_auditoria(
    'revisar_evidencia', 'fotos_trabajo', v_foto.id::text,
    jsonb_build_object('confianza', v_foto.confianza, 'revision', v_foto.revision,
                       'motivos', to_jsonb(v_foto.motivos_confianza)),
    jsonb_build_object('revision', v_decision),
    v_nota, NULL, NULL, NULL, NULL
  );

  RETURN jsonb_build_object(
    'revision', v_decision,
    'retenido', public.trabajo_retenido_por_evidencia(v_foto.id_trabajo::text)
  );
END;
$$;


-- Quien sube no puede borrar una evidencia en revisión para soltar el pago.
CREATE OR REPLACE FUNCTION public.fotos_trabajo_bloquear_borrado_sospechosa()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
BEGIN
  IF OLD.confianza = 'sospechosa'
     AND OLD.revision IS DISTINCT FROM 'aceptada'
     AND COALESCE(auth.role(), '') <> 'service_role'
     AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'la evidencia está en revisión; no se puede borrar';
  END IF;
  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS fotos_trabajo_bloquear_borrado_sospechosa ON public.fotos_trabajo;
CREATE TRIGGER fotos_trabajo_bloquear_borrado_sospechosa
  BEFORE DELETE ON public.fotos_trabajo
  FOR EACH ROW
  EXECUTE FUNCTION public.fotos_trabajo_bloquear_borrado_sospechosa();

REVOKE ALL ON FUNCTION public.fotos_trabajo_bloquear_borrado_sospechosa() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.marcar_evidencia_sospechosa(text, text[], text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.pagos_retener_por_evidencia() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.registrar_resultado_detector_ia(text, text, numeric, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.registrar_evidencia_galeria(text, text, text, text, bytea, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.consola_evidencia_sospechosa(boolean) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.consola_revisar_evidencia(text, text, text) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.trabajo_retenido_por_evidencia(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.registrar_resultado_detector_ia(text, text, numeric, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.registrar_evidencia_galeria(text, text, text, text, bytea, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.consola_evidencia_sospechosa(boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.consola_revisar_evidencia(text, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.trabajo_retenido_por_evidencia(text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registrar_evidencia_captura(text, text, text, text, text, bytea, double precision, double precision, text, timestamptz, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registrar_evidencia_video_captura(text, text, text, text, double precision, double precision, text, integer, integer, timestamptz) TO authenticated, service_role;

COMMIT;
