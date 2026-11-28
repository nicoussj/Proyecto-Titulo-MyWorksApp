/**
 * Detector de imágenes generadas por IA (Hugging Face Inference, plan gratis).
 * Solo lógica pura: armar la URL y leer la respuesta del clasificador.
 */

export const MODELO_DETECTOR_POR_DEFECTO = "haywoodsloan/ai-image-detector-deploy";

export type ResultadoDetector = {
  resultado: "artificial" | "real" | "error";
  puntaje: number | null;
};

/** Etiquetas que distintos modelos usan para "hecha por IA". */
const ETIQUETA_IA = /^(artificial|ai|fake|generated|ai[-_ ]?generated|synthetic|sd|sdxl)$/i;
const ETIQUETA_REAL = /^(real|human|natural|authentic|realism)$/i;

export function urlDetector(modelo: string): string {
  const limpio = modelo.trim() || MODELO_DETECTOR_POR_DEFECTO;
  if (!/^[\w.-]+\/[\w.-]+$/.test(limpio)) throw new Error("modelo inválido");
  return `https://router.huggingface.co/hf-inference/models/${limpio}`;
}

/** Lee `[{label, score}]` y devuelve la probabilidad de IA (0..1). */
export function leerRespuestaDetector(cuerpo: unknown): ResultadoDetector {
  const lista = Array.isArray(cuerpo) && Array.isArray(cuerpo[0]) ? cuerpo[0] : cuerpo;
  if (!Array.isArray(lista) || lista.length === 0) {
    return { resultado: "error", puntaje: null };
  }
  let ia: number | null = null;
  let real: number | null = null;
  for (const item of lista) {
    if (!item || typeof item !== "object") continue;
    const label = String((item as Record<string, unknown>).label ?? "").trim();
    const score = Number((item as Record<string, unknown>).score);
    if (!Number.isFinite(score)) continue;
    if (ETIQUETA_IA.test(label)) ia = Math.max(ia ?? 0, score);
    else if (ETIQUETA_REAL.test(label)) real = Math.max(real ?? 0, score);
  }
  if (ia == null && real != null) ia = 1 - real;
  if (ia == null) return { resultado: "error", puntaje: null };
  const puntaje = Math.min(1, Math.max(0, ia));
  return { resultado: puntaje >= 0.5 ? "artificial" : "real", puntaje };
}
