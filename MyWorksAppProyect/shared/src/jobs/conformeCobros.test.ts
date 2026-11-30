import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { describe, it } from 'node:test';

const sql = readFileSync(
  join(
    dirname(fileURLToPath(import.meta.url)),
    '../../../myworksapp_app/supabase/migrations/20261130120000_conforme_libera_todos_los_cobros.sql',
  ),
  'utf8',
);

describe('conforme libera todos los cobros', () => {
  it('recibo conforme recorre principal, orden de cambio y horas extra', () => {
    assert.match(sql, /CREATE OR REPLACE FUNCTION public\.cerrar_trabajo_conforme/);
    assert.match(sql, /tipo_pago IN \('principal', 'orden_cambio', 'horas_extra'\)/);
    assert.match(sql, /FOR v_cobro IN/);
    assert.match(sql, /marcar_pago_liberado/);
    assert.match(sql, /quedo un cobro sin liberar/);
  });

  it('el cierre de disputa no completa si queda un cobro retenido', () => {
    const cierre = sql.slice(sql.indexOf('CREATE OR REPLACE FUNCTION public.aplicar_cierre_disputa'));
    assert.match(cierre, /tipo_pago IN \('principal', 'orden_cambio', 'horas_extra'\)/);
    assert.match(cierre, /quedo un cobro sin liberar/);
  });
});
