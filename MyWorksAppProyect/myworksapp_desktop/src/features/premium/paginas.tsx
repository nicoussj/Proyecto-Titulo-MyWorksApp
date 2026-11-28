import { Banda } from './Banda';
import { Button } from '../../ui/kit';
import { ProfesionalesPage } from '../screens';

export function VerificacionesPage() {
  return <ProfesionalesPage soloCola />;
}

export function InformesPage() {
  return (
    <section className="stack">
      <div className="spread">
        <div>
          <h1>Reportes</h1>
          <p className="muted">Puedes exportar un PDF del período.</p>
        </div>
        <Button variant="secondary" onClick={() => window.print()}>Exportar PDF</Button>
      </div>
      <Banda seccion="reportes" />
    </section>
  );
}

