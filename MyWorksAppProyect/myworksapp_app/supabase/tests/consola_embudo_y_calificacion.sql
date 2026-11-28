-- Pruebas de public.consola_premium_kpis tras 20261128150000_consola_embudo_y_calificacion.sql.
-- Base local con el esquema. Transacción con ROLLBACK. No apunta a producción.
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/consola_embudo_y_calificacion.sql
-- Usa un período del año 2001 para que solo cuenten las filas que crea esta prueba.

BEGIN;

-- La función exige un rol de consola; en la prueba se simula una administradora.
CREATE OR REPLACE FUNCTION public.rol_consola() RETURNS text LANGUAGE sql AS $$ SELECT 'admin'::text $$;
CREATE OR REPLACE FUNCTION public.is_admin() RETURNS boolean LANGUAGE sql AS $$ SELECT true $$;

-- 10 pedidos: 3 pendientes con pago retenido al reservar (aún no aceptados),
-- 7 completados; 5 con el pago liberado y 2 con el pago todavía retenido.
-- 4 de los liberados tienen reseña; 1 completado sin pago liberado también tiene reseña.
INSERT INTO public.trabajos (id, estado, creado_en)
SELECT 'prueba-embudo-' || g,
       CASE WHEN g <= 3 THEN 'pendiente' ELSE 'completado' END,
       '2001-01-0' || (1 + g % 5) || 'T12:00:00Z'
FROM generate_series(1, 10) g;

INSERT INTO public.pagos (id, id_trabajo, estado, monto, creado_en)
SELECT 'prueba-pago-' || g, 'prueba-embudo-' || g,
       CASE WHEN g <= 3 THEN 'retenido' WHEN g <= 8 THEN 'liberado' ELSE 'retenido' END,
       30000, '2001-01-02T12:00:00Z'
FROM generate_series(1, 10) g;

INSERT INTO public.calificaciones (id, id_trabajo, puntaje, creado_en, estado_revision)
SELECT 'prueba-resena-' || g, 'prueba-embudo-' || g, 5, '2001-01-03T12:00:00Z', 'vigente'
FROM unnest(ARRAY[4, 5, 6, 7, 9]) g;

-- F9: el embudo no puede subir de un paso al siguiente.
DO $$
DECLARE
  v jsonb := public.consola_premium_kpis('inicio', '2001-01-01T00:00:00Z', '2001-01-08T00:00:00Z');
  v_embudo jsonb;
  v_pasos text[];
  v_n int[];
BEGIN
  SELECT s->'puntos' INTO v_embudo FROM jsonb_array_elements(v->'series') s WHERE s->>'id' = 'embudo';
  SELECT array_agg(p->>'x' ORDER BY o), array_agg((p->'valores'->0->>'valor')::int ORDER BY o)
  INTO v_pasos, v_n
  FROM jsonb_array_elements(v_embudo) WITH ORDINALITY AS e(p, o);
  IF v_pasos IS DISTINCT FROM ARRAY['Solicitud', 'Cotización', 'Aceptado', 'Completado', 'Pagado', 'Reseñado'] THEN
    RAISE EXCEPTION 'pasos del embudo inesperados: %', v_pasos;
  END IF;
  IF v_n IS DISTINCT FROM ARRAY[10, 7, 7, 7, 5, 4] THEN
    RAISE EXCEPTION 'embudo % (se esperaba 10, 7, 7, 7, 5, 4)', v_n;
  END IF;
  FOR i IN 2 .. array_length(v_n, 1) LOOP
    IF v_n[i] > v_n[i - 1] THEN
      RAISE EXCEPTION 'el paso % (%) supera al anterior % (%)', v_pasos[i], v_n[i], v_pasos[i - 1], v_n[i - 1];
    END IF;
  END LOOP;
END $$;

-- F10: la calificación promedio ignora las fichas sin reseñas (calificación 0).
DO $$
DECLARE
  v jsonb;
  v_prom numeric;
  v_esperado numeric;
BEGIN
  INSERT INTO public.trabajadores (id_usuario, calificacion, estado_verificacion)
  SELECT gen_random_uuid(), x, 'verificado' FROM unnest(ARRAY[0, 0, 0, 5, 4]::numeric[]) x;
  v := public.consola_premium_kpis('trabajadores', '2001-01-01T00:00:00Z', '2001-01-08T00:00:00Z');
  SELECT (k->>'valor')::numeric INTO v_prom FROM jsonb_array_elements(v->'kpis') k WHERE k->>'id' = 'nota';
  SELECT round(avg(calificacion) FILTER (WHERE calificacion > 0), 2) INTO v_esperado FROM public.trabajadores;
  IF v_prom IS DISTINCT FROM v_esperado THEN
    RAISE EXCEPTION 'calificación promedio % (se esperaba %, sin contar las fichas en 0)', v_prom, v_esperado;
  END IF;
  IF v_prom < 1 THEN
    RAISE EXCEPTION 'el promedio % incluye fichas sin reseñas', v_prom;
  END IF;
END $$;

ROLLBACK;
