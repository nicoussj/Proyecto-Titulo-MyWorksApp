export interface Hallazgo {
  resultado: 'ok' | 'aviso' | 'fallo';
  severidad: 'baja' | 'media' | 'alta';
  resumen: string;
  recomendacion: string;
  detalle: Record<string, unknown>;
}

const SECRETO = /SERVICE_ROLE|SECRET|PRIVATE_KEY|SB_SECRET/i;

export function evaluarCors(allowOrigin: string | null, status: number): Hallazgo {
  if (status === 0) {
    return {
      resultado: 'aviso',
      severidad: 'baja',
      resumen: 'No se pudo leer el origen permitido desde esta ventana.',
      recomendacion: 'Revisa el origen permitido cuando la consola apunte a un dominio real.',
      detalle: { status },
    };
  }
  if (allowOrigin === '*') {
    return {
      resultado: 'aviso',
      severidad: 'media',
      resumen: 'El origen permitido es un comodín.',
      recomendacion: 'En producción limita el origen permitido al dominio de la consola y de la app.',
      detalle: { allowOrigin, status },
    };
  }
  return {
    resultado: 'ok',
    severidad: 'baja',
    resumen: allowOrigin ? `El origen permitido es ${allowOrigin}.` : 'La respuesta no indica un origen permitido.',
    recomendacion: 'Confirma que ese origen es el de la consola y no un sitio de terceros.',
    detalle: { allowOrigin, status },
  };
}

/** No devuelve valores. Solo nombres de variables y si el valor parece un JWT de service role. */
export function evaluarSecretos(env: Record<string, unknown>): Hallazgo {
  const nombres = Object.keys(env).filter((key) => SECRETO.test(key));
  const serviceRole = Object.entries(env).filter(([, value]) => pareceServiceRole(value)).map(([key]) => key);
  if (serviceRole.length > 0) {
    return {
      resultado: 'fallo',
      severidad: 'alta',
      resumen: 'Hay una variable de la consola que parece una clave de administración.',
      recomendacion: 'Quítala de la consola. Esa clave solo debe vivir en el servidor.',
      detalle: { claves: serviceRole },
    };
  }
  if (nombres.length > 0) {
    return {
      resultado: 'aviso',
      severidad: 'media',
      resumen: 'Hay nombres de entorno sensibles en el bundle del cliente.',
      recomendacion: 'Revisa que no sea una clave con permisos de administración. La clave pública de la app puede estar; la de administración no.',
      detalle: { claves: nombres },
    };
  }
  return {
    resultado: 'ok',
    severidad: 'baja',
    resumen: 'La consola no expone nombres de claves de administración ni secretos.',
    recomendacion: 'En el cliente solo deben quedar la dirección del servicio y la clave pública.',
    detalle: { claves: [] },
  };
}

function pareceServiceRole(value: unknown): boolean {
  // import.meta.env también trae DEV, PROD y SSR como booleanos.
  if (typeof value !== 'string' || value.split('.').length !== 3) return false;
  try {
    const body = value.split('.')[1].replace(/-/g, '+').replace(/_/g, '/');
    const padded = body + '='.repeat((4 - (body.length % 4)) % 4);
    const payload = JSON.parse(atob(padded));
    return payload?.role === 'service_role';
  } catch {
    return false;
  }
}
