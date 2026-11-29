-- Quita textos técnicos de la consola y deja descripciones de negocio en los indicadores.
-- No borra filas ni hace seeds: reemplaza public.consola_premium_kpis, public.consola_seguridad_vivo,
-- public.consola_ejecutar_prueba y public.consola_cron_salud, y actualiza solo umbrales_seguridad.descripcion.

CREATE OR REPLACE FUNCTION public.consola_premium_kpis-- Quita textos técnicos de la consola y deja descripciones de negocio en los indicadores.
-- No borra filas ni hace seeds: reemplaza public.consola_premium_kpis, public.consola_seguridad_vivo,
-- public.consola_ejecutar_prueba y public.consola_cron_salud, y actualiza solo umbrales_seguridad.descripcion.

(
  p_seccion text,
  p_desde timestamptz,
  p_hasta timestamptz
) RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_rol text := public.rol_consola();
  v_admin boolean;
  v_sec text := lower(btrim(coalesce(p_seccion, '')));
  v_kpis jsonb := '[]'::jsonb;
  v_series jsonb := '[]'::jsonb;
  v_desgloses jsonb := '[]'::jsonb;
  v_atencion jsonb := '[]'::jsonb;
  v_nota text := NULL;
  v_sin boolean := false;
  v_n bigint;
  v_n2 bigint;
  v_monto numeric;
  v_monto2 numeric;
  v_prom numeric;
  v_puntos jsonb;
BEGIN
  IF v_rol IS NULL THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF p_desde IS NULL OR p_hasta IS NULL OR p_hasta <= p_desde THEN
    RAISE EXCEPTION 'rango invalido';
  END IF;
  IF p_hasta - p_desde > interval '400 days' THEN
    RAISE EXCEPTION 'rango demasiado amplio';
  END IF;
  IF v_sec NOT IN (
    'inicio', 'pedidos', 'disputas', 'resenas', 'clientes', 'trabajadores',
    'verificaciones', 'pagos', 'soporte', 'notificaciones', 'seguridad',
    'reportes', 'auditoria', 'configuracion'
  ) THEN
    RAISE EXCEPTION 'seccion desconocida';
  END IF;

  v_admin := public.is_admin();

  IF v_sec IN ('inicio', 'reportes') THEN
    SELECT count(*) INTO v_n
    FROM public.trabajos t
    WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta;
    SELECT count(*) INTO v_n2
    FROM public.trabajos t
    WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      AND t.estado = 'completado';
    v_kpis := v_kpis || jsonb_build_array(
      public.consola_premium_item('pedidos', 'Pedidos del período', v_n, 'numero', 'Cantidad de pedidos creados en el período.', NULL),
      public.consola_premium_item('completados', 'Pedidos completados', v_n2, 'numero', 'Pedidos creados en el período que hoy están completados.', 'completado'),
      public.consola_premium_item(
        'finalizacion',
        'Tasa de finalización',
        CASE WHEN v_n = 0 THEN NULL ELSE round(100.0 * v_n2 / v_n, 1) END,
        'porcentaje',
        'Porcentaje de pedidos creados en el período que hoy están completados.',
        NULL
      )
    );
    IF v_admin THEN
      SELECT COALESCE(sum(round(p.monto)), 0), COALESCE(sum(public.comision_servicio_clp(p.monto)) FILTER (WHERE p.tipo_pago = 'principal'), 0)
      INTO v_monto, v_monto2
      FROM public.pagos p
      WHERE public.texto_a_timestamptz(p.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
        AND p.estado IN ('retenido', 'liberado');
      SELECT avg(c.puntaje) INTO v_prom
      FROM public.calificaciones c
      WHERE public.texto_a_timestamptz(c.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(c.creado_en::text) < p_hasta
        AND c.estado_revision IS DISTINCT FROM 'excluida';
      v_kpis := v_kpis || jsonb_build_array(
        public.consola_premium_item('gmv', 'Ingresos del período', v_monto, 'clp', 'Suma de los pagos retenidos o liberados en el período. No incluye reembolsos.', NULL),
        public.consola_premium_item('comision', 'Comisión ganada', v_monto2, 'clp', 'Suma de la comisión de los pagos principales retenidos o liberados en el período.', NULL),
        public.consola_premium_item('csat', 'Satisfacción promedio', v_prom, 'estrellas', 'Promedio de estrellas de las reseñas visibles creadas en el período.', NULL)
      );
    ELSE
      v_nota := 'Este perfil no muestra montos.';
    END IF;
    SELECT count(*) INTO v_n FROM public.disputas d WHERE public.disputa_esta_activa(d.estado);
    v_kpis := v_kpis || jsonb_build_array(
      public.consola_premium_item('disputas', 'Disputas abiertas', v_n, 'numero', 'Casos que siguen activos, de cualquier fecha: abiertos, en revisión, que requieren una persona o con reembolso pendiente.', 'abiertas')
    );
    v_sin := (SELECT count(*) FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta) = 0;

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', to_char(d::date, 'DD mon'),
      'valores', jsonb_build_array(
        jsonb_build_object('nombre', 'Pedidos', 'valor', COALESCE(s.n, 0)),
        jsonb_build_object('nombre', 'Completados', 'valor', COALESCE(s.c, 0))
      )
    ) ORDER BY d), '[]'::jsonb)
    INTO v_series
    FROM generate_series(
      (p_desde AT TIME ZONE 'America/Santiago')::date,
      ((p_hasta - interval '1 second') AT TIME ZONE 'America/Santiago')::date,
      interval '1 day'
    ) AS d
    LEFT JOIN (
      SELECT (public.texto_a_timestamptz(t.creado_en::text) AT TIME ZONE 'America/Santiago')::date AS dia,
             count(*) AS n,
             count(*) FILTER (WHERE t.estado = 'completado') AS c
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      GROUP BY 1
    ) s ON s.dia = d::date;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'pedidos_dia',
      'titulo', 'Pedidos por día',
      'tipo', 'linea',
      'ayuda', 'Pedidos creados cada día del período. Los completados usan el estado actual del pedido.',
      'puntos', v_series
    ));

    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', paso.nombre,
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Pedidos', 'valor', paso.n))
    ) ORDER BY paso.orden), '[]'::jsonb)
    INTO v_puntos
    FROM (
      SELECT 1 AS orden, 'Solicitud' AS nombre, count(*) AS n
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      UNION ALL
      SELECT 2, 'Cotización', count(*)
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        AND t.estado IN ('cotizacion_seleccionada', 'esperando_pago', 'aceptado', 'en_camino', 'en_curso', 'esperando_aprobacion_cliente', 'pausado_orden_cambio', 'completado')
      UNION ALL
      SELECT 3, 'Aceptado', count(*)
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        AND t.estado IN ('aceptado', 'en_camino', 'en_curso', 'esperando_aprobacion_cliente', 'pausado_orden_cambio', 'completado')
      UNION ALL
      SELECT 4, 'Completado', count(*)
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        AND t.estado = 'completado'
      UNION ALL
      -- Pagado = pago liberado al profesional de un pedido ya completado.
      -- Antes contaba también el pago retenido al reservar, que ocurre antes de aceptar,
      -- y el paso quedaba más alto que «Aceptado» y «Completado».
      SELECT 5, 'Pagado', count(DISTINCT t.id)
      FROM public.trabajos t
      JOIN public.pagos p ON p.id_trabajo = t.id
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        AND t.estado = 'completado'
        AND p.estado = 'liberado'
      UNION ALL
      SELECT 6, 'Reseñado', count(DISTINCT t.id)
      FROM public.trabajos t
      JOIN public.calificaciones c ON c.id_trabajo = t.id
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        AND c.estado_revision IS DISTINCT FROM 'excluida'
        AND t.estado = 'completado'
        AND EXISTS (
          SELECT 1 FROM public.pagos p
          WHERE p.id_trabajo = t.id AND p.estado = 'liberado'
        )
    ) paso;
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'embudo',
      'titulo', 'Embudo del pedido',
      'tipo', 'embudo',
      'ayuda', 'Cada paso cuenta pedidos creados en el período que también pasaron por los pasos anteriores. Pagado considera solo el pago liberado.',
      'puntos', v_puntos
    ));

    SELECT COALESCE(jsonb_agg(jsonb_build_object('etiqueta', fila.nombre, 'valor', fila.n) ORDER BY fila.n DESC), '[]'::jsonb)
    INTO v_desgloses
    FROM (
      SELECT COALESCE(c.nombre, 'Sin comuna') AS nombre, count(*) AS n
      FROM public.trabajos t
      LEFT JOIN public.comunas c ON c.id = t.id_comuna
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      GROUP BY 1
      ORDER BY count(*) DESC
      LIMIT 8
    ) fila;
    v_desgloses := jsonb_build_array(jsonb_build_object(
      'id', 'comunas',
      'titulo', 'Dónde se pidió',
      'filas', v_desgloses
    ));

    v_atencion := jsonb_build_array(
      jsonb_build_object(
        'etiqueta', 'Disputas abiertas',
        'valor', (SELECT count(*) FROM public.disputas d WHERE public.disputa_esta_activa(d.estado)),
        'ruta', '/disputas',
        'detalle', 'Incluye abierta y en revisión.'
      ),
      jsonb_build_object(
        'etiqueta', 'Verificaciones por revisar',
        'valor', (SELECT count(*) FROM public.trabajadores w WHERE w.estado_verificacion IN ('pendiente', 'en_revision')),
        'ruta', '/verificaciones',
        'detalle', 'Documentos que todavía no están aprobados.'
      )
    );
    IF v_admin THEN
      v_atencion := v_atencion || jsonb_build_array(jsonb_build_object(
        'etiqueta', 'Pagos fallidos',
        'valor', (
          SELECT count(*) FROM public.pagos p
          WHERE p.estado = 'fallido'
            AND public.texto_a_timestamptz(p.creado_en::text) >= p_desde
            AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
        ),
        'ruta', '/pagos',
        'detalle', 'Pagos del período que quedaron fallidos.'
      ));
    END IF;
  ELSIF v_sec = 'pedidos' THEN
    SELECT
      count(*),
      count(*) FILTER (WHERE t.estado IN ('aceptado', 'en_camino', 'en_curso', 'esperando_aprobacion_cliente', 'pausado_orden_cambio')),
      count(*) FILTER (WHERE t.estado = 'completado'),
      count(*) FILTER (WHERE t.estado IN ('cancelado', 'expirado', 'no_asistio'))
    INTO v_n, v_n2, v_monto, v_monto2
    FROM public.trabajos t
    WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta;
    v_sin := v_n = 0;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('total', 'Pedidos totales', v_n, 'numero', 'Cantidad de pedidos creados en el período.', NULL),
      public.consola_premium_item('curso', 'En curso', v_n2, 'numero', 'Pedidos del período que hoy están aceptados, en camino, en curso o esperando conformidad.', 'en_curso'),
      public.consola_premium_item('completados', 'Completados', v_monto, 'numero', 'Pedidos creados en el período que hoy están completados.', 'completado'),
      public.consola_premium_item('cancelados', 'Cancelados', CASE WHEN v_n = 0 THEN NULL ELSE round(100.0 * v_monto2 / v_n, 1) END, 'porcentaje', 'Porcentaje de pedidos del período que hoy están cancelados, expirados o no asistidos.', 'cancelado')
    );
    IF v_admin THEN
      SELECT avg(p.monto) INTO v_prom
      FROM public.pagos p
      JOIN public.trabajos t ON t.id = p.id_trabajo
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        AND p.estado IN ('retenido', 'liberado')
        AND p.monto > 0;
      v_kpis := v_kpis || jsonb_build_array(
        public.consola_premium_item('ticket', 'Ticket promedio', v_prom, 'clp', 'Promedio de los pagos retenidos o liberados de los pedidos del período.', NULL)
      );
    END IF;
    v_kpis := v_kpis || jsonb_build_array(
      -- Tiempo hasta aceptacion o termino: trabajos no guarda esas horas.
    );
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', fila.estado,
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Pedidos', 'valor', fila.n))
    ) ORDER BY fila.n DESC), '[]'::jsonb)
    INTO v_series
    FROM (
      SELECT t.estado, count(*) AS n
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      GROUP BY t.estado
    ) fila;
    v_series := jsonb_build_array(
      jsonb_build_object('id', 'estados', 'titulo', 'Pedidos por estado', 'tipo', 'barra', 'ayuda', 'Estado actual de los pedidos creados en el período.', 'puntos', v_series)
    );
    SELECT COALESCE(jsonb_agg(jsonb_build_object('etiqueta', left(fila.motivo, 48), 'valor', fila.n) ORDER BY fila.n DESC), '[]'::jsonb)
    INTO v_desgloses
    FROM (
      SELECT c.motivo, count(*) AS n
      FROM public.cancelaciones_trabajo c
      WHERE public.texto_a_timestamptz(c.cancelado_en::text) >= p_desde
        AND public.texto_a_timestamptz(c.cancelado_en::text) < p_hasta
      GROUP BY c.motivo
      ORDER BY count(*) DESC
      LIMIT 8
    ) fila;
    v_desgloses := jsonb_build_array(jsonb_build_object(
      'id', 'cancelaciones',
      'titulo', 'Por qué se canceló',
      'filas', v_desgloses
    ));
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', fila.etiqueta,
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Pedidos', 'valor', fila.n))
    ) ORDER BY fila.orden), '[]'::jsonb)
    INTO v_puntos
    FROM (
      SELECT
        extract(dow FROM public.texto_a_timestamptz(t.creado_en::text) AT TIME ZONE 'America/Santiago')::int AS orden,
        to_char(public.texto_a_timestamptz(t.creado_en::text) AT TIME ZONE 'America/Santiago', 'Dy') AS etiqueta,
        count(*) AS n
      FROM public.trabajos t
      WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      GROUP BY 1, 2
    ) fila;
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'semana',
      'titulo', 'Qué día se pide más',
      'tipo', 'barra',
      'ayuda', 'Pedidos del período agrupados por día de la semana, en horario de Chile.',
      'puntos', COALESCE(v_puntos, '[]'::jsonb)
    ));
  ELSIF v_sec = 'disputas' THEN
    SELECT
      count(*) FILTER (WHERE public.disputa_esta_activa(d.estado)),
      count(*) FILTER (WHERE d.estado = 'en_revision'),
      count(*) FILTER (WHERE d.estado = 'resuelta' AND public.texto_a_timestamptz(d.resuelta_en::text) >= p_desde AND public.texto_a_timestamptz(d.resuelta_en::text) < p_hasta)
    INTO v_n, v_n2, v_monto
    FROM public.disputas d;
    SELECT count(*) INTO v_monto2 FROM public.trabajos t
    WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('abiertas', 'Abiertas', v_n, 'numero', 'Disputas que siguen activas, de cualquier fecha, incluidas las abiertas y en revisión.', 'abiertas'),
      public.consola_premium_item('revision', 'En revisión', v_n2, 'numero', 'Disputas que hoy están en revisión, de cualquier fecha.', 'en_revision'),
      public.consola_premium_item('resueltas', 'Resueltas en el período', v_monto, 'numero', 'Disputas cerradas durante el período.', 'resuelta'),
      public.consola_premium_item(
        'tasa',
        'Tasa de disputa',
        CASE WHEN v_monto2 = 0 THEN NULL ELSE round(100.0 * (
          SELECT count(*) FROM public.disputas d
          WHERE public.texto_a_timestamptz(d.creado_en::text) >= p_desde
            AND public.texto_a_timestamptz(d.creado_en::text) < p_hasta
        ) / v_monto2, 1) END,
        'porcentaje',
        'Porcentaje de disputas abiertas en el período sobre los pedidos creados en el mismo período.',
        NULL
      )
    );
    SELECT count(*) FILTER (WHERE d.resuelta_en IS NOT NULL AND d.vence_en IS NOT NULL AND public.texto_a_timestamptz(d.resuelta_en::text) <= d.vence_en),
           count(*) FILTER (WHERE d.estado = 'resuelta' AND d.vence_en IS NOT NULL)
    INTO v_n, v_n2
    FROM public.disputas d
    WHERE d.estado = 'resuelta'
      AND public.texto_a_timestamptz(d.resuelta_en::text) >= p_desde
      AND public.texto_a_timestamptz(d.resuelta_en::text) < p_hasta;
    v_kpis := v_kpis || jsonb_build_array(
      public.consola_premium_item('sla', 'Dentro del plazo', CASE WHEN v_n2 = 0 THEN NULL ELSE round(100.0 * v_n / v_n2, 1) END, 'porcentaje', 'Porcentaje de disputas resueltas en el período que se cerraron en o antes de su fecha de vencimiento (solo las que tenían plazo).', NULL),
      public.consola_premium_item('horas', 'Horas promedio de resolución', (
        SELECT round(avg(extract(epoch FROM (public.texto_a_timestamptz(d.resuelta_en::text) - public.texto_a_timestamptz(d.creado_en::text))) / 3600.0), 1)
        FROM public.disputas d
        WHERE d.estado = 'resuelta'
          AND public.texto_a_timestamptz(d.resuelta_en::text) >= p_desde
          AND public.texto_a_timestamptz(d.resuelta_en::text) < p_hasta
      ), 'horas', 'Promedio de horas entre la apertura y el cierre de las disputas resueltas en el período.', NULL)
    );
    IF v_admin THEN
      SELECT COALESCE(sum(p.monto), 0) INTO v_prom
      FROM public.disputas d
      JOIN public.pagos p ON p.id_trabajo = d.id_trabajo
      WHERE public.disputa_esta_activa(d.estado)
        AND p.estado IN ('retenido', 'autorizado', 'pendiente');
      v_kpis := v_kpis || jsonb_build_array(
        public.consola_premium_item('monto', 'Plata en disputa', v_prom, 'clp', 'Suma de los pagos retenidos, autorizados o pendientes ligados a disputas que siguen activas.', NULL)
      );
    END IF;
    v_sin := (SELECT count(*) FROM public.disputas) = 0;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', fila.motivo,
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Casos', 'valor', fila.n))
    ) ORDER BY fila.n DESC), '[]'::jsonb)
    INTO v_series
    FROM (
      SELECT d.motivo, count(*) AS n
      FROM public.disputas d
      WHERE public.texto_a_timestamptz(d.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(d.creado_en::text) < p_hasta
      GROUP BY d.motivo
      ORDER BY count(*) DESC
      LIMIT 8
    ) fila;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'motivos', 'titulo', 'Motivos', 'tipo', 'barra',
      'ayuda', 'Motivo de las disputas abiertas en el período.', 'puntos', v_series
    ));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('etiqueta', fila.estado, 'valor', fila.n, 'filtro', fila.estado)), '[]'::jsonb)
    INTO v_desgloses
    FROM (
      SELECT d.estado, count(*) AS n FROM public.disputas d GROUP BY d.estado
    ) fila;
    v_desgloses := jsonb_build_array(jsonb_build_object('id', 'estados', 'titulo', 'Casos por estado', 'filas', v_desgloses));
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'resultado',
      'titulo', 'Cómo terminaron',
      'tipo', 'barra',
      'ayuda', 'Resoluciones escritas en el período, agrupadas por las primeras palabras.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', left(fila.resolucion, 32),
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Casos', 'valor', fila.n))
        ))
        FROM (
          SELECT COALESCE(NULLIF(left(d.resolucion, 32), ''), 'Sin texto') AS resolucion, count(*) AS n
          FROM public.disputas d
          WHERE d.estado = 'resuelta'
            AND public.texto_a_timestamptz(d.resuelta_en::text) >= p_desde
            AND public.texto_a_timestamptz(d.resuelta_en::text) < p_hasta
          GROUP BY 1
          ORDER BY count(*) DESC
          LIMIT 6
        ) fila
      ), '[]'::jsonb)
    ));
  ELSIF v_sec = 'resenas' THEN
    SELECT
      count(*),
      avg(c.puntaje),
      count(*) FILTER (WHERE c.puntaje >= 4),
      count(*) FILTER (WHERE c.puntaje <= 2)
    INTO v_n, v_prom, v_n2, v_monto
    FROM public.calificaciones c
    WHERE public.texto_a_timestamptz(c.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(c.creado_en::text) < p_hasta
      AND c.estado_revision IS DISTINCT FROM 'excluida';
    v_sin := v_n = 0;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('promedio', 'Calificación promedio', v_prom, 'estrellas', 'Promedio de estrellas de las reseñas visibles creadas en el período.', NULL),
      public.consola_premium_item('total', 'Total de reseñas', v_n, 'numero', 'Cantidad de reseñas visibles creadas en el período.', NULL),
      public.consola_premium_item('positivas', 'Positivas', CASE WHEN v_n = 0 THEN NULL ELSE round(100.0 * v_n2 / v_n, 1) END, 'porcentaje', 'Porcentaje de reseñas visibles del período con 4 o 5 estrellas.', 'positivas'),
      public.consola_premium_item('negativas', 'Negativas', CASE WHEN v_n = 0 THEN NULL ELSE round(100.0 * v_monto / v_n, 1) END, 'porcentaje', 'Porcentaje de reseñas visibles del período con 1 o 2 estrellas.', 'negativas'),
      public.consola_premium_item('csat', 'Satisfacción', CASE WHEN v_prom IS NULL THEN NULL ELSE round(100.0 * v_prom / 5, 1) END, 'porcentaje', 'Promedio de estrellas de las reseñas visibles del período, llevado a una escala de 0 a 100.', NULL)
    );
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', fila.dia,
      'valores', jsonb_build_array(
        jsonb_build_object('nombre', 'Positivas', 'valor', fila.pos),
        jsonb_build_object('nombre', 'Neutras', 'valor', fila.neu),
        jsonb_build_object('nombre', 'Negativas', 'valor', fila.neg)
      )
    ) ORDER BY fila.dia), '[]'::jsonb)
    INTO v_series
    FROM (
      SELECT to_char((public.texto_a_timestamptz(c.creado_en::text) AT TIME ZONE 'America/Santiago')::date, 'YYYY-MM-DD') AS dia,
             count(*) FILTER (WHERE c.puntaje >= 4) AS pos,
             count(*) FILTER (WHERE c.puntaje = 3) AS neu,
             count(*) FILTER (WHERE c.puntaje <= 2) AS neg
      FROM public.calificaciones c
      WHERE public.texto_a_timestamptz(c.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(c.creado_en::text) < p_hasta
        AND c.estado_revision IS DISTINCT FROM 'excluida'
      GROUP BY 1
    ) fila;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'sentimiento',
      'titulo', 'Positivas, neutras y negativas',
      'tipo', 'area',
      'ayuda', 'Clasificación de las reseñas del período según su nota de estrellas.',
      'puntos', v_series
    ));
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', fila.estrellas::text,
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Reseñas', 'valor', fila.n))
    ) ORDER BY fila.estrellas), '[]'::jsonb)
    INTO v_puntos
    FROM (
      SELECT g.estrellas, count(c.id) AS n
      FROM generate_series(1, 5) AS g(estrellas)
      LEFT JOIN public.calificaciones c
        ON c.puntaje = g.estrellas
       AND public.texto_a_timestamptz(c.creado_en::text) >= p_desde
       AND public.texto_a_timestamptz(c.creado_en::text) < p_hasta
       AND c.estado_revision IS DISTINCT FROM 'excluida'
      GROUP BY g.estrellas
    ) fila;
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'estrellas',
      'titulo', 'Distribución de estrellas',
      'tipo', 'barra',
      'ayuda', 'Cantidad de reseñas visibles del período en cada nota de estrellas.',
      'puntos', COALESCE(v_puntos, '[]'::jsonb)
    ));
    SELECT COALESCE(jsonb_agg(jsonb_build_object('etiqueta', fila.tema, 'valor', fila.n, 'filtro', fila.tema) ORDER BY fila.n DESC), '[]'::jsonb)
    INTO v_desgloses
    FROM (
      SELECT tema.tema, count(*) AS n
      FROM public.calificaciones c
      CROSS JOIN LATERAL jsonb_array_elements_text(public.consola_premium_clasificar(c.puntaje, c.comentario) -> 'temas') AS tema(tema)
      WHERE public.texto_a_timestamptz(c.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(c.creado_en::text) < p_hasta
        AND c.estado_revision IS DISTINCT FROM 'excluida'
      GROUP BY tema.tema
    ) fila;
    v_desgloses := jsonb_build_array(jsonb_build_object(
      'id', 'temas',
      'titulo', 'Temas en los comentarios',
      'filas', v_desgloses
    ));
    v_nota := NULL;
  ELSIF v_sec = 'clientes' THEN
    SELECT count(*) INTO v_n FROM public.perfiles p WHERE p.rol = 'usuario';
    SELECT count(*) INTO v_n2 FROM public.perfiles p
    WHERE p.rol = 'usuario'
      AND public.texto_a_timestamptz(p.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta;
    SELECT count(DISTINCT t.id_usuario) INTO v_monto
    FROM public.trabajos t
    WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_hasta - interval '30 days'
      AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('total', 'Clientes', v_n, 'numero', 'Total de cuentas con rol de cliente, de cualquier fecha.', NULL),
      public.consola_premium_item('nuevos', 'Nuevos en el período', v_n2, 'numero', 'Cuentas de cliente creadas en el período.', NULL),
      public.consola_premium_item('activos', 'Activos en 30 días', v_monto, 'numero', 'Clientes distintos que hicieron al menos un pedido en los 30 días previos al fin del período.', NULL),
      public.consola_premium_item('disputas', 'Clientes con disputas', (
        SELECT count(DISTINCT t.id_usuario)
        FROM public.disputas d
        JOIN public.trabajos t ON t.id = d.id_trabajo
        WHERE public.texto_a_timestamptz(d.creado_en::text) >= p_desde
          AND public.texto_a_timestamptz(d.creado_en::text) < p_hasta
      ), 'numero', 'Clientes distintos con una disputa abierta o cerrada en el período.', NULL),
      public.consola_premium_item('retencion', 'Clientes que volvieron', (
        WITH pedidos AS (
          SELECT DISTINCT t.id_usuario
          FROM public.trabajos t
          WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
            AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
        )
        SELECT CASE WHEN count(*) = 0 THEN NULL
          ELSE round(100.0 * count(*) FILTER (
            WHERE EXISTS (
              SELECT 1 FROM public.trabajos t2
              WHERE t2.id_usuario = pedidos.id_usuario
                AND public.texto_a_timestamptz(t2.creado_en::text) < p_desde
            )
          ) / count(*), 1) END
        FROM pedidos
      ), 'porcentaje', 'Porcentaje de clientes con pedido en el período que ya habían pedido antes.', NULL)
    );
    v_sin := v_n = 0;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', to_char(d::date, 'DD mon'),
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Altas', 'valor', COALESCE(s.n, 0)))
    ) ORDER BY d), '[]'::jsonb)
    INTO v_series
    FROM generate_series(
      (p_desde AT TIME ZONE 'America/Santiago')::date,
      ((p_hasta - interval '1 second') AT TIME ZONE 'America/Santiago')::date,
      interval '1 day'
    ) AS d
    LEFT JOIN (
      SELECT (public.texto_a_timestamptz(p.creado_en::text) AT TIME ZONE 'America/Santiago')::date AS dia, count(*) AS n
      FROM public.perfiles p
      WHERE p.rol = 'usuario'
        AND public.texto_a_timestamptz(p.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
      GROUP BY 1
    ) s ON s.dia = d::date;
    v_series := jsonb_build_array(
      jsonb_build_object('id', 'altas', 'titulo', 'Clientes nuevos', 'tipo', 'linea', 'ayuda', 'Cuentas de cliente creadas cada día del período.', 'puntos', v_series),
      jsonb_build_object('id', 'frecuencia', 'titulo', 'Cuántas veces pidieron', 'tipo', 'barra', 'ayuda', 'Clientes agrupados según cuántos pedidos hicieron en el período.', 'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.veces::text || ' pedidos',
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Clientes', 'valor', fila.n))
        ))
        FROM (
          SELECT veces, count(*) AS n FROM (
            SELECT count(*) AS veces
            FROM public.trabajos t
            WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
              AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
            GROUP BY t.id_usuario
          ) g GROUP BY veces
        ) fila
      ), '[]'::jsonb))
    );
    v_desgloses := '[]'::jsonb;
  ELSIF v_sec = 'trabajadores' THEN
    SELECT
      count(*) FILTER (WHERE w.estado_verificacion = 'verificado'),
      count(*),
      -- Solo trabajadores con nota: el 0 de quien aún no tiene reseñas bajaba el promedio.
      avg(w.calificacion) FILTER (WHERE w.calificacion > 0)
    INTO v_n, v_n2, v_prom
    FROM public.trabajadores w;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('activos', 'Verificados', v_n, 'numero', 'Trabajadores con la verificación de documentos aprobada.', 'verificado'),
      public.consola_premium_item('total', 'Trabajadores', v_n2, 'numero', 'Total de fichas de trabajador, en cualquier estado.', NULL),
      public.consola_premium_item('porcentaje', 'Porcentaje verificado', CASE WHEN v_n2 = 0 THEN NULL ELSE round(100.0 * v_n / v_n2, 1) END, 'porcentaje', 'Porcentaje de trabajadores con verificación aprobada sobre el total de fichas.', NULL),
      public.consola_premium_item('nota', 'Calificación promedio', v_prom, 'estrellas', 'Promedio de calificación de los trabajadores que ya tienen al menos una reseña.', NULL)
    );
    v_sin := v_n2 = 0;
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
      'x', fila.profesion,
      'valores', jsonb_build_array(jsonb_build_object('nombre', 'Trabajadores', 'valor', fila.n))
    ) ORDER BY fila.n DESC), '[]'::jsonb)
    INTO v_series
    FROM (
      SELECT COALESCE(NULLIF(w.profesion, ''), 'Sin oficio') AS profesion, count(*) AS n
      FROM public.trabajadores w
      GROUP BY 1
      ORDER BY count(*) DESC
      LIMIT 8
    ) fila;
    v_series := jsonb_build_array(
      jsonb_build_object('id', 'oficio', 'titulo', 'Oferta por oficio', 'tipo', 'barra', 'ayuda', 'Cantidad de trabajadores en cada oficio.', 'puntos', v_series),
      jsonb_build_object('id', 'verificacion', 'titulo', 'Estado de verificación', 'tipo', 'barra', 'ayuda', 'Estado actual de la cola de verificación de documentos.', 'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.estado,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Personas', 'valor', fila.n))
        ))
        FROM (
          SELECT w.estado_verificacion AS estado, count(*) AS n
          FROM public.trabajadores w
          GROUP BY w.estado_verificacion
        ) fila
      ), '[]'::jsonb))
    );
    v_desgloses := '[]'::jsonb;
  ELSIF v_sec = 'verificaciones' THEN
    SELECT
      count(*) FILTER (WHERE w.estado_verificacion IN ('pendiente', 'en_revision')),
      count(*) FILTER (WHERE w.estado_verificacion = 'verificado'),
      count(*) FILTER (WHERE w.estado_verificacion = 'rechazado')
    INTO v_n, v_n2, v_monto
    FROM public.trabajadores w;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('pendientes', 'Por revisar', v_n, 'numero', 'Verificaciones que hoy están pendientes o en revisión.', 'en_revision'),
      public.consola_premium_item('aprobados', 'Aprobados', CASE WHEN (v_n2 + v_monto) = 0 THEN NULL ELSE round(100.0 * v_n2 / (v_n2 + v_monto), 1) END, 'porcentaje', 'Porcentaje de verificaciones aprobadas sobre el total de aprobadas y rechazadas.', 'verificado')
    );
    v_sin := v_n = 0 AND v_n2 = 0;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'cola',
      'titulo', 'Cola de documentos',
      'tipo', 'barra',
      'ayuda', 'Estado actual de las verificaciones de documentos.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.estado,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Personas', 'valor', fila.n))
        ))
        FROM (
          SELECT w.estado_verificacion AS estado, count(*) AS n
          FROM public.trabajadores w
          GROUP BY w.estado_verificacion
        ) fila
      ), '[]'::jsonb)
    ), jsonb_build_object(
      'id', 'resultado',
      'titulo', 'Aprobados y rechazados',
      'tipo', 'barra',
      'ayuda', 'Resultado acumulado de las verificaciones de documentos.',
      'puntos', jsonb_build_array(
        jsonb_build_object('x', 'Por revisar', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Personas', 'valor', v_n))),
        jsonb_build_object('x', 'Aprobados', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Personas', 'valor', v_n2))),
        jsonb_build_object('x', 'Rechazados', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Personas', 'valor', v_monto)))
      )
    ));
    v_desgloses := '[]'::jsonb;
    v_nota := NULL;
  ELSIF v_sec = 'pagos' THEN
    IF NOT v_admin THEN
      v_nota := 'Este perfil no muestra montos.';
    ELSE
      SELECT COALESCE(sum(round(p.monto)), 0) INTO v_monto
      FROM public.pagos p
      WHERE public.texto_a_timestamptz(p.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
        AND p.estado IN ('retenido', 'liberado');
      SELECT COALESCE(sum(public.comision_servicio_clp(p.monto)), 0) INTO v_monto2
      FROM public.pagos p
      WHERE public.texto_a_timestamptz(p.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
        AND p.tipo_pago = 'principal'
        AND p.estado IN ('retenido', 'liberado');
      SELECT COALESCE(sum(round(p.monto)), 0) INTO v_n FROM public.pagos p WHERE p.estado = 'retenido';
      SELECT COALESCE(sum(round(p.monto)), 0) INTO v_n2
      FROM public.pagos p
      WHERE p.estado = 'reembolsado'
        AND public.texto_a_timestamptz(COALESCE(p.reembolsado_en, p.creado_en)::text) >= p_desde
        AND public.texto_a_timestamptz(COALESCE(p.reembolsado_en, p.creado_en)::text) < p_hasta;
      SELECT count(*) INTO v_prom FROM public.pagos p
      WHERE p.estado = 'fallido'
        AND public.texto_a_timestamptz(p.creado_en::text) >= p_desde
        AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta;
      v_kpis := jsonb_build_array(
        public.consola_premium_item('gmv', 'Ingresos', v_monto, 'clp', 'Suma de los pagos retenidos o liberados en el período.', NULL),
        public.consola_premium_item('comision', 'Comisión', v_monto2, 'clp', 'Suma de la comisión de los pagos principales retenidos o liberados en el período.', NULL),
        public.consola_premium_item('pendiente', 'Plata pendiente de pagar', v_n, 'clp', 'Suma de los pagos que siguen retenidos, aunque correspondan a otro período.', NULL),
        public.consola_premium_item('reembolsos', 'Reembolsos', v_n2, 'clp', 'Suma del dinero devuelto en el período.', NULL),
        public.consola_premium_item('fallidos', 'Pagos fallidos', v_prom, 'numero', 'Cantidad de intentos de pago del período que quedaron fallidos.', 'fallido')
      );
      v_sin := v_monto = 0 AND v_prom = 0;
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'x', to_char(d::date, 'DD mon'),
        'valores', jsonb_build_array(jsonb_build_object('nombre', 'Ingresos', 'valor', COALESCE(s.monto, 0)))
      ) ORDER BY d), '[]'::jsonb)
      INTO v_series
      FROM generate_series(
        (p_desde AT TIME ZONE 'America/Santiago')::date,
        ((p_hasta - interval '1 second') AT TIME ZONE 'America/Santiago')::date,
        interval '1 day'
      ) AS d
      LEFT JOIN (
        SELECT (public.texto_a_timestamptz(p.creado_en::text) AT TIME ZONE 'America/Santiago')::date AS dia,
               sum(round(p.monto)) AS monto
        FROM public.pagos p
        WHERE p.estado IN ('retenido', 'liberado')
          AND public.texto_a_timestamptz(p.creado_en::text) >= p_desde
          AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
        GROUP BY 1
      ) s ON s.dia = d::date;
      v_series := jsonb_build_array(
        jsonb_build_object('id', 'ingresos', 'titulo', 'Ingresos por día', 'tipo', 'linea', 'ayuda', 'Pagos retenidos o liberados de cada día del período.', 'puntos', v_series),
        jsonb_build_object('id', 'estados', 'titulo', 'Pagos por estado', 'tipo', 'barra', 'ayuda', 'Cantidad de pagos creados en el período, agrupados por su estado actual.', 'puntos', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'x', fila.estado,
            'valores', jsonb_build_array(jsonb_build_object('nombre', 'Pagos', 'valor', fila.n))
          ))
          FROM (
            SELECT p.estado, count(*) AS n
            FROM public.pagos p
            WHERE public.texto_a_timestamptz(p.creado_en::text) >= p_desde
              AND public.texto_a_timestamptz(p.creado_en::text) < p_hasta
            GROUP BY p.estado
          ) fila
        ), '[]'::jsonb))
      );
    END IF;
    v_desgloses := '[]'::jsonb;
  ELSIF v_sec = 'soporte' THEN
    SELECT
      count(*) FILTER (WHERE COALESCE(t.estado, 'pendiente') IS DISTINCT FROM 'resuelto'),
      count(*) FILTER (WHERE t.estado = 'resuelto')
    INTO v_n, v_n2
    FROM public.tickets_soporte t;
    SELECT count(*) INTO v_monto FROM public.reportes r WHERE r.estado = 'pendiente';
    v_kpis := jsonb_build_array(
      public.consola_premium_item('abiertos', 'Tickets sin cerrar', v_n, 'numero', 'Tickets de soporte que hoy no están resueltos.', NULL),
      public.consola_premium_item('resueltos', 'Tickets resueltos', v_n2, 'numero', 'Tickets de soporte que hoy están resueltos.', NULL),
      public.consola_premium_item('reportes', 'Reportes por ver', v_monto, 'numero', 'Reportes de abuso que todavía están pendientes.', NULL),
      public.consola_premium_item('primera', 'Primera respuesta', (
        SELECT round(avg(extract(epoch FROM (m.minimo - public.texto_a_timestamptz(t.creado_en::text))) / 3600.0), 1)
        FROM public.tickets_soporte t
        JOIN (
          SELECT id_ticket, min(creado_en) AS minimo
          FROM public.ticket_mensajes
          GROUP BY id_ticket
        ) m ON m.id_ticket = t.id
        WHERE public.texto_a_timestamptz(t.creado_en::text) >= p_desde
          AND public.texto_a_timestamptz(t.creado_en::text) < p_hasta
      ), 'horas', 'Promedio de horas entre la apertura del ticket y el primer mensaje del hilo, para tickets del período.', NULL)
    );
    v_sin := v_n = 0 AND v_monto = 0;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'tickets',
      'titulo', 'Tickets por estado',
      'tipo', 'barra',
      'ayuda', 'Estado actual de los tickets de soporte.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.estado,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Tickets', 'valor', fila.n))
        ))
        FROM (
          SELECT COALESCE(t.estado, 'pendiente') AS estado, count(*) AS n
          FROM public.tickets_soporte t
          GROUP BY 1
        ) fila
      ), '[]'::jsonb)
    ));
    v_desgloses := '[]'::jsonb;
    v_nota := NULL;
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'reportes',
      'titulo', 'Reportes por estado',
      'tipo', 'barra',
      'ayuda', 'Reportes de abuso informados por las personas.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.estado,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Reportes', 'valor', fila.n))
        ))
        FROM (
          SELECT r.estado, count(*) AS n
          FROM public.reportes r
          GROUP BY r.estado
        ) fila
      ), '[]'::jsonb)
    ));
  ELSIF v_sec = 'notificaciones' THEN
    SELECT count(*), count(*) FILTER (WHERE n.leido = 0)
    INTO v_n, v_n2
    FROM public.notificaciones n
    WHERE public.texto_a_timestamptz(n.creado_en::text) >= p_desde
      AND public.texto_a_timestamptz(n.creado_en::text) < p_hasta;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('enviadas', 'Avisos del período', v_n, 'numero', 'Cantidad de avisos creados en el período.', NULL),
      public.consola_premium_item('sin_leer', 'Sin leer', v_n2, 'numero', 'Avisos creados en el período que aún no se marcaron como leídos.', NULL),
      public.consola_premium_item('lectura', 'Tasa de lectura', CASE WHEN v_n = 0 THEN NULL ELSE round(100.0 * (v_n - v_n2) / v_n, 1) END, 'porcentaje', 'Porcentaje de avisos del período marcados como leídos en la aplicación.', NULL)
    );
    v_sin := v_n = 0;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'tipos',
      'titulo', 'Avisos por tipo',
      'tipo', 'barra',
      'ayuda', 'Avisos del período agrupados por tipo.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.tipo,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Avisos', 'valor', fila.n))
        ))
        FROM (
          SELECT n.tipo, count(*) AS n
          FROM public.notificaciones n
          WHERE public.texto_a_timestamptz(n.creado_en::text) >= p_desde
            AND public.texto_a_timestamptz(n.creado_en::text) < p_hasta
          GROUP BY n.tipo
        ) fila
      ), '[]'::jsonb)
    ));
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'lectura',
      'titulo', 'Leídos y sin leer',
      'tipo', 'barra',
      'ayuda', 'Lectura de los avisos dentro de la aplicación, en el período.',
      'puntos', jsonb_build_array(
        jsonb_build_object('x', 'Sin leer', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Avisos', 'valor', v_n2))),
        jsonb_build_object('x', 'Leídos', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Avisos', 'valor', GREATEST(v_n - v_n2, 0))))
      )
    ));
    v_desgloses := '[]'::jsonb;
  ELSIF v_sec = 'seguridad' THEN
    IF NOT v_admin THEN
      v_nota := 'El detalle de seguridad queda reservado a la administración.';
    ELSE
      SELECT
        count(*) FILTER (WHERE i.estado = 'abierto' AND i.severidad = 'alta'),
        count(*) FILTER (WHERE i.estado = 'abierto' AND i.severidad = 'media'),
        count(*) FILTER (WHERE i.estado = 'abierto' AND i.severidad = 'baja')
      INTO v_n, v_n2, v_monto
      FROM public.incidentes_seguridad i;
      SELECT count(*) INTO v_prom
      FROM public.eventos_acceso e
      WHERE e.tipo = 'login_fallido'
        AND e.creado_en >= p_desde
        AND e.creado_en < p_hasta;
      v_kpis := jsonb_build_array(
        public.consola_premium_item('alta', 'Alertas altas', v_n, 'numero', 'Incidentes de seguridad abiertos con severidad alta.', NULL),
        public.consola_premium_item('media', 'Alertas medias', v_n2, 'numero', 'Incidentes de seguridad abiertos con severidad media.', NULL),
        public.consola_premium_item('baja', 'Alertas bajas', v_monto, 'numero', 'Incidentes de seguridad abiertos con severidad baja.', NULL),
        public.consola_premium_item('fallidos', 'Inicios fallidos', v_prom, 'numero', 'Intentos de acceso fallidos a la consola durante el período.', NULL)
      );
      v_sin := v_n = 0 AND v_prom = 0;
      v_series := jsonb_build_array(
        jsonb_build_object('id', 'severidad', 'titulo', 'Alertas abiertas', 'tipo', 'barra', 'ayuda', 'Incidentes de seguridad que siguen abiertos, agrupados por severidad.', 'puntos', jsonb_build_array(
          jsonb_build_object('x', 'Alta', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Alertas', 'valor', v_n))),
          jsonb_build_object('x', 'Media', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Alertas', 'valor', v_n2))),
          jsonb_build_object('x', 'Baja', 'valores', jsonb_build_array(jsonb_build_object('nombre', 'Alertas', 'valor', v_monto)))
        )),
        jsonb_build_object('id', 'tipos', 'titulo', 'Tipos de incidente', 'tipo', 'barra', 'ayuda', 'Incidentes registrados en el período, agrupados por tipo.', 'puntos', COALESCE((
          SELECT jsonb_agg(jsonb_build_object(
            'x', fila.tipo,
            'valores', jsonb_build_array(jsonb_build_object('nombre', 'Incidentes', 'valor', fila.n))
          ))
          FROM (
            SELECT i.tipo, count(*) AS n
            FROM public.incidentes_seguridad i
            WHERE i.creado_en >= p_desde AND i.creado_en < p_hasta
            GROUP BY i.tipo
          ) fila
        ), '[]'::jsonb))
      );
    END IF;
    v_desgloses := '[]'::jsonb;
  ELSIF v_sec = 'auditoria' THEN
    SELECT count(*) INTO v_n
    FROM public.auditoria_consola a
    WHERE a.creado_en >= p_desde AND a.creado_en < p_hasta;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('eventos', 'Hechos registrados', v_n, 'numero', 'Cantidad de hechos registrados en la bitácora durante el período.', NULL),
      public.consola_premium_item('personas', 'Personas que actuaron', (
        SELECT count(DISTINCT a.id_actor) FROM public.auditoria_consola a
        WHERE a.creado_en >= p_desde AND a.creado_en < p_hasta
      ), 'numero', 'Personas distintas que registraron una acción en la bitácora durante el período.', NULL),
      public.consola_premium_item('acciones', 'Tipos de acción', (
        SELECT count(DISTINCT a.accion) FROM public.auditoria_consola a
        WHERE a.creado_en >= p_desde AND a.creado_en < p_hasta
      ), 'numero', 'Cantidad de tipos de acción distintos registrados en la bitácora durante el período.', NULL)
    );
    v_sin := v_n = 0;
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'acciones',
      'titulo', 'Qué se hizo',
      'tipo', 'barra',
      'ayuda', 'Acciones de la bitácora durante el período, agrupadas por tipo.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.accion,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Hechos', 'valor', fila.n))
        ) ORDER BY fila.n DESC)
        FROM (
          SELECT a.accion::text AS accion, count(*) AS n
          FROM public.auditoria_consola a
          WHERE a.creado_en >= p_desde AND a.creado_en < p_hasta
          GROUP BY a.accion
        ) fila
      ), '[]'::jsonb)
    ));
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'roles',
      'titulo', 'Quién actuó',
      'tipo', 'barra',
      'ayuda', 'Acciones de la bitácora durante el período, agrupadas por el rol de quien las hizo.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.rol,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Hechos', 'valor', fila.n))
        ))
        FROM (
          SELECT COALESCE(a.rol_actor, 'sin rol') AS rol, count(*) AS n
          FROM public.auditoria_consola a
          WHERE a.creado_en >= p_desde AND a.creado_en < p_hasta
          GROUP BY a.rol_actor
        ) fila
      ), '[]'::jsonb)
    ));
    v_desgloses := '[]'::jsonb;
  ELSIF v_sec = 'configuracion' THEN
    SELECT count(*) INTO v_n FROM public.app_config;
    SELECT count(*) INTO v_n2 FROM public.comunas c WHERE c.activa = 1;
    v_kpis := jsonb_build_array(
      public.consola_premium_item('ajustes', 'Ajustes guardados', v_n, 'numero', 'Cantidad de ajustes visibles para la administración.', NULL),
      public.consola_premium_item('comunas', 'Comunas habilitadas', v_n2, 'numero', 'Cantidad de comunas marcadas como activas.', NULL)
    );
    v_series := jsonb_build_array(jsonb_build_object(
      'id', 'banderas',
      'titulo', 'Interruptores',
      'tipo', 'barra',
      'ayuda', 'Ajustes que encienden o apagan una función.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.estado,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Banderas', 'valor', fila.n))
        ))
        FROM (
          SELECT CASE WHEN b.habilitada = 1 THEN 'Activas' ELSE 'Apagadas' END AS estado, count(*) AS n
          FROM public.banderas_funcionalidad b
          GROUP BY 1
        ) fila
      ), '[]'::jsonb)
    ));
    v_series := v_series || jsonb_build_array(jsonb_build_object(
      'id', 'servicios',
      'titulo', 'Servicios del catálogo',
      'tipo', 'barra',
      'ayuda', 'Servicios agrupados según estén activos o inactivos.',
      'puntos', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'x', fila.estado,
          'valores', jsonb_build_array(jsonb_build_object('nombre', 'Servicios', 'valor', fila.n))
        ))
        FROM (
          SELECT CASE WHEN s.activo = 1 THEN 'Activos' ELSE 'Inactivos' END AS estado, count(*) AS n
          FROM public.servicios s
          GROUP BY 1
        ) fila
      ), '[]'::jsonb)
    ));
    v_desgloses := '[]'::jsonb;
    v_nota := NULL;
  END IF;

  SELECT COALESCE(jsonb_agg(elem), '[]'::jsonb)
  INTO v_kpis
  FROM jsonb_array_elements(COALESCE(v_kpis, '[]'::jsonb)) elem
  WHERE jsonb_typeof(elem->'valor') = 'number';

  RETURN jsonb_build_object(
    'seccion', v_sec,
    'fuente', 'sql',
    'sin_movimiento', v_sin,
    'sin_permiso', false,
    'nota', v_nota,
    'kpis', v_kpis,
    'series', v_series,
    'desgloses', v_desgloses,
    'atencion', v_atencion
  );
END;
$$;

REVOKE ALL ON FUNCTION public.consola_premium_kpis(text, timestamptz, timestamptz) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.consola_premium_kpis(text, timestamptz, timestamptz) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.consola_seguridad_vivo()
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'public', 'auth'
AS $$
DECLARE
  v_logins integer := 0;
  v_extra integer := 0;
  v_ventana_login integer := 15;
  v_umbral_login integer := 5;
  v_errores integer := 0;
  v_ventana_err integer := 15;
  v_umbral_err integer := 10;
  v_disputas integer := 0;
  v_ventana_dis integer := 60;
  v_umbral_dis integer := 8;
  v_altas integer := 0;
  v_ventana_altas integer := 60;
  v_umbral_altas integer := 20;
  v_viejos integer := 0;
  v_umbral_viejos integer := 5;
  v_ventana_viejos integer := 10080;
  v_umbral_reportes integer := 3;
  v_auth jsonb := '[]'::jsonb;
  v_mfa jsonb := '[]'::jsonb;
  v_sesiones jsonb := '[]'::jsonb;
  v_reportes jsonb := '[]'::jsonb;
  v_rls jsonb := '[]'::jsonb;
  v_incidentes jsonb := '[]'::jsonb;
  v_umbrales jsonb := '[]'::jsonb;
  v_turnstile text := NULL;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  SELECT valor, ventana_minutos INTO v_umbral_login, v_ventana_login
  FROM public.umbrales_seguridad WHERE clave = 'logins_fallidos';
  SELECT valor, ventana_minutos INTO v_umbral_err, v_ventana_err
  FROM public.umbrales_seguridad WHERE clave = 'errores_app';
  SELECT valor, ventana_minutos INTO v_umbral_dis, v_ventana_dis
  FROM public.umbrales_seguridad WHERE clave = 'disputas_nuevas';
  SELECT valor, ventana_minutos INTO v_umbral_altas, v_ventana_altas
  FROM public.umbrales_seguridad WHERE clave = 'altas';
  SELECT valor, ventana_minutos INTO v_umbral_viejos, v_ventana_viejos
  FROM public.umbrales_seguridad WHERE clave = 'pagos_retenidos_viejos';
  SELECT valor INTO v_umbral_reportes
  FROM public.umbrales_seguridad WHERE clave = 'reportes_usuario';

  SELECT count(*) INTO v_logins
  FROM public.eventos_acceso e
  WHERE e.tipo = 'login_fallido'
    AND e.creado_en > now() - make_interval(mins => v_ventana_login);

  IF to_regclass('auth.audit_log_entries') IS NOT NULL THEN
    BEGIN
      EXECUTE $q$
        SELECT count(*)::int
        FROM auth.audit_log_entries a
        WHERE a.created_at > now() - make_interval(mins => $1)
          AND (
            coalesce(a.payload->>'action', '') IN ('user_login_failed', 'login_failed')
            OR (
              coalesce(a.payload->>'action', '') = 'login'
              AND (a.payload ? 'error' OR coalesce(a.payload->>'level', '') = 'error')
            )
          )
      $q$ INTO v_extra USING v_ventana_login;
      v_logins := v_logins + COALESCE(v_extra, 0);
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
    BEGIN
      EXECUTE $q$
        SELECT coalesce(jsonb_agg(jsonb_build_object(
          'cuando', s.created_at,
          'accion', s.accion,
          'correo', public.enmascarar_correo(s.correo),
          'ip', left(coalesce(s.ip, ''), 64)
        ) ORDER BY s.created_at DESC), '[]'::jsonb)
        FROM (
          SELECT
            a.created_at,
            coalesce(a.payload->>'action', '') AS accion,
            coalesce(a.payload->>'actor_username', a.payload->>'actor_name', '') AS correo,
            a.ip_address::text AS ip
          FROM auth.audit_log_entries a
          WHERE a.created_at > now() - interval '24 hours'
          ORDER BY a.created_at DESC
          LIMIT 30
        ) s
      $q$ INTO v_auth;
    EXCEPTION WHEN OTHERS THEN
      v_auth := '[]'::jsonb;
    END;
  END IF;

  IF to_regclass('auth.mfa_factors') IS NOT NULL THEN
    BEGIN
      EXECUTE $q$
        SELECT coalesce(jsonb_agg(jsonb_build_object(
          'tipo', f.factor_type,
          'estado', f.status,
          'cuando', f.updated_at,
          'usuario', f.user_id
        ) ORDER BY f.updated_at DESC), '[]'::jsonb)
        FROM (
          SELECT factor_type, status, updated_at, user_id
          FROM auth.mfa_factors
          WHERE updated_at > now() - interval '24 hours'
          ORDER BY updated_at DESC
          LIMIT 20
        ) f
      $q$ INTO v_mfa;
    EXCEPTION WHEN OTHERS THEN
      v_mfa := '[]'::jsonb;
    END;
  END IF;

  IF to_regclass('auth.sessions') IS NOT NULL THEN
    BEGIN
      EXECUTE $q$
        SELECT coalesce(jsonb_agg(jsonb_build_object(
          'nombre', s.nombre,
          'rol', s.rol,
          'cuando', s.created_at,
          'aal', s.aal,
          'usuario', s.user_id
        ) ORDER BY s.created_at DESC), '[]'::jsonb)
        FROM (
          SELECT p.nombre, p.rol, ses.created_at, ses.aal, ses.user_id
          FROM auth.sessions ses
          JOIN public.perfiles p ON p.id = ses.user_id
          WHERE p.rol IN ('administrador', 'soporte', 'qa')
            AND ses.created_at > now() - interval '24 hours'
          ORDER BY ses.created_at DESC
          LIMIT 20
        ) s
      $q$ INTO v_sesiones;
    EXCEPTION WHEN OTHERS THEN
      v_sesiones := '[]'::jsonb;
    END;
  END IF;

  SELECT count(*) INTO v_errores
  FROM public.registros_error_app e
  WHERE public.texto_a_timestamptz(e.creado_en::text) > now() - make_interval(mins => v_ventana_err);

  SELECT count(*) INTO v_disputas
  FROM public.disputas d
  WHERE public.disputa_esta_activa(d.estado)
    AND public.texto_a_timestamptz(d.creado_en::text) > now() - make_interval(mins => v_ventana_dis);

  SELECT count(*) INTO v_altas
  FROM public.perfiles p
  WHERE public.texto_a_timestamptz(p.creado_en::text) > now() - make_interval(mins => v_ventana_altas);

  SELECT count(*) INTO v_viejos
  FROM public.pagos p
  WHERE p.estado = 'retenido'
    AND public.texto_a_timestamptz(p.creado_en::text) < now() - make_interval(mins => v_ventana_viejos);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'usuario', g.id_usuario_reportado,
    'cantidad', g.n
  )), '[]'::jsonb)
  INTO v_reportes
  FROM (
    SELECT r.id_usuario_reportado, count(*) AS n
    FROM public.reportes r
    WHERE public.texto_a_timestamptz(r.creado_en::text) > now() - interval '1 day'
    GROUP BY r.id_usuario_reportado
    HAVING count(*) >= v_umbral_reportes
    ORDER BY count(*) DESC
    LIMIT 20
  ) g;

  SELECT coalesce(jsonb_agg(t.nombre), '[]'::jsonb)
  INTO v_rls
  FROM (
    SELECT n.nspname || '.' || c.relname AS nombre
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity
      AND NOT EXISTS (
        SELECT 1 FROM pg_policies p
        WHERE p.schemaname = 'public' AND p.tablename = c.relname
      )
    ORDER BY 1
    LIMIT 20
  ) t;

  IF to_regclass('public.eventos_turnstile') IS NOT NULL
     OR EXISTS (
       SELECT 1 FROM public.app_config WHERE clave ILIKE '%turnstile%'
     ) THEN
    v_turnstile := 'Hay protección contra bots configurada.';
  END IF;

  IF v_logins >= v_umbral_login THEN
    PERFORM public.abrir_incidente_seguridad(
      'logins_fallidos', 'alta',
      format('%s accesos fallidos en %s min', v_logins, v_ventana_login),
      jsonb_build_object('cantidad', v_logins, 'umbral', v_umbral_login)
    );
  END IF;
  IF v_errores >= v_umbral_err THEN
    PERFORM public.abrir_incidente_seguridad(
      'errores_app', 'media',
      format('%s errores en %s min', v_errores, v_ventana_err),
      jsonb_build_object('cantidad', v_errores, 'umbral', v_umbral_err)
    );
  END IF;
  IF v_disputas >= v_umbral_dis THEN
    PERFORM public.abrir_incidente_seguridad(
      'disputas_nuevas', 'media',
      format('%s disputas activas en la ventana', v_disputas),
      jsonb_build_object('cantidad', v_disputas, 'umbral', v_umbral_dis)
    );
  END IF;
  IF v_altas >= v_umbral_altas THEN
    PERFORM public.abrir_incidente_seguridad(
      'altas', 'media',
      format('%s altas en %s min', v_altas, v_ventana_altas),
      jsonb_build_object('cantidad', v_altas, 'umbral', v_umbral_altas)
    );
  END IF;
  IF v_viejos >= v_umbral_viejos THEN
    PERFORM public.abrir_incidente_seguridad(
      'pagos_retenidos_viejos', 'alta',
      format('%s pagos retenidos superan la ventana', v_viejos),
      jsonb_build_object('cantidad', v_viejos, 'umbral', v_umbral_viejos)
    );
  END IF;
  IF jsonb_array_length(v_reportes) > 0 THEN
    PERFORM public.abrir_incidente_seguridad(
      'abuso_reportes', 'alta',
      'Hay personas con más reportes que el umbral',
      jsonb_build_object('personas', v_reportes)
    );
  END IF;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'clave', u.clave, 'valor', u.valor, 'ventana_minutos', u.ventana_minutos, 'descripcion', u.descripcion
  ) ORDER BY u.clave), '[]'::jsonb)
  INTO v_umbrales
  FROM public.umbrales_seguridad u;

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', i.id, 'cuando', i.creado_en, 'tipo', i.tipo, 'severidad', i.severidad,
    'resumen', i.resumen, 'estado', i.estado
  ) ORDER BY i.creado_en DESC), '[]'::jsonb)
  INTO v_incidentes
  FROM (
    SELECT * FROM public.incidentes_seguridad
    ORDER BY creado_en DESC
    LIMIT 30
  ) i;

  RETURN jsonb_build_object(
    'generado_en', now(),
    'logins_fallidos', v_logins,
    'errores', v_errores,
    'disputas_activas_ventana', v_disputas,
    'altas', v_altas,
    'pagos_retenidos_viejos', v_viejos,
    'auditoria_auth', v_auth,
    'mfa', v_mfa,
    'sesiones_consola', v_sesiones,
    'reportes_abuso', v_reportes,
    'rls_sin_politica', v_rls,
    'turnstile', v_turnstile,
    'servicio', jsonb_build_object(
      'base', 'en línea'
    ),
    'umbrales', v_umbrales,
    'incidentes', v_incidentes
  );
END;
$$;
REVOKE ALL ON FUNCTION public.consola_seguridad_vivo() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.consola_seguridad_vivo() TO authenticated;

CREATE OR REPLACE FUNCTION public.consola_ejecutar_prueba(p_tipo text)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_tipo text := btrim(COALESCE(p_tipo, ''));
  v_resultado text := 'ok';
  v_severidad text := 'baja';
  v_resumen text;
  v_recomendacion text;
  v_detalle jsonb := '{}'::jsonb;
  v_n integer := 0;
  v_umbral integer := 5;
  v_id uuid;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'forbidden';
  END IF;

  IF v_tipo = 'rls' THEN
    SELECT coalesce(jsonb_build_object(
      'sin_rls', coalesce((
        SELECT jsonb_agg(n.nspname || '.' || c.relname ORDER BY c.relname)
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        WHERE n.nspname = 'public' AND c.relkind = 'r' AND NOT c.relrowsecurity
      ), '[]'::jsonb),
      'politica_abierta', coalesce((
        SELECT jsonb_agg(jsonb_build_object('tabla', p.tablename, 'politica', p.policyname, 'rol', p.roles) ORDER BY p.tablename)
        FROM pg_policies p
        WHERE p.schemaname = 'public'
          AND (p.roles && ARRAY['anon', 'authenticated', 'public']::name[] OR p.roles = '{public}'::name[])
          AND (
            replace(lower(coalesce(p.qual, '')), ' ', '') IN ('true', '(true)')
            OR replace(lower(coalesce(p.with_check, '')), ' ', '') IN ('true', '(true)')
          )
      ), '[]'::jsonb)
    ), '{}'::jsonb) INTO v_detalle;
    v_n := jsonb_array_length(v_detalle->'sin_rls') + jsonb_array_length(v_detalle->'politica_abierta');
    IF jsonb_array_length(v_detalle->'sin_rls') > 0 THEN
      v_resultado := 'fallo'; v_severidad := 'alta';
      v_resumen := 'Hay tablas sin reglas de acceso.';
      v_recomendacion := 'Activa las reglas de acceso antes de exponer esos datos.';
    ELSIF jsonb_array_length(v_detalle->'politica_abierta') > 0 THEN
      v_resultado := 'aviso'; v_severidad := 'media';
      v_resumen := 'Hay reglas de acceso demasiado abiertas para visitas anónimas o cuentas ingresadas.';
      v_recomendacion := 'Revisa si esa lectura pública es intencional. Si no, ciérrala.';
    ELSE
      v_resumen := 'Las tablas revisadas tienen reglas de acceso.';
      v_recomendacion := 'Vuelve a ejecutarla después de un cambio en los datos.';
    END IF;

  ELSIF v_tipo = 'advisors' THEN
    SELECT coalesce(jsonb_agg(n.nspname || '.' || p.proname ORDER BY p.proname), '[]'::jsonb)
    INTO v_detalle
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public'
      AND p.prosecdef
      AND NOT EXISTS (
        SELECT 1 FROM unnest(coalesce(p.proconfig, ARRAY[]::text[])) cfg
        WHERE cfg LIKE 'search_path=%'
      );
    v_detalle := jsonb_build_object('definer_sin_search_path', coalesce(v_detalle, '[]'::jsonb));
    IF jsonb_array_length(v_detalle->'definer_sin_search_path') > 0 THEN
      v_resultado := 'aviso'; v_severidad := 'media';
      v_resumen := 'Hay funciones internas con una configuración incompleta.';
      v_recomendacion := 'Completa la configuración de esas funciones para evitar que alguien reemplace objetos.';
    ELSE
      v_resumen := 'Las funciones internas revisadas tienen la configuración completa.';
      v_recomendacion := 'Mantén esa configuración en cada función nueva.';
    END IF;

  ELSIF v_tipo = 'funciones_sin_auth' THEN
    v_detalle := jsonb_build_array(
      'definir-clave-invitado', 'guest-checkout', 'oneclick-handoff', 'oneclick-return',
      'send-push', 'soporte-automatico', 'webpay-commit', 'webpay-handoff', 'webpay-reconcile'
    );
    v_resultado := 'aviso'; v_severidad := 'baja';
    v_resumen := 'Algunos procesos de pago, invitaciones y avisos se ejecutan sin sesión de usuario, de forma deliberada.';
    v_recomendacion := 'Cada uno debe validar su propia clave o firma. No agregues otro sin esa revisión.';

  ELSIF v_tipo = 'fuerza_bruta' THEN
    SELECT valor INTO v_umbral FROM public.umbrales_seguridad WHERE clave = 'logins_fallidos';
    SELECT count(*) INTO v_n
    FROM public.eventos_acceso
    WHERE tipo = 'login_fallido' AND creado_en > now() - interval '15 minutes';
    v_detalle := jsonb_build_object('intentos', v_n, 'umbral', v_umbral, 'ventana_minutos', 15);
    IF v_n >= COALESCE(v_umbral, 5) THEN
      v_resultado := 'fallo'; v_severidad := 'alta';
      v_resumen := format('%s intentos fallidos en 15 minutos.', v_n);
      v_recomendacion := 'Activa el modo bloqueo o bloquea la IP si el origen se repite.';
    ELSE
      v_resumen := format('%s intentos fallidos, bajo el umbral %s.', v_n, COALESCE(v_umbral, 5));
      v_recomendacion := 'No hace falta bloquear. El conteo no prueba contrasenas.';
    END IF;

  ELSIF v_tipo = 'salud' THEN
    SELECT count(*) INTO v_n
    FROM public.registros_error_app
    WHERE public.texto_a_timestamptz(creado_en::text) > now() - interval '1 hour';
    v_detalle := jsonb_build_object('errores_ultima_hora', v_n, 'base', 'ok');
    IF v_n >= 10 THEN
      v_resultado := 'aviso'; v_severidad := 'media';
      v_resumen := format('La base responde. Hay %s errores de app en la ultima hora.', v_n);
      v_recomendacion := 'Revisa Errores de la app antes de tratarlo como incidente.';
    ELSE
      v_resumen := 'La base responde y los errores recientes estan bajo el umbral.';
      v_recomendacion := 'No hay acciones pendientes.';
    END IF;

  ELSE
    RAISE EXCEPTION 'Prueba no conocida';
  END IF;

  v_id := public.guardar_prueba_seguridad(
    v_tipo, 'servidor', v_resultado, v_severidad, v_resumen, v_recomendacion, v_detalle
  );
  RETURN jsonb_build_object(
    'id', v_id, 'tipo', v_tipo, 'resultado', v_resultado, 'severidad', v_severidad,
    'resumen', v_resumen, 'recomendacion', v_recomendacion, 'detalle', v_detalle
  );
END;
$$;
REVOKE ALL ON FUNCTION public.consola_ejecutar_prueba(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.consola_ejecutar_prueba(text) TO authenticated;

CREATE OR REPLACE FUNCTION public.consola_cron_salud()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path TO 'public', 'cron'
AS $$
DECLARE
  v_rol text := public.rol_consola();
  v_jobs jsonb;
BEGIN
  IF v_rol IS NULL OR v_rol NOT IN ('administrador', 'qa') THEN
    RAISE EXCEPTION 'forbidden';
  END IF;
  IF to_regclass('cron.job_run_details') IS NULL OR to_regclass('cron.job') IS NULL THEN
    RETURN jsonb_build_object(
      'disponible', false,
      'jobs', '[]'::jsonb,
      'nota', 'No se pueden ver las tareas programadas en este ambiente.'
    );
  END IF;
  BEGIN
    SELECT COALESCE(jsonb_agg(row_to_json(x)), '[]'::jsonb) INTO v_jobs
    FROM (
      SELECT
        j.jobname,
        r.status,
        r.start_time,
        r.end_time,
        left(COALESCE(r.return_message, ''), 240) AS return_message
      FROM cron.job j
      LEFT JOIN LATERAL (
        SELECT status, start_time, end_time, return_message
        FROM cron.job_run_details d
        WHERE d.jobid = j.jobid
        ORDER BY d.start_time DESC
        LIMIT 1
      ) r ON true
      WHERE j.jobname IN (
        'mwa_webpay_reconcile',
        'mwa_expirar_pagos_abandonados',
        'mwa_resolver_soporte_automatico'
      )
    ) x;
  EXCEPTION
    WHEN insufficient_privilege OR undefined_table THEN
      RETURN jsonb_build_object(
        'disponible', false,
        'jobs', '[]'::jsonb,
        'nota', 'No hay permiso para leer el historial de tareas programadas.'
      );
  END;
  RETURN jsonb_build_object('disponible', true, 'jobs', COALESCE(v_jobs, '[]'::jsonb));
END;
$$;
REVOKE ALL ON FUNCTION public.consola_cron_salud() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.consola_cron_salud() TO authenticated;

UPDATE public.umbrales_seguridad
SET descripcion = 'Intentos de acceso fallidos en la ventana configurada'
WHERE clave = 'logins_fallidos';

UPDATE public.umbrales_seguridad
SET descripcion = 'Errores nuevos de la app en la ventana configurada'
WHERE clave = 'errores_app';

UPDATE public.umbrales_seguridad
SET descripcion = 'Disputas activas creadas en la ventana configurada'
WHERE clave = 'disputas_nuevas';

UPDATE public.umbrales_seguridad
SET descripcion = 'Reportes contra la misma persona en la ventana configurada'
WHERE clave = 'reportes_usuario';

UPDATE public.umbrales_seguridad
SET descripcion = 'Cuentas nuevas en la ventana configurada'
WHERE clave = 'altas';

UPDATE public.umbrales_seguridad
SET descripcion = 'Pagos retenidos más antiguos que la ventana configurada'
WHERE clave = 'pagos_retenidos_viejos';
