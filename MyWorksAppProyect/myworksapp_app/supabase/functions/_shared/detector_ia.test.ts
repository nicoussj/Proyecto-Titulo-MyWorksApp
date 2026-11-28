import assert from "node:assert/strict";
import { describe, it } from "node:test";
import { leerRespuestaDetector, MODELO_DETECTOR_POR_DEFECTO, urlDetector } from "./detector_ia.ts";

describe("detector de IA", () => {
  it("lee artificial/real", () => {
    const r = leerRespuestaDetector([
      { label: "artificial", score: 0.93 },
      { label: "real", score: 0.07 },
    ]);
    assert.equal(r.resultado, "artificial");
    assert.equal(r.puntaje, 0.93);
  });

  it("acepta solo la etiqueta real y la invierte", () => {
    const r = leerRespuestaDetector([{ label: "human", score: 0.8 }]);
    assert.equal(r.resultado, "real");
    assert.ok(Math.abs((r.puntaje ?? 0) - 0.2) < 1e-9);
  });

  it("respuesta anidada o vacía", () => {
    assert.equal(leerRespuestaDetector([[{ label: "AI", score: 0.6 }]]).resultado, "artificial");
    assert.deepEqual(leerRespuestaDetector([]), { resultado: "error", puntaje: null });
    assert.deepEqual(leerRespuestaDetector({ error: "loading" }), { resultado: "error", puntaje: null });
  });

  it("arma la URL y rechaza modelos raros", () => {
    assert.match(urlDetector(""), new RegExp(MODELO_DETECTOR_POR_DEFECTO.replace("/", "\\/")));
    assert.throws(() => urlDetector("../../x"));
  });
});
