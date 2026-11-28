import assert from 'node:assert/strict';
import test from 'node:test';
import { motivosRetienen, textoDetector, textoMotivo, textoProcedencia } from './disputas/bandeja.ts';

test('solo la IA (marca o detector) retiene el pago', () => {
  assert.equal(motivosRetienen(['marca_ia']), true);
  assert.equal(motivosRetienen(['detector_ia', 'duplicada']), true);
  assert.equal(motivosRetienen(['sin_datos_de_camara']), false);
  assert.equal(motivosRetienen(null), false);
});

test('traduce motivos y procedencia sospechosa', () => {
  assert.equal(textoMotivo('editada_con_software'), 'editada con software');
  assert.equal(textoMotivo('otro'), 'otro');
  assert.match(textoProcedencia({ confianza: 'sospechosa', motivos_confianza: ['marca_ia'] }), /Sospechosa \(marca de IA en el archivo\)/);
  assert.match(textoProcedencia({ confianza: 'no_verificada' }), /^No verificada/);
});

test('describe el resultado del detector', () => {
  assert.match(textoDetector({ ia_resultado: 'artificial', ia_puntaje: 0.91 }), /91 %/);
  assert.match(textoDetector({ ia_resultado: 'sin_configurar', ia_puntaje: null }), /no está configurado/);
  assert.match(textoDetector({ ia_resultado: null }), /sin resultado/);
});