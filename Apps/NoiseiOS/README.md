# NøiseCore iOS · 0.1.0 (desarrollo)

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

## Alcance de esta primera versión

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

La primera versión **no es todavía paridad completa**: mezclas y crossfade,
EQ, karaoke, tienda, Telegram, Spotify, Deezer, DJ/Flow/ADN, Data, Moments,
Connections, Universe, Amigos/Chat/Blends, Share/Party, Wrapped y portadas
animadas requieren integración móvil adicional. Los servicios dinámicos
empaquetados solo para macOS no están integrados en el target iOS.
La firma, pruebas de audio y backend en iPhone real quedan por validar.
