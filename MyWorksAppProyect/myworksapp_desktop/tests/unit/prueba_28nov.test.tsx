// Fallas encontradas en la prueba de la consola instalada del 28-11-2026. Cada caso reproduce una falla.
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { screen, waitFor, within } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { montar } from './harness';

const item = (id: string, etiqueta: string, valor: number) => ({ id, etiqueta, valor, unidad: 'numero', ayuda: '', filtro: null });
// Misma forma que devuelve consola_premium_kpis para la sección «soporte».
const SOPORTE = {
  seccion: 'soporte', fuente: 'sql', sin_movimiento: false, nota: null, atencion: [],
  kpis: [item('abiertos', 'Tickets sin cerrar', 2), item('resueltos', 'Tickets resueltos', 1), item('reportes', 'Reportes por ver', 4), item('primera', 'Primera respuesta', 3)],
  series: [
    { id: 'tickets', titulo: 'Tickets por estado', tipo: 'barra', ayuda: '', puntos: [{ x: 'abierto', valores: [{ nombre: 'Tickets', valor: 2 }] }] },
    { id: 'reportes', titulo: 'Reportes por estado', tipo: 'barra', ayuda: '', puntos: [{ x: 'pendiente', valores: [{ nombre: 'Reportes', valor: 4 }] }] },
  ],
  desgloses: [{ id: 'moderacion', titulo: 'Cola de moderación', filas: [] }],
};

const cli = vi.hoisted(() => ({ current: null as unknown, erroresNuevos: 0 }));
vi.mock('../../src/supabaseClient', async () => {
  const { clienteCaptura } = await import('../../src/captura/cliente');
  const base = clienteCaptura() as Record<string, any>;
  cli.current = {
    ...base,
    rpc: async (nombre: string, args?: Record<string, unknown>) => {
      const respuesta = await base.rpc(nombre, args);
      if (nombre === 'consola_premium_kpis' && args?.p_seccion === 'soporte') return { data: SOPORTE, error: null };
      if (nombre === 'consola_resumen_periodo') {
        return { ...respuesta, data: { ...respuesta.data, colas: { ...respuesta.data.colas, errores_nuevos: cli.erroresNuevos } } };
      }
      return respuesta;
    },
  };
  return { get supabase() { return cli.current; }, supabaseConfigStatus: { urlConfigured: true, anonKeyConfigured: true } };
});

import App from '../../src/App';
import { filtrarBanda } from '../../src/features/premium/modelo';
import { muestraAnalitica } from '../../src/features/premium/muestras';

beforeEach(() => {
  localStorage.clear();
  sessionStorage.clear();
  cli.erroresNuevos = 0;
});

async function abrir(ruta: string) {
  window.history.pushState({}, '', ruta);
  montar(<App />);
  await waitFor(() => expect(document.querySelector('main, [role="main"]')).toBeTruthy());
}

describe('F11: texto del pie de Inicio', () => {
  it('no dice que el resumen no cuenta «completados»', async () => {
    await abrir('/resumen');
    await screen.findByRole('heading', { name: 'Inicio' });
    expect(screen.queryByText(/Estas colas no incluyen «completados»/)).toBeNull();
    expect(screen.queryByText(/este resumen no cuenta «completados»/)).toBeNull();
  });
});

describe('F12: contador de errores nuevos en el menú', () => {
  it('va en «Errores de la app» y no en «Seguridad»', async () => {
    cli.erroresNuevos = 7;
    await abrir('/resumen');
    const errores = screen.getByRole('link', { name: /Errores de la app/ });
    await waitFor(() => expect(within(errores).getByText('7')).toBeTruthy());
    const seguridad = screen.getByRole('link', { name: /^Seguridad/ });
    expect(seguridad.querySelector('.nav-badge')).toBeNull();
  });
});

describe('F13: Soporte y Reportes no repiten el mismo bloque', () => {
  it('filtrarBanda deja solo los ids pedidos y sin lista deja todo', () => {
    const soloReportes = filtrarBanda(SOPORTE as never, ['reportes']);
    expect(soloReportes.kpis.map((k) => k.id)).toEqual(['reportes']);
    expect(soloReportes.series.map((s) => s.id)).toEqual(['reportes']);
    expect(soloReportes.desgloses).toEqual([]);
    expect(filtrarBanda(SOPORTE as never)).toEqual(SOPORTE);
  });

  it('la muestra local de soporte usa los mismos ids que la base', () => {
    const muestra = muestraAnalitica('soporte');
    expect(muestra.kpis.map((k) => k.id)).toEqual(SOPORTE.kpis.map((k) => k.id));
    expect(muestra.series.map((s) => s.id)).toEqual(SOPORTE.series.map((s) => s.id));
    expect(muestra.desgloses.map((d) => d.id)).toEqual(SOPORTE.desgloses.map((d) => d.id));
  });

  it('Soporte muestra tickets y no los reportes de abuso', async () => {
    await abrir('/tickets');
    expect(await screen.findByText('Tickets sin cerrar')).toBeTruthy();
    expect(screen.getAllByText('Tickets por estado').length).toBeGreaterThan(0);
    expect(screen.queryByText('Reportes por ver')).toBeNull();
    expect(screen.queryByText('Reportes por estado')).toBeNull();
  });

  it('Reportes muestra solo los reportes de abuso', async () => {
    await abrir('/reportes');
    expect(await screen.findByText('Reportes por ver')).toBeTruthy();
    expect(screen.getAllByText('Reportes por estado').length).toBeGreaterThan(0);
    expect(screen.queryByText('Tickets sin cerrar')).toBeNull();
    expect(screen.queryByText('Tickets por estado')).toBeNull();
  });
});

describe('F7 y F8: configuración del instalador', () => {
  const conf = JSON.parse(readFileSync(resolve(__dirname, '../../src-tauri/tauri.conf.json'), 'utf8'));
  it('la CSP permite el canal IPC de Tauri', () => {
    const csp: string = conf.app.security.csp;
    const connect = csp.split(';').map((d) => d.trim()).find((d) => d.startsWith('connect-src')) ?? '';
    expect(connect.split(' ')).toContain('ipc:');
    expect(connect.split(' ')).toContain('http://ipc.localhost');
  });
  it('el instalador está en español', () => {
    expect(conf.bundle.windows.nsis.languages).toEqual(['Spanish']);
    expect(conf.bundle.windows.wix.language).toBe('es-ES');
  });
});
