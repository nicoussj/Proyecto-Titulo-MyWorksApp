import { describe, expect, it } from 'vitest';
import { etiquetaConfianza } from '../../src/components/evidenceTrust';

describe('etiqueta de confianza de la evidencia', () => {
  it('verificada, no verificada y sospechosa con motivos', () => {
    expect(etiquetaConfianza('confiable')).toBe('Verificada');
    expect(etiquetaConfianza(null)).toBe('No verificada');
    expect(etiquetaConfianza('no_verificada', ['duplicada'])).toBe('No verificada');
    expect(etiquetaConfianza('sospechosa')).toBe('Sospechosa');
    expect(etiquetaConfianza('sospechosa', ['marca_ia', 'otro'])).toBe(
      'Sospechosa: trae una marca de contenido generado por IA; otro',
    );
  });
});
