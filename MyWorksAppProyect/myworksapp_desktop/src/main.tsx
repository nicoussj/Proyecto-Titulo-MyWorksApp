import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import { QueryClientProvider } from '@tanstack/react-query'
import '@fontsource/inter/400.css';
import '@fontsource/inter/500.css';
import '@fontsource/inter/600.css';
import './index.css';
import App from './App.tsx'
import { AuthProvider } from './context/AuthContext.tsx'
import { applyTheme, savedDensity, savedTheme, setDensity } from './lib/session'
import { queryClient } from './queryClient'
import { ToastProvider } from './ui/toast'

applyTheme(savedTheme())
setDensity(savedDensity())

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <ToastProvider>
          <App />
        </ToastProvider>
      </AuthProvider>
    </QueryClientProvider>
  </StrictMode>,
)

/** Dentro de Tauri los archivos vienen del instalador: un service worker podría servir una versión vieja. */
export function esEscritorioTauri(w: Window = window): boolean {
  return '__TAURI_INTERNALS__' in w;
}

if ('serviceWorker' in navigator && import.meta.env.PROD) {
  window.addEventListener('load', () => {
    if (esEscritorioTauri()) {
      void navigator.serviceWorker.getRegistrations()
        .then((registros) => Promise.all(registros.map((registro) => registro.unregister())))
        .catch(() => {});
      return;
    }
    navigator.serviceWorker.register('/sw.js').catch(() => {});
  });
}
