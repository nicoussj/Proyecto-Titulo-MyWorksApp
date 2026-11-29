# Product backlog — MyWorksApp

Fase 3 del Capstone PTY4614. Lectura del 29 de noviembre de 2026. Este es el inventario del producto: lo que ya se puede demostrar y lo que queda fuera del alcance. No es el sprint backlog. El detalle paso a paso está en la guía de usuario y en los casos de uso de la Fase 2.

La app vigente es 1.1.0+22. La web está publicada en https://myworksapp.cl. La base tiene 80 tablas, las 80 con seguridad por fila.

## 1. Listo para la defensa

### Acceso

| Ítem | Quién | Se acepta cuando |
|---|---|---|
| Crear cuenta | Visitante, en la web y en la app | La cuenta queda creada y puede iniciar sesión. |
| Iniciar sesión y recuperar la clave | Cliente y profesional | Entra con su correo y puede pedir un correo de recuperación. |
| Compra como invitado | Cliente sin cuenta, solo en la web | Completa nombre, correo, teléfono y dirección, pasa el control anti-bot y sigue a Webpay. Después puede definir su contraseña. |
| Derechos sobre los datos | Cliente | Puede exportar sus datos y eliminar la cuenta desde la web. |

### Elegir y reservar

| Ítem | Quién | Se acepta cuando |
|---|---|---|
| Catálogo | Visitante | Ve profesionales de Puerto Montt ordenados por cercanía (bandas de 1 km), nota y precio, con la foto del oficio. |
| Ficha del profesional | Visitante | Ve foto, calificación, reseñas, horas publicadas y, si hay, profesionales parecidos. |
| Insignia de élite | Visitante | Aparece solo cuando la base marca al profesional como élite. |
| Reserva de una hora | Cliente | Solo puede elegir una hora que el profesional publicó y que sigue libre. |
| Precio antes de pagar | Cliente | Ve la visita más el traslado, en pesos enteros, antes de abrir el banco. |

### Pago retenido

| Ítem | Quién | Se acepta cuando |
|---|---|---|
| Webpay con sesión | Cliente | El pago autorizado queda retenido. No hay un segundo cobro principal del mismo pedido. |
| Tarjeta guardada | Cliente | La primera vez inscribe la tarjeta. En el pedido siguiente la reutiliza sin volver a escribirla. |
| Invitado a Webpay | Cliente sin cuenta | El botón lo envía a Webpay de prueba. La plataforma no guarda el número de la tarjeta. |
| Cobro adicional | Profesional pide; cliente responde | El cliente aprueba o rechaza. Si paga, el trabajo se reanuda y ese cobro también queda retenido. |
| Correos del pago | Cliente y profesional | Llegan los avisos de pago recibido, reembolso y pago liberado. El invitado recibe el enlace para crear su clave. |

### Hacer el trabajo y cerrarlo

| Ítem | Quién | Se acepta cuando |
|---|---|---|
| Aceptar o rechazar | Profesional, en la app | El pedido pagado aparece en su lista y puede aceptarlo o rechazarlo. |
| En camino | Profesional y cliente | El profesional avisa que va en camino y el cliente ve el seguimiento. |
| PIN de inicio | Profesional | Sin el PIN que le dicta el cliente, el trabajo no pasa a en curso. |
| Evidencia | Profesional sube; cliente revisa | Hay al menos una foto o un video. En la web el cliente la ve antes de dar la conformidad. |
| Conformidad | Cliente | Recibo conforme deja el trabajo completado y libera el pago retenido. No es un segundo cobro. |
| Evidencia sospechosa | Consola | Si la evidencia queda marcada, el pago sigue retenido hasta que un administrador la revise. |
| Calificar | Cliente y profesional | Cada uno puede calificar al otro una vez cerrado el trabajo. |
| Reagendar | Cliente y profesional | Pueden proponer otra hora publicada. |
| Cancelar | Cliente | La cancelación devuelve los cobros retenidos del pedido. |

### Conversación y confianza

| Ítem | Quién | Se acepta cuando |
|---|---|---|
| Chat del pedido | Cliente y profesional | Pueden escribirse. El sistema rechaza teléfono, correo, enlaces y usuario de red social. |
| Avisos dentro de la app | Cliente y profesional | Ven las notificaciones del pedido en la aplicación. |
| Disputa | Cliente, profesional y consola | La misma disputa se ve en los tres. Mientras está abierta, el pago sigue retenido. Pueden proponer un acuerdo. |
| Encuesta de la prueba | Quien probó el sistema | Puede responder la encuesta desde la web y desde la app. |

### Profesional y consola

| Ítem | Quién | Se acepta cuando |
|---|---|---|
| Perfil y verificación | Profesional y administrador | El profesional envía su ficha. En la consola se aprueba o se rechaza con una nota. |
| Tarifas y agenda | Profesional | Publica precios, horario semanal y horas reservables. |
| Cobros y cuenta bancaria | Profesional | Ve bruto, comisión y neto, y puede guardar su cuenta. El depósito al banco no es automático. |
| Consola | Administrador, soporte y QA | Entran con segundo factor. Ven pedidos, disputas, pagos, liquidaciones, reseñas y la bitácora. Cada rol ve solo lo suyo. |
| Cierre de una disputa | Administrador o el sistema | Liberar o reembolsar mueve el cobro principal, la orden de cambio y las horas extra. |

## 2. Fuera del alcance de esta entrega

Estas cosas no se prometen en la defensa. No son fallas del recorrido de demostración.

| Ítem | Por qué queda fuera |
|---|---|
| Transbank en producción | Los cobros son de integración, con tarjetas de prueba. No hay dinero real. |
| Depósito automático al banco del profesional | La cuenta se registra. La transferencia la anota un administrador. |
| Boleta del SII | La aplicación no emite boletas y no muestra ese formulario. |
| Publicar en tiendas | La app se entrega como instalador de prueba. |
| Segundo factor para clientes y profesionales | El segundo factor es de la consola. |
| Aviso push al teléfono | Los avisos se ven dentro de la app. El envío push al aparato no está publicado. |
| Piloto de tiempos y encuesta con la muestra completa | La meta de 80 % en 10 minutos y la satisfacción se miden con personas. Esa medición no está hecha. |

## 3. Cómo se demuestra

1. El cliente busca plomería y elige un profesional.
2. Agenda una hora publicada.
3. Paga en garantía con la tarjeta de prueba.
4. El profesional acepta, inicia con el PIN, sube la evidencia y finaliza.
5. El cliente ve esa evidencia y da la conformidad.
6. En la consola, el mismo pedido aparece en Pedidos.

Cuentas y tarjetas de prueba: `MyWorksAppProyect/DEMO.md`.
