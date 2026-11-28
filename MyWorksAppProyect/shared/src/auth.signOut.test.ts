import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import { signOut } from './auth.ts';

// F3 (prueba 28-11): la web cerraba la sesión en todos los dispositivos de la cuenta.
describe('signOut', () => {
  function cliente() {
    const llamadas: unknown[] = [];
    const supabase = { auth: { signOut: async (opciones: unknown) => { llamadas.push(opciones); return { error: null }; } } };
    return { supabase, llamadas };
  }

  it('por defecto cierra todas las sesiones (consola)', async () => {
    const { supabase, llamadas } = cliente();
    await signOut(supabase as never);
    assert.deepEqual(llamadas, [{ scope: 'global' }]);
  });

  it('con scope local cierra solo este navegador (web)', async () => {
    const { supabase, llamadas } = cliente();
    await signOut(supabase as never, 'local');
    assert.deepEqual(llamadas, [{ scope: 'local' }]);
  });
});
