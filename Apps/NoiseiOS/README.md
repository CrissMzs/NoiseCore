# NøiseCore iOS · 0.2.0 (desarrollo)

Cliente SwiftUI nativo para iPhone/iPad (iOS 17+). El producto compartido
`NoiseCore` se consume mediante una dependencia local de Swift Package
Manager. No hay WebView, Electron ni cambios de producción, ni se sustituye
la PWA. El ejecutable `NoiseMac` mantiene su propio flujo de compilación.

## Abrir en Xcode

Desde la raíz del repo:

```bash
open Apps/NoiseiOS/NoiseiOS.xcodeproj
```

Elige el esquema **NoiseiOS** y un simulador iPhone, después Run (⌘R).
Para un iPhone físico, selecciona tu equipo de desarrollo en Signing &
Capabilities, conecta el iPhone, activa Developer Mode si iOS lo requiere,
y elige ese destino antes de ejecutar. Si el identificador no está disponible
en tu equipo, cambia el identificador de bundle solo en el target iOS.

En Ajustes puedes importar el mismo JSON público de despliegue utilizado por
NøiseCore Mac/PWA, o introducir los endpoints y las credenciales públicas.
El acceso a R2 requiere sesión válida; no use claves administrativas.
Sin cuenta, puedes importar archivos de audio propios desde Archivos.

## Alcance de la versión

- Navegación móvil, playlists, favoritas, búsqueda, ajustes, minirreproductor
  y reproductor expandido manualmente.
- Autenticación y renovación de sesión mediante Keychain y CloudClient.
- Catálogo R2 y biblioteca sincronizada mediante el contrato CAS del núcleo,
  con registro de cambios local por cuenta.
- AVPlayer, reproducción local primero, cola, controles de pantalla bloqueada,
  audio en segundo plano, pausa durante interrupciones y desconexión de ruta.
- Descargas reanudables con caché de portadas y registro persistente. La cola
  reanuda al volver a activar la app; no se promete transferencia continua
  después de que iOS suspenda el proceso.
- Letras locales y de proveedores existentes, caché por cuenta y descarga
  explícita. Los tiempos por palabra requieren datos reales del proveedor.

## Segunda integración
- Ondas de letras y modo carro, amplitud del DSP, EQ de diez bandas,
  normalización, crossfade de dos transportes AVPlayer, edición de transiciones
  de playlists (duración y marcas de entrada/salida).
- Flow, DJ offline e IA opcional, ADN, Moments, Connections/Universe, Sessions,
  Wrapped mensual y Capsule con estadísticas reales y persistentes.
- Amigos, chat por actualización periódica y consentimiento de Blend; búsqueda
  de metadatos Deezer/Spotify y reproducción de coincidencias de biblioteca.
- Portadas animadas nativas con caché, Nøise Data con credencial sellada.

No es todavía paridad 1:1: el diseño visual y los gestos de la PWA no están
reproducidos en su totalidad; el editor avanzado de mezclas (bajos, velocidad,
curvas), Share/Party, Wrapped anual, Karaoke y Telegram requieren más trabajo.
Tienda no descarga música de servicios externos; se limita a catálogo y
reproducción autorizada de biblioteca. Los taps de audio dependen del formato
y soporte de AVPlayer. La firma, audio real, UI y backend requieren validación
en iPhone/iPad; no se afirma una versión estable hasta validar compilación.
