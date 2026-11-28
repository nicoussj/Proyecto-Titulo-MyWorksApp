import { useQuery } from '@tanstack/react-query';
import { useSearchParams } from 'react-router';
import { formatClp } from '../../lib/format';
import { callRpc } from '../../lib/rpc';
import { ErrorState, SkeletonRows } from '../../ui/kit';
import { usePeriodo } from '../../shell/periodo';
import { Grafico } from './graficos';
import { capturaActiva } from './captura';
import { muestraAnalitica } from './muestras';
import { comoAnalitica, filtrarBanda, rango, variacion, type Analitica, type KpiAnalitico } from './modelo';

function textoValor(kpi: KpiAnalitico): string {
  if (kpi.valor == null) return '';
  if (kpi.unidad === 'clp') return formatClp(kpi.valor);
  if (kpi.unidad === 'porcentaje') return `${kpi.valor.toLocaleString('es-CL')} %`;
  if (kpi.unidad === 'estrellas') return kpi.valor.toLocaleString('es-CL', { maximumFractionDigits: 2 });
  if (kpi.unidad === 'horas') return `${kpi.valor.toLocaleString('es-CL')} h`;
  return kpi.valor.toLocaleString('es-CL');
}

function textoVariacion(actual: number | null, anterior: number | null): string | null {
  const delta = variacion(actual, anterior);
  if (delta == null) return null;
  const signo = delta > 0 ? '+' : '';
  return `${signo}${delta.toLocaleString('es-CL', { maximumFractionDigits: 1 })} % vs período anterior`;
}

function serieConDatos(serie: { puntos: Array<{ valores: Array<{ valor: number }> }> }): boolean {
  return serie.puntos.some((punto) => punto.valores.some((valor) => valor.valor !== 0));
}

export function Banda({ seccion, incluir }: { seccion: string; incluir?: readonly string[] }) {
  const { dias } = usePeriodo();
  const [params, setParams] = useSearchParams();
  const filtro = params.get('filtro');
  const query = useQuery({
    queryKey: ['premium', seccion, dias],
    queryFn: async () => {
      if (capturaActiva()) return { actual: muestraAnalitica(seccion), anterior: muestraAnalitica(seccion, 0.8) };
      const fechas = rango(dias);
      const actual = comoAnalitica(await callRpc('consola_premium_kpis', {
        p_seccion: seccion,
        p_desde: fechas.desde,
        p_hasta: fechas.hasta,
      }));
      if (!actual) throw new Error('La analítica no tiene el formato esperado.');
      let anterior: Analitica | null = null;
      try {
        anterior = comoAnalitica(await callRpc('consola_premium_kpis', {
          p_seccion: seccion,
          p_desde: fechas.anteriorDesde,
          p_hasta: fechas.anteriorHasta,
        }));
      } catch {
        anterior = null;
      }
      return { actual, anterior };
    },
  });

  if (query.isLoading) return <SkeletonRows />;
  if (query.isError) {
    const message = query.error instanceof Error ? query.error.message : '';
    const falta = /function|schema cache|PGRST202|Could not find/i.test(message);
    return (
      <ErrorState
        message={falta
          ? 'No se pudieron calcular los indicadores en este momento.'
          : 'No se pudieron calcular los indicadores. Reintenta en un momento.'}
        onRetry={() => void query.refetch()}
      />
    );
  }

  const completa = query.data?.actual;
  const anterior = query.data?.anterior;
  if (!completa) return null;
  const actual = filtrarBanda(completa, incluir);
  const kpis = actual.kpis.filter((kpi) => kpi.valor != null);
  const series = actual.series.filter(serieConDatos);
  const desgloses = actual.desgloses.filter((desglose) => desglose.filas.length > 0);
  const previos = new Map((anterior?.kpis ?? []).map((kpi) => [kpi.id, kpi.valor]));

  return (
    <div className="stack">
      {actual.nota ? <p className="muted">{actual.nota}</p> : null}
      {actual.sin_movimiento ? (
        <p className="empty">No hay movimiento en este período. Prueba un rango más amplio.</p>
      ) : null}
      {kpis.length > 0 ? (
        <div className="kpi-grid">
          {kpis.map((kpi) => {
            const cambio = textoVariacion(kpi.valor, previos.get(kpi.id) ?? null);
            return (
              <button
                key={kpi.id}
                type="button"
                className={`card kpi${filtro === kpi.filtro && kpi.filtro ? ' is-active' : ''}`}
                aria-pressed={filtro === kpi.filtro && Boolean(kpi.filtro)}
                onClick={() => {
                  if (!kpi.filtro) return;
                  const next = new URLSearchParams(params);
                  next.set('filtro', kpi.filtro);
                  setParams(next);
                }}
              >
                <span className="muted">{kpi.etiqueta}</span>
                <strong className="kpi-valor">{textoValor(kpi)}</strong>
                {cambio ? (
                  <span className={(variacion(kpi.valor, previos.get(kpi.id) ?? null) ?? 0) < 0 ? 'delta delta-down' : 'delta'}>
                    {cambio}
                  </span>
                ) : null}
                {kpi.ayuda ? <span className="muted kpi-ayuda">{kpi.ayuda}</span> : null}
              </button>
            );
          })}
        </div>
      ) : null}
      {series.length > 0 ? (
        <div className="chart-grid">
          {series.slice(0, 3).map((serie) => <Grafico key={serie.id} serie={serie} />)}
        </div>
      ) : null}
      {desgloses.map((desglose) => (
        <article key={desglose.id} className="card stack">
          <h3>{desglose.titulo}</h3>
          <div className="row">
            {desglose.filas.map((fila) => (
              <button
                key={fila.etiqueta}
                type="button"
                className="chip"
                onClick={() => {
                  if (!fila.filtro) return;
                  const next = new URLSearchParams(params);
                  next.set('filtro', fila.filtro);
                  setParams(next);
                }}
              >
                {fila.etiqueta} · {fila.valor.toLocaleString('es-CL')}
              </button>
            ))}
          </div>
        </article>
      ))}
      {actual.atencion.length > 0 ? (
        <article className="card stack">
          <h3>Necesita tu atención</h3>
          <ul className="timeline">
            {actual.atencion.map((item) => (
              <li key={item.ruta + item.etiqueta}>
                <a href={`${item.ruta}?dias=${dias}`}>{item.etiqueta}: {item.valor.toLocaleString('es-CL')}</a>
                <span className="muted"> {item.detalle}</span>
              </li>
            ))}
          </ul>
        </article>
      ) : null}
    </div>
  );
}
