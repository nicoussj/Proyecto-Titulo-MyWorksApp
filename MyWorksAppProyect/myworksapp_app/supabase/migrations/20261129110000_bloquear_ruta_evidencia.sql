-- La web y el video se muestran desde ruta_foto. El trigger de procedencia
-- congelaba hash, GPS y confianza, pero no la ruta ni el tipo de medio:
-- un UPDATE autenticado (RLS de parte del trabajo) podía apuntar una fila
-- ya verificada a otro objeto del bucket y verse como "Verificada".
-- Si un admin ya aceptó la evidencia, el detector no deshace esa revisión.

BEGIN;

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
  NEW.ruta_foto := OLD.ruta_foto;
  NEW.tipo_medio := OLD.tipo_medio;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.fotos_trabajo_bloquear_procedencia() FROM PUBLIC, anon, authenticated;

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
  v_aceptada boolean;
BEGIN
  SELECT * INTO v_foto FROM public.fotos_trabajo WHERE id::text = btrim(p_id_foto) FOR UPDATE;
  IF NOT FOUND OR COALESCE(array_length(p_motivos, 1), 0) = 0 THEN
    RETURN;
  END IF;
  SELECT COALESCE(array_agg(DISTINCT m ORDER BY m), '{}') INTO v_motivos
  FROM unnest(COALESCE(v_foto.motivos_confianza, '{}') || p_motivos) AS m;
  v_ia := v_motivos && ARRAY['marca_ia', 'detector_ia']::text[];
  v_detalle := 'Evidencia sospechosa (' || array_to_string(v_motivos, ', ') || ')';
  v_aceptada := v_foto.revision = 'aceptada';

  PERFORM set_config('mwa.evidencia_servidor', '1', true);
  UPDATE public.fotos_trabajo
  SET confianza = 'sospechosa',
      motivos_confianza = v_motivos,
      revision = CASE WHEN v_aceptada THEN v_foto.revision ELSE NULL END,
      nota_revision = CASE WHEN v_aceptada THEN v_foto.nota_revision ELSE NULL END,
      revisada_por = CASE WHEN v_aceptada THEN v_foto.revisada_por ELSE NULL END,
      revisada_en = CASE WHEN v_aceptada THEN v_foto.revisada_en ELSE NULL END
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

  IF v_ia AND NOT v_aceptada THEN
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
REVOKE ALL ON FUNCTION public.marcar_evidencia_sospechosa(text, text[], text) FROM PUBLIC, anon, authenticated;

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
  -- Una aceptación del admin no se revierte si el detector llega tarde.
  IF v_ia AND v_foto.revision IS DISTINCT FROM 'aceptada' THEN
    PERFORM public.marcar_evidencia_sospechosa(btrim(p_id_foto), ARRAY['detector_ia'], 'detector');
  END IF;

  RETURN jsonb_build_object(
    'ia', v_ia,
    'umbral', v_umbral,
    'retenido', public.trabajo_retenido_por_evidencia(v_foto.id_trabajo::text)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.registrar_resultado_detector_ia(text, text, numeric, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.registrar_resultado_detector_ia(text, text, numeric, text) TO service_role;

COMMIT;
