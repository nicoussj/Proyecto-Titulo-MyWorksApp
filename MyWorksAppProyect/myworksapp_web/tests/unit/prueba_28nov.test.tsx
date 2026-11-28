// Fallas encontradas en la prueba manual del 28-11-2026 (web). Cada caso reproduce una falla.
import { fireEvent, render, screen } from '@testing-library/react';
import { MemoryRouter } from 'react-router-dom';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createFakeSupabase } from './fakeSupabase';

const fake = vi.hoisted(() => ({ current: null as null | ReturnType<typeof import('./fakeSupabase').createFakeSupabase> }));
vi.mock('../../src/supabaseClient', () => ({
  get supabase() {
    return fake.current!.client;
  },
  SUPABASE_URL: 'https://example.supabase.co',
  SUPABASE_ANON_KEY: 'anon',
}));
vi.mock('../../src/components/PremiumSearchMap', () => ({ PremiumSearchMap: () => <div data-testid="mapa" /> }));
vi.mock('../../src/components/turnstileSite', async (importOriginal) => ({
  ...(await importOriginal<typeof import('../../src/components/turnstileSite')>()),
  turnstileCanRender: () => false,
}));

import { fallbackToInitials } from '../../src/components/photoFallback';
import { SearchResultsView, type SearchWorker } from '../../src/components/SearchResultsView';
import { AuthModal } from '../../src/components/AuthModal';
import { AuthContext, type AuthContextValue } from '../../src/context/authContextValue';

const FOTO_ROTA = 'https://myworksapp.cl/profesionales/11111111-1111-4111-8111-000000000301.jpg';

beforeEach(() => {
  fake.current = createFakeSupabase();
});

describe('F1: foto del profesional que no carga', () => {
  it('el respaldo cambia a iniciales una sola vez', () => {
    render(<img alt="Mateo" src={FOTO_ROTA} onError={fallbackToInitials('Mateo Oyarzo', 'w1')} />);
    const img = screen.getByAltText('Mateo') as HTMLImageElement;
    fireEvent.error(img);
    expect(img.src.startsWith('data:image/')).toBe(true);
    const primera = img.src;
    fireEvent.error(img);
    expect(img.src).toBe(primera);
  });

  it('en la búsqueda, la tarjeta muestra las iniciales si la foto falla', () => {
    const worker: SearchWorker = {
      id: 'w1', name: 'Mateo Oyarzo', profession: 'Gasfíter', category: 'plomeria', rating: 5, jobsDone: 4,
      photoUrl: FOTO_ROTA, pricePerVisit: 32000, availableNow: true, serviceRadiusKm: 12,
    };
    const noop = vi.fn();
    render(
      <MemoryRouter>
        <SearchResultsView
          query="plomeria" workers={[worker]} isLoading={false} selectedWorkerId={null}
          onQueryChange={noop} onSearch={noop} onSelectWorker={noop} onBack={noop} onShowAuth={noop}
          onOpenNotifications={noop} onLogout={noop} onLoadMore={noop} onUseMyLocation={noop}
          onSearchAddress={vi.fn(async () => null)} onPickClientLocation={noop}
        />
      </MemoryRouter>,
    );
    const img = screen.getByAltText('Mateo Oyarzo, Gasfíter') as HTMLImageElement;
    expect(img.src).toBe(FOTO_ROTA);
    fireEvent.error(img);
    expect(img.src.startsWith('data:image/')).toBe(true);
  });
});

describe('F5: registro con un correo que puede existir', () => {
  it('no afirma que se creó una cuenta nueva', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => ({ json: async () => ({ external: {} }) })));
    const value = {
      login: vi.fn(async () => {}),
      loginWithOAuth: vi.fn(async () => {}),
      register: vi.fn(async () => 'confirmation_required'),
      sendPasswordReset: vi.fn(async () => {}),
    };
    render(
      <AuthContext.Provider value={value as unknown as AuthContextValue}>
        <AuthModal open onClose={vi.fn()} initialMode="register" />
      </AuthContext.Provider>,
    );
    fireEvent.change(screen.getByLabelText('Nombre completo'), { target: { value: 'Andrés' } });
    fireEvent.change(screen.getByLabelText('Correo electrónico'), { target: { value: 'andres@example.test' } });
    fireEvent.change(screen.getByLabelText('Contraseña'), { target: { value: 'segura123' } });
    fireEvent.submit(screen.getByLabelText('Contraseña').closest('form')!);
    const aviso = await screen.findByText(/no tenía cuenta/);
    expect(aviso.textContent).not.toMatch(/Creamos tu cuenta/);
    expect(aviso.textContent).toMatch(/Si ya tenías cuenta, inicia sesión o recupera tu contraseña/);
    vi.unstubAllGlobals();
  });
});
