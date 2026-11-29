import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { etiqueta, formatClp, formatDateTime, statusLabel } from './format.ts';

describe('formato de la consola', () => {
  it('muestra pesos chilenos', () => {
    assert.match(formatClp(1000), /1\.000/);
    assert.equal(formatClp(null), '—');
  });

  it('indica la zona de Santiago', () => {
    const text = formatDateTime('2026-11-20T15:00:00.000Z');
    assert.match(text, /CLT/);
    assert.doesNotMatch(text, /NaN/);
  });

  it('no muestra el valor técnico de un pago', () => {
    assert.equal(statusLabel('pagado_por_confirmar'), 'Pagado por confirmar');
    assert.equal(statusLabel('retenido'), 'Retenido');
    assert.equal(statusLabel('respondido'), 'Respondido');
    assert.equal(statusLabel('algo_desconocido'), 'Algo desconocido');
    assert.equal(statusLabel(''), 'Sin estado');
    assert.equal(etiqueta('pagos_retenidos_viejos'), 'Pagos retenidos antiguos');
    assert.equal(etiqueta('job_accepted'), 'Pedido aceptado');
    assert.equal(etiqueta('28 nov'), '28 nov');
    assert.equal(etiqueta('clave_sin_mapa'), 'Clave sin mapa');
  });
});
