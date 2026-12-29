# NøiseCore iOS · 0.5.1 (desarrollo)

- Nøise Connect: botón Transmitir, presencia de dispositivos y relevo de playback y cola. Requiere la migración del backend PWA.

## 0.4.5 · Telegram: cuenta y vinculación de identidad

En Ajustes → Telegram (cuenta propietaria), introduce API ID y hash obtenidos en [my.telegram.org](https://my.telegram.org), después el teléfono y los códigos/contraseña que solicite Telegram. El llavero conserva las credenciales y la clave de base de datos; no se guardan códigos ni contraseña. Al volver a Telegram se intenta recuperar la sesión automáticamente; también puedes pulsar Recuperar sesión; selecciona un @usuario y verifica que es realmente un bot. La identidad se guarda por cuenta y se verifica al recuperar la conexión. La app cierra el cliente al salir de la pantalla, entrar en segundo plano o desconectarse, sin cerrar la sesión remota. El botón Eliminar vinculación local borra las credenciales y la base de datos local; revoca el dispositivo desde Telegram si deseas invalidar también la sesión remota.

### Preparar TDLib (una vez)

Requiere Xcode completo, espacio y tiempo de compilación. Sigue las [instrucciones oficiales de TDLib para iOS](https://github.com/tdlib/td/tree/master/example/ios) para generar los dylibs de dispositivo y simulador desde su código fuente. El ejemplo oficial construye también otros sistemas, por lo que puede tardar. Luego, desde la raíz de NoiseCore (reemplaza la ruta por la real):

```bash
bash scripts/prepare-ios-tdlib.sh /ruta/td/example/ios/tdjson
open NoiseCore.xcworkspace
```

El script comprueba plataforma, arquitectura arm64, símbolos y dependencias antes de preparar los frameworks. Xcode los incorpora y firma para el SDK elegido; si no existen, la app compila sin TDLib y muestra un aviso. No accede a credenciales durante la compilación. La prueba en iPhone/simulador, la firma y el inicio de sesión real quedan pendientes. Vincular el bot verifica únicamente su identidad pública; no solicita mensajes, archivos ni descargas. Para archivos propios/autorizados continúa usando Añadir música → Archivos.

## 0.4.4 · Importación, descargas y tienda
- Las descargas de la biblioteca de Nøise migran la cola anterior a un estado duradero por cuenta: calidad, pausa, reintentos acotados, retirada, reanudación de rangos, reglas de favoritos/álbum/artista/playlist, y mosaicos locales. Se prioriza el archivo local al reproducir. Durante el segundo plano, se guarda el avance y se reanuda al regresar; no se promete ejecución continua bajo suspensión de iOS.
- La tienda guarda el proveedor (Automático/Deezer/Spotify) y su activación; los artistas muestran su discografía oficial agrupada y las colecciones permiten guardar y descargar coincidencias de la biblioteca de Nøise.
- Añadir música importa archivos propios/autorizados de Archivos, comprueba los permisos reales del servidor, conserva ID, metadatos y cola por cuenta, comprime a MP3 128 kbps cuando el encoder está disponible y usa el mismo endpoint de subida streaming/confirmación de Mac. Un MP3 compatible no se vuelve a comprimir. Los archivos pendientes sobreviven al reinicio; no se guardan credenciales externas en la cola.
- **Telegram:** el código anterior de TDLib/bot es exclusivo de macOS. No hay cliente ni sesión de bot nativos de iOS en esta entrega. Se ofrece el flujo de importación de archivos autorizados guardados desde Telegram, sin automatización de descargas de terceros.
- El panel de nube muestra el progreso y errores de las descargas y subidas; no es necesario navegar a la tienda para consultarlo.

### Preparar la compresión nativa (una vez en tu Mac)

El Worker exige MP3 de 128 kbps para las subidas de colaboradores; AAC no es un sustituto válido. El framework firmado se construye desde el código fuente de LAME 3.100, con SHA-256 fijado y licencia incluida. Desde la raíz de NoiseCore:

```bash
bash scripts/prepare-ios-lame.sh
open NoiseCore.xcworkspace
```

El script requiere Xcode completo, herramientas de compilación y acceso al archivo fuente oficial. Prepara arm64 de iPhone y simulador en una carpeta local ignorada por Git. La compilación ordinaria de Xcode no descarga dependencias: incorpora y firma el framework preparado, o muestra aviso y solo permite subir MP3 compatibles si falta. El framework se prepara también en CI; la construcción y ejecución en iPhone todavía deben probarse.

La versión 0.4.3 adapta Inicio, Biblioteca, Buscar y los dos tamaños del reproductor a los componentes de la PWA propia de Nøise. Conserva la cola de cuenta/Share, añade marcadores desde el reproductor y adopta el ahorro de batería del sistema automáticamente. Queda pendiente la comparación visual en un iPhone/simulador.

La versión 0.4.2 publica la portada estática y metadatos mediante Now Playing, para la pantalla de bloqueo y Centro de control, sin un servidor adicional.

Cliente SwiftUI nativo para iPhone/iPad (iOS 17+). El producto compartido
`NoiseCore` se consume mediante una dependencia local de Swift Package
Manager. No hay WebView ni Electron; comparte con la PWA el nuevo contrato de cola de cuenta/Share. No sustituye
la PWA. El ejecutable `NoiseMac` mantiene su propio flujo de compilación.

## Abrir en Xcode

Desde la raíz del repo:

```bash
open NoiseCore.xcworkspace
```

El workspace raíz incluye el paquete compartido y el proyecto iOS; selecciona NoiseMac o NoiseiOS desde el mismo selector de esquemas. También se
puede abrir `Apps/NoiseiOS/NoiseiOS.xcodeproj` directamente: su referencia local
`../..` resuelve al mismo `Package.swift`. No copies la carpeta iOS fuera del repo.

El target iOS utiliza la resolución implícita de módulos Swift como medida de
compatibilidad con el escáner de dependencias de versiones recientes de Xcode;
no modifica el paquete ni el target macOS. Si aparece un error de módulos de
una compilación previa, cierra Xcode, abre el workspace y limpia la compilación
(Product → Clean Build Folder).

Elige el esquema **NoiseiOS** y un simulador iPhone, después Run (⌘R).
El SDK de simulador de este cliente se configura para ARM64 (Apple Silicon),
no para Rosetta/Intel. Los ajustes de macOS y de iPhone físico no cambian.
Si Xcode sigue reutilizando una arquitectura incorrecta, compila desde la raíz:

```bash
bash scripts/build-ios-simulator.sh
```

Este comando aplica ARM64 a todo el grafo de dependencias y comprueba el
binario y el módulo compartido. Para instalar y abrir la app en un simulador
ya iniciado, utiliza `bash scripts/build-ios-simulator.sh --run`.

Para un iPhone físico, selecciona tu equipo de desarrollo en Signing &
Capabilities, conecta el iPhone, activa Developer Mode si iOS lo requiere,
y elige ese destino antes de ejecutar. Si el identificador no está disponible
en tu equipo, cambia el identificador de bundle solo en el target iOS.

En Ajustes puedes importar el mismo JSON público de despliegue utilizado por
NøiseCore Mac/PWA, o introducir los endpoints y las credenciales públicas.
Pulsa **Validar** junto a Importar JSON: comprueba la configuración pública de
Supabase Auth y `/health` del Worker (debe responder `ready: true`), y conserva
la configuración validada en el dispositivo aunque aún no inicies sesión.
Si falla una comprobación, no sustituye la última configuración guardada.
La identidad del propietario y los permisos se comprueban mediante el acceso
de cuenta; no se guardan contraseñas en el JSON. En Simulator, para escribir
con el teclado del Mac, verifica I/O → Keyboard → Connect Hardware Keyboard.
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

## Tercera integración

- Transporte PCM compartido con macOS para archivos locales, preparación
  de transiciones con un reloj de muestras, reproducción continua opcional,
  ecualización, recuperación y controles de repetición y aleatorio.
- Editor de mezclas con curvas de volumen y bajos, velocidad y formas de onda
  para archivos locales; los flujos remotos conservan su transporte AVPlayer.
- Descarga automática de playlists por dispositivo, Wrapped anual con 20
  páginas, Capsule y presentación mensual de 12 páginas.
- Share/Party y control entre dispositivos mediante los RPC existentes;
  preparación y votación implementadas, aún no equivalen a sincronización
  completa y comprobada de extremo a extremo.
- Caché de chat y administración de aprobaciones y usuarios según permisos.
- Navegación paginada de álbumes, artistas y playlists de Deezer/Spotify,
  consulta de playlists y favoritas propias de Spotify e importación de
  coincidencias del catálogo autorizado. Ajustes de preparación y confirmación
  de Share, con cola del anfitrión preservada.

No es todavía paridad 1:1: faltan el runtime de Nøise K firmado para iOS,
integraciones externas, editor y gestos completos, refinamiento visual y
funciones administrativas avanzadas. Tienda se limita a catálogo de metadatos
y reproducción autorizada de biblioteca. La compilación de esta revisión
está pendiente de CI; audio, UI y servicios requieren pruebas de dispositivo.
