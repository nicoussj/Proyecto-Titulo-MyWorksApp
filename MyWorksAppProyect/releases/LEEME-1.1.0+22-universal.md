# MyWorksApp 1.1.0+22 — APK universal con los cambios del 28-nov

| Campo | Valor |
|-------|--------|
| versionName | `1.1.0` |
| versionCode | `22` |
| Tipo | Universal (`arm64-v8a` + `armeabi-v7a` + `x86_64`) |
| applicationId | `cl.myworksapp.app` |
| Nombre | My Works App |
| Compilación | 2026-11-29, `scripts/build-apk.ps1 -Mode universal` |
| Firma | DEBUG del repo (sin `android/key.properties`) |
| Tamaño | 77.7 MB |

Incluye lo que ya estaba en 1.1.0+21 (la app abre, sin pantalla negra) y los cambios de la app posteriores:

- Evidencia con cuatro opciones: foto, video, imagen de galería y video de galería.
- Etiquetas Verificada, No verificada y Sospechosa. Fuera del radio del GPS ya no bloquea la subida.
- Cámara: toque corto es foto, se puede cancelar la grabación y la vista previa queda vertical.
- Google Maps y Waze se abren con las coordenadas. El toque del mapa llega al selector.
- Sin onboarding repetido al abrir sin sesión. El panel del profesional aguanta la recarga.

## Instalación

Se puede instalar encima de `1.1.0+21` (mismo id y misma firma DEBUG). Si Android rechaza la firma, desinstalar `cl.myworksapp.app` e instalar esta.

## Archivo

`MyWorksApp-1.1.0+22-universal-release.apk`

## SHA-256

```
fa393fae187e7cf5e5af1d54344a79f867d0edd20883148587a527b77ad05550
```
