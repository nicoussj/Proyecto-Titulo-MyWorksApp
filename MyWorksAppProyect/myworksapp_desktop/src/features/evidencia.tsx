import { useState } from 'react';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { consolePermissions } from '../authAccess';
import { useAuth } from '../context/auth-store';
import { describeLoadError, friendlyError } from '../lib/errors';
import { formatDateTime, statusLabel } from '../lib/format';
import { callRpc } from '../lib/rpc';
import { supabase } from '../supabaseClient';
import { ConfirmDialog } from '../ui/ConfirmDialog';
import { Badge, Button, CopyId, EmptyState, ErrorState, SkeletonRows } from '../ui/kit';
import { useToast } from '../ui/toast-store';
import { motivosRetienen, textoDetector, textoMotivo } from './disputas/bandeja';

export type EvidenciaSospechosa = {
  id: string;
  id_trabajo: string;
  tipo_medio: string | null;
  ruta_foto: string | null;
  origen_captura: string | null;
  motivos: string[] | null;
  metadata: Record<string, unknown> | null;
  ia_resultado: string | null;
  ia_puntaje: number | null;
  ia_modelo: string | null;
  revision: string | null;
  nota_revision: string | null;
  creado_en: string | null;
  estado_trabajo: string | null;
  estado_pago: string | null;
  retenido: boolean;
  imagen_base64: string | null;
};

function Marcas({ metadata }: { metadata: Record<string, unknown> | null }) {
  if (!metadata) return null;
  const ia = Array.isArray(metadata.marcas_ia) ? metadata.marcas_ia.map(String) : [];
  const ed = Array.isArray(metadata.editores) ? metadata.editores.map(String) : [];
  const camara = metadata.camara as Record<string, unknown> | undefined;
  return (
    <ul className="muted">
      {ia.length ? <li>Marcas de IA: {ia.join(', ')}</li> : null}
      {ed.length ? <li>Editores: {ed.join(', ')}</li> : null}
      <li>Cámara: {[camara?.marca, camara?.modelo].filter(Boolean).join(' ') || 'no registrada'}</li>
      <li>Fecha del archivo: {metadata.fecha_captura ? formatDateTime(String(metadata.fecha_captura)) : 'sin fecha'}</li>
      {metadata.c2pa ? <li>Trae credenciales de contenido (C2PA)</li> : null}
    </ul>
  );
}

export function EvidenciaSospechosaPage() {
  const auth = useAuth();
  const permisos = consolePermissions(auth.profile?.role ?? '');
  const toast = useToast();
  const client = useQueryClient();
  const [todas, setTodas] = useState(false);
  const [accion, setAccion] = useState<{ id: string; decision: 'aceptada' | 'rechazada' } | null>(null);
  const [busy, setBusy] = useState(false);
  const query = useQuery({
    queryKey: ['evidencia-sospechosa', todas],
    queryFn: () => callRpc<EvidenciaSospechosa[]>('consola_evidencia_sospechosa', { p_incluir_revisadas: todas }),
  });

  async function abrirVideo(ruta: string) {
    const { data, error } = await supabase.storage.from('evidencias').createSignedUrl(ruta, 600);
    if (error || !data?.signedUrl) {
      toast('No se pudo abrir el video.');
      return;
    }
    window.open(data.signedUrl, '_blank', 'noopener');
  }

  if (!permisos.supportQueue) return <EmptyState title="No tienes acceso a esta sección." />;
  const filas = Array.isArray(query.data) ? query.data : [];
  return (
    <section className="stack">
      <div className="spread">
        <h1>Evidencia sospechosa</h1>
        <Button variant="secondary" onClick={() => void query.refetch()}>Actualizar</Button>
        <label>
          <input type="checkbox" checked={todas} onChange={(e) => setTodas(e.target.checked)} /> Mostrar también las revisadas
        </label>
      </div>
      <p className="muted">
        Fotos y videos de la galería con señales de IA, edición, fecha o GPS que no calzan, o archivos repetidos.
        Si la señal es de IA, el pago del trabajo queda retenido hasta que apruebes o rechaces la evidencia.
      </p>
      {query.isLoading ? <SkeletonRows /> : null}
      {query.isError ? (
        <ErrorState message={describeLoadError(query.error, 'No se pudo cargar la evidencia.')} onRetry={() => void query.refetch()} />
      ) : null}
      {!query.isLoading && !query.isError && filas.length === 0 ? <EmptyState title="No hay evidencia sospechosa pendiente." /> : null}
      {filas.map((fila) => {
        const ia = motivosRetienen(fila.motivos);
        return (
          <article key={fila.id} className="card stack">
            <div className="spread">
              <strong>{fila.tipo_medio === 'video' ? 'Video' : 'Foto'} de {fila.origen_captura ?? 'origen desconocido'}</strong>
              {fila.retenido ? <Badge value="Fondos retenidos" /> : <Badge value={fila.revision ? `Revisada: ${fila.revision}` : 'Sospechosa'} />}
            </div>
            <div className="spread" style={{ alignItems: 'flex-start', gap: 16 }}>
              {fila.imagen_base64 ? (
                <img alt="Evidencia sospechosa" width={220} style={{ maxHeight: 220, objectFit: 'contain' }} src={`data:image/webp;base64,${fila.imagen_base64}`} />
              ) : fila.ruta_foto ? (
                <Button variant="secondary" onClick={() => void abrirVideo(String(fila.ruta_foto))}>Ver archivo</Button>
              ) : null}
              <div className="stack" style={{ flex: 1 }}>
                <p>Trabajo <CopyId value={fila.id_trabajo} /> · {statusLabel(fila.estado_trabajo)} · pago {statusLabel(fila.estado_pago ?? 'sin pago')}</p>
                <p><strong>Motivos:</strong> {(fila.motivos ?? []).map(textoMotivo).join(', ') || 'sin motivo'}</p>
                <p className="muted">{textoDetector(fila)}</p>
                <Marcas metadata={fila.metadata} />
                <p className="muted">Subida {formatDateTime(fila.creado_en)}{fila.nota_revision ? ` · Nota: ${fila.nota_revision}` : ''}</p>
              </div>
            </div>
            {fila.revision == null && permisos.people ? (
              <div className="row" style={{ display: 'flex', gap: 8 }}>
                <Button onClick={() => setAccion({ id: fila.id, decision: 'aceptada' })}>
                  {ia ? 'Aprobar y liberar retención' : 'Aprobar'}
                </Button>
                <Button variant="danger" onClick={() => setAccion({ id: fila.id, decision: 'rechazada' })}>
                  {ia ? 'Rechazar (el pago sigue retenido)' : 'Rechazar'}
                </Button>
              </div>
            ) : null}
          </article>
        );
      })}
      {accion ? (
        <ConfirmDialog
          title={accion.decision === 'aceptada' ? 'Aprobar evidencia' : 'Rechazar evidencia'}
          summary={accion.decision === 'aceptada'
            ? 'La evidencia deja de retener el pago. Queda registrada en la auditoría.'
            : 'La evidencia queda rechazada y el pago sigue retenido. Resuelve el dinero en Disputas o Reembolsos.'}
          busy={busy}
          onCancel={() => setAccion(null)}
          onConfirm={(motivo) => {
            setBusy(true);
            void callRpc('consola_revisar_evidencia', { p_id_foto: accion.id, p_decision: accion.decision, p_motivo: motivo })
              .then(async () => {
                toast(accion.decision === 'aceptada' ? 'Evidencia aprobada. El pago ya se puede liberar.' : 'Evidencia rechazada.');
                setAccion(null);
                await client.invalidateQueries({ queryKey: ['evidencia-sospechosa'] });
              })
              .catch((error: { message?: string } | null) => toast(friendlyError(error)))
              .finally(() => setBusy(false));
          }}
        />
      ) : null}
    </section>
  );
}
