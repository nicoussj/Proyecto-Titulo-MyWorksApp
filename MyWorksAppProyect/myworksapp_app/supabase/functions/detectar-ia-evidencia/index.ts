// Pasa una foto de la galería por un detector de IA gratuito (Hugging Face).
// Sin HF_TOKEN no llama a nadie: deja ia_resultado = 'sin_configurar'.
// El resultado lo guarda la base (registrar_resultado_detector_ia), que marca
// la evidencia como sospechosa y retiene el pago si supera el umbral.
import { corsHeadersFor, jsonResponse } from "../_shared/cors.ts";
import { leerRespuestaDetector, MODELO_DETECTOR_POR_DEFECTO, urlDetector } from "../_shared/detector_ia.ts";
import { serviceClient, userClient } from "../_shared/supabase.ts";

function bytesDesdeBytea(valor: unknown): Uint8Array | null {
  if (typeof valor !== "string" || valor.length < 4) return null;
  if (valor.startsWith("\\x")) {
    const hex = valor.slice(2);
    const out = new Uint8Array(hex.length / 2);
    for (let i = 0; i < out.length; i++) out[i] = parseInt(hex.substr(i * 2, 2), 16);
    return out;
  }
  try {
    return Uint8Array.from(atob(valor), (c) => c.charCodeAt(0));
  } catch {
    return null;
  }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeadersFor(req) });
  if (req.method !== "POST") return jsonResponse(req, { error: "Método no permitido" }, 405);

  const user = userClient(req);
  const { data: auth } = await user.auth.getUser();
  if (!auth?.user) return jsonResponse(req, { error: "No autenticado" }, 401);

  let idFoto = "";
  try {
    idFoto = String((await req.json())?.id_foto ?? "").trim();
  } catch {
    return jsonResponse(req, { error: "Cuerpo inválido" }, 400);
  }
  if (!/^[0-9a-f-]{36}$/i.test(idFoto)) return jsonResponse(req, { error: "id_foto inválido" }, 400);

  const admin = serviceClient();
  const { data: foto } = await admin
    .from("fotos_trabajo")
    .select("id, id_trabajo, tipo_medio, origen_captura, imagen_webp, ia_resultado")
    .eq("id", idFoto)
    .maybeSingle();
  if (!foto) return jsonResponse(req, { error: "Evidencia no encontrada" }, 404);

  // Solo una de las partes del trabajo puede pedir el análisis.
  const { data: esParte } = await user.rpc("es_parte_trabajo", { p_trabajo_id: foto.id_trabajo });
  if (esParte !== true) return jsonResponse(req, { error: "forbidden" }, 403);
  if (["artificial", "real", "no_aplica"].includes(String(foto.ia_resultado ?? ""))) {
    return jsonResponse(req, { ok: true, ya_analizada: true, ia_resultado: foto.ia_resultado });
  }

  const modelo = Deno.env.get("HF_DETECTOR_MODEL")?.trim() || MODELO_DETECTOR_POR_DEFECTO;
  const guardar = async (resultado: string, puntaje: number | null) => {
    const { data, error } = await admin.rpc("registrar_resultado_detector_ia", {
      p_id_foto: idFoto,
      p_resultado: resultado,
      p_puntaje: puntaje,
      p_modelo: modelo,
    });
    if (error) console.error("registrar_resultado_detector_ia", error.message.slice(0, 200));
    return data;
  };

  const imagen = bytesDesdeBytea(foto.imagen_webp);
  if (foto.tipo_medio === "video" || foto.origen_captura === "camara_app" || !imagen) {
    const data = await guardar("no_aplica", null);
    return jsonResponse(req, { ok: true, ia_resultado: "no_aplica", ...(data ?? {}) });
  }

  const token = Deno.env.get("HF_TOKEN")?.trim();
  if (!token) {
    const data = await guardar("sin_configurar", null);
    return jsonResponse(req, { ok: true, ia_resultado: "sin_configurar", ...(data ?? {}) });
  }

  try {
    const res = await fetch(urlDetector(modelo), {
      method: "POST",
      headers: { Authorization: `Bearer ${token}`, "Content-Type": "image/webp" },
      body: imagen,
      signal: AbortSignal.timeout(25000),
    });
    const cuerpo = await res.json().catch(() => null);
    const leido = res.ok ? leerRespuestaDetector(cuerpo) : { resultado: "error" as const, puntaje: null };
    const data = await guardar(leido.resultado, leido.puntaje);
    return jsonResponse(req, { ok: true, ia_resultado: leido.resultado, ia_puntaje: leido.puntaje, ...(data ?? {}) });
  } catch (e) {
    console.error("detector", String(e).slice(0, 200));
    const data = await guardar("error", null);
    return jsonResponse(req, { ok: true, ia_resultado: "error", ...(data ?? {}) });
  }
});
