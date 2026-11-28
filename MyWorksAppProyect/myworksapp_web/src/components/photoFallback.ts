import type { SyntheticEvent } from 'react';
import { initialsAvatarDataUrl } from '@myworksapp/shared';

/**
 * Si la foto del perfil no carga (por ejemplo, la URL devuelve HTML en vez de una imagen),
 * se reemplaza una sola vez por el avatar de iniciales.
 */
export function fallbackToInitials(name: string, seed?: string) {
  return (event: SyntheticEvent<HTMLImageElement>) => {
    const img = event.currentTarget;
    if (img.dataset.fallback === '1') return;
    img.dataset.fallback = '1';
    img.src = initialsAvatarDataUrl(name, seed ?? name);
  };
}
