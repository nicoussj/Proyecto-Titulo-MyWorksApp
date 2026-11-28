-- Fotos de perfil de 33 profesionales de demostración (F1, 28-11-2026).
--
-- Causa: el 23-11 se publicó myworksapp.cl desde la rama sin integrar
-- cursor/ficha-premium-5321 (a03b482), que traía public/profesionales/*.jpg, y estas
-- fichas quedaron apuntando a https://myworksapp.cl/profesionales/<id>.jpg. Los despliegues
-- siguientes salieron de main, que no tenía esos archivos: la URL devuelve el index.html
-- (HTTP 200, text/html) y la foto no carga.
--
-- Arreglo: los originales vuelven a public/profesionales/ y se suben al bucket público
-- fotos-demo (igual que las otras 31 fichas). Solo cambia ruta_foto_perfil de esas 33 fichas.
-- No es una migración: es un cambio de datos que se corre una vez, con la confirmación del dueño.

-- 1) Antes de subir: permiso temporal para crear SOLO esos 33 archivos en fotos-demo.
--    No permite reemplazar ni borrar. Se elimina en el paso 3.
CREATE POLICY fotos_demo_alta_temporal_f1
ON storage.objects FOR INSERT TO anon
WITH CHECK (
  bucket_id = 'fotos-demo'
  AND name ~ '^11111111-1111-4111-8111-000000000(20[1-9]|30[1-8]|40[1-9]|41[0-6])\.jpg$'
);

-- 2) Subir los archivos: node scripts/demo/subir_fotos_profesionales.mjs

-- 3) Cerrar el permiso temporal.
DROP POLICY IF EXISTS fotos_demo_alta_temporal_f1 ON storage.objects;

-- 4) Apuntar las 33 fichas al bucket, solo si el archivo ya está en fotos-demo.
UPDATE public.perfiles p
SET ruta_foto_perfil = 'https://wxqrfcqifkfgawrnqmnj.supabase.co/storage/v1/object/public/fotos-demo/' || p.id || '.jpg'
WHERE p.ruta_foto_perfil = 'https://myworksapp.cl/profesionales/' || p.id || '.jpg'
  AND EXISTS (
    SELECT 1 FROM storage.objects o
    WHERE o.bucket_id = 'fotos-demo' AND o.name = p.id || '.jpg'
  );

-- 5) Comprobar: debe devolver 0 filas.
SELECT p.id, p.nombre, p.ruta_foto_perfil
FROM public.perfiles p
WHERE p.ruta_foto_perfil LIKE 'https://myworksapp.cl/profesionales/%';
