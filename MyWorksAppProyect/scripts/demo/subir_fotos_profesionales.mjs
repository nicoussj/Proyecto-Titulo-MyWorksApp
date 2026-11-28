// Sube a fotos-demo las fotos de public/profesionales (F1, 28-11-2026).
// Usa la clave publicable (anon) y el permiso temporal de fotos_profesionales_storage.sql.
// No reemplaza archivos: si ya existen, Storage responde 409 y se informa.
// Uso: SUPABASE_URL=... SUPABASE_ANON_KEY=... node scripts/demo/subir_fotos_profesionales.mjs
import { readdir, readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const url = process.env.SUPABASE_URL;
const anon = process.env.SUPABASE_ANON_KEY;
if (!url || !anon) throw new Error('Faltan SUPABASE_URL o SUPABASE_ANON_KEY.');

const carpeta = join(dirname(fileURLToPath(import.meta.url)), '../../myworksapp_web/public/profesionales');
const archivos = (await readdir(carpeta)).filter((f) => /^11111111-1111-4111-8111-\d{12}\.jpg$/.test(f)).sort();
let ok = 0;
for (const f of archivos) {
  const res = await fetch(`${url}/storage/v1/object/fotos-demo/${f}`, {
    method: 'POST',
    headers: { apikey: anon, Authorization: `Bearer ${anon}`, 'Content-Type': 'image/jpeg', 'x-upsert': 'false' },
    body: await readFile(join(carpeta, f)),
  });
  if (res.ok) ok += 1;
  console.log(res.status, f, res.ok ? '' : (await res.text()).slice(0, 120));
}
console.log(`subidas ${ok} de ${archivos.length}`);
if (ok !== archivos.length) process.exitCode = 1;
