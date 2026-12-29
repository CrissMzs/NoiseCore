# NøiseCore · 0.84.5

Cliente **nativo** de macOS para Nøise, migrado del repositorio de CrissMzs
[sonora](https://github.com/CrissMzs/sonora). No utiliza Electron, Tauri, WebKit,
HTML, JavaScript ni una capa de navegación web.

Estado: **checkpoint de desarrollo nativo**. No es todavía una versión 1:1
terminada. La referencia auditada corresponde a Nøise **4.2.12**.

## 0.84.5 · iOS 0.5.2 — Mezclas sincronizadas y menor consumo

- Comprueba la revisión de biblioteca cada 8 s mientras el cliente está activo; guarda y recibe cambios de mezclas sin recargar.
- Mantiene la interfaz montada durante la restauración desde el tray y conserva las letras preparadas durante el relevo PCM.
- Reduce la frecuencia de dibujo y desactiva el desenfoque en vivo y el movimiento continuo del fondo por defecto; el desenfoque está disponible en Animaciones.

## 0.84.4 — Mezclas en pantalla completa y editor de escritorio (macOS)
- Las portadas comparten la animación de mezcla del miniplayer; el espacio original de letras se divide temporalmente y la letra entrante desplaza a la saliente. Los dos relojes se derivan de los frames PCM, con sus respectivos offsets, demoras y velocidades.
- Se prepara como máximo la portada y la letra de una pista próxima; se cancelan al ocultar la vista. Se reutilizan los recursos de la pista entrante en el cambio, sin crear otro temporizador ni una segunda animación.
- Editor en dos columnas: línea de tiempo y controles. Ondas estáticas ilustrativas; sin decodificación ni descarga al abrir. La muestra real se prepara únicamente al solicitarla; marcas y curvas siguen usando la duración del catálogo y las restricciones de mezcla.
- Comprobación estática y regresiones de reloj/geometría; compilación, experiencia visual y consumo pendientes de prueba en macOS real.

## 0.84.3 — Energía en segundo plano y recuperación de conexión (macOS)
- El reproductor simple abre archivos locales con AVPlayer, sin crear un grafo PCM; mezclas, gapless, crossfade, voz y normalización local conservan PCM. El lector compartido reutiliza ventanas de muestras sin reposicionar el decodificador en cada bloque; el tap de medición solo se instala si se necesita.
- Al cerrar la ventana se desmontan sus vistas y tareas; los relojes de presentación son más lentos sin ventana (Share activo conserva su cadencia), se acotan las recomputaciones de estadísticas, se agrupa su escritura en segundo plano y se mantiene la cola.
- Mostrar vuelve a montar las vistas, libera los slots de solicitudes de portadas canceladas y verifica la sesión y conectividad. Las portadas mantienen el caché en disco y renuevan una vez una URL firmada rechazada. El modo sin conexión elegido por el usuario se respeta.
- Pruebas de regresión añadidas; falta medir CPU/energía y verificar audio, mezclas y reapertura en una Mac real. Sin cambios de servidor ni de versiones iOS; los lectores y la red de portadas compartidos incorporan las correcciones de bajo nivel.

## 0.84.2 — Corrección de compilación

Centro de actividades compatible con el indexador de géneros compartido; capturas explícitas en las tareas de letras y subida.

## 0.84.1 · iOS 0.5.1 — Paridad de subida

Metadatos estructurados, comprobación de catálogo, duplicados por duración y colaboradores, portada compartida, comprobación de recibo R2 y cola persistente de indexación Deezer en ambos clientes nativos.

## 0.84.0 · iOS 0.5.0 — Nøise Connect
- El menú Transmitir muestra las instalaciones conectadas de la cuenta y permite transferir a este equipo o a otro.
- El origen entrega la posición y se pausa antes de que el destinatario recupere la cola.
- AirPlay continúa deshabilitado cuando la reproducción es remota; el menú Nøise Share/Transmitir sigue disponible.
- Requiere desplegar el SQL idempotente del repositorio PWA: `cloud/noise-device-control.sql`. Pendiente validar con dispositivos reales y el servidor.

## iOS 0.4.5 · Vinculación de Telegram
- Autenticación nativa TDLib opcional en iOS; API ID/hash y clave de base de datos en llavero por cuenta, recuperación de sesión, confirmación de identidad pública del bot seleccionado. No envía solicitudes al bot ni descarga medios.
- El framework se prepara desde TDLib oficial según [la guía iOS](Apps/NoiseiOS/README.md); queda pendiente probar Xcode y la autenticación real. No se modifica macOS, PWA ni backend.

## iOS 0.4.4 · Descargas, importación y tienda
- En iOS, cola de descarga persistente con pausa/reanudación, reintentos por archivo y calidad local, panel global y discografía por proveedor. Importación autorizada desde Archivos, preparación y subida por el contrato existente; encoder de iOS preparado con `bash scripts/prepare-ios-lame.sh`. Sin cambios en el cliente de Mac ni en el servidor.
- El bot de Telegram de macOS no está integrado en iOS; hay instrucciones para importar archivos propios/autorizados desde Telegram. La cola se recupera al volver al primer plano.
- Validación estática y nuevas pruebas de regresión; compilación Xcode y prueba de backend/hardware pendientes.

## 0.83.11 · Ahorro de batería e iOS 0.4.3
- iOS: Inicio con accesos, carrusel y recomendaciones; Biblioteca con Sessions, favoritos, descargas, marcadores y playlists; búsqueda por tipo y búsqueda global; reproductor adaptable con carátula, letras integradas y tres controles inferiores. Referencia: la PWA de Nøise; se conservan temas y servicios anteriores.
- macOS/iOS: el ahorro de batería del sistema suspende las decoraciones y portadas animadas; limita el trabajo de red en reposo y la memoria de imágenes. Se conservan la reproducción, letras cuando se solicitan y sincronización de cola/Share.
- Se mantiene el contrato Connect, sin cambios en PWA ni backend. Comprobación estática local; compilación y comparación visual pendientes en Xcode.

## 0.83.10 · Transporte y panel lateral compartido (macOS)
- Barra de título nativa visible; reproductor superior de 86 puntos, progreso blanco sin Liquid Glass y volumen de mayor ancho. Se conserva la vista previa de letras al arrastrar.
- Letras y cola comparten un panel derecho redimensionable; arrastrar el separador guarda el ancho en preferencias locales. Cerrar la cola recupera las letras si ya estaban abiertas sin cambiar de página.
- Se retiran las ondas de pantalla completa, las vistas y tareas de Moments y DJ de macOS. Flow, Nøise Data y credenciales de IA se conservan; no se eliminan datos históricos ni se modifica iOS o PWA.
- Comprobaciones estáticas y tests de regresión del panel. Compilación y validación visual pendientes en un Mac.

## 0.83.9 · Diseño translúcido de escritorio (macOS)
- Ventana de cristal nativo con desenfoque del escritorio real, paneles compactos, cabecera de álbum/artista/playlist, letras y transporte superior separados, corazón junto al título, volumen visible y nube global.
- Indicador de carga con trazo explícito sobre el botón; controles de reproducción y barra nativa Liquid Glass cuando la versión de macOS y el SDK lo permiten. Los temas antiguos permanecen comentados y se conserva su configuración.
- Toda la superficie resaltada de la fila reproduce la canción; artista, álbum, favoritos, créditos y menú mantienen sus acciones. AirPlay usa el selector de AVKit asociado a AVPlayer en un modo explícito que conserva la cola y posición; las mezclas y separación de voz requieren el motor PCM local.
- Para reducir consumo: solo un desenfoque, paneles con rellenos simples, barra a 4 Hz, giro de portada a 30 Hz y supresión de interpolación visual/sondeos cuando la ventana está oculta. Se respeta el modo de bajo consumo y reducir transparencia. No se modifica el reloj PCM ni la ventana de precarga.
- Comprobación estática y tests de regresión; pendientes validaciones de SDK, AirPlay físico, rendimiento e interfaz en Mac real.

## 0.83.8 · Estadísticas, actividad y recuperación de portadas (macOS)
- Una instantánea de estadísticas/racha/mapa calculada fuera de UI, con una sola tarea y actualizaciones pendientes agrupadas. Los cambios de periodo no reinician el cálculo ni dependen de la visibilidad/oclusiones.
- Nube con símbolo de fase, progreso real, espera, procesamiento, envío y error; detalle de importación con etapa, intento y hora de reintento. No cambia la autorización ni automatiza solicitudes externas.
- Carga estática de portadas independiente de la oclusión decorativa; reactivación al mostrar, tamaño inicial seguro y rechazo de trabajos de imagen cancelados. El panel de letra también reanuda la pista actual al recuperar la ventana, sin esperar a la animación.
- Pruebas de coalescencia/cambio de cuenta y reanudación de imágenes. Pendiente validar compilación y reproducción de los fallos en macOS físico.

## 0.83.7 · Estabilidad de letras y navegación (macOS)
- Panel lateral nativo de CoreText con búsqueda independiente, límite de espera, cancelación al cerrar/ocultar, sincronización y voces de fondo; no anima la jerarquía de navegación ni observa todo el reproductor.
- Navegación principal reducida; Tienda y Añadir música en Ajustes > General; DJ en Inicio. Fotos cuadradas de artista y álbum con controles a la derecha y tema monocromático más oscuro.
- Estadísticas y racha calculadas fuera del hilo principal; portadas animadas y recomendaciones de Inicio observan cambios específicos.
- Pruebas de ciclo de vida del panel nativo y del host SwiftUI con cola y navegación. Validación física de macOS aún necesaria.

## 0.83.6 · Ajuste de la cola nativa (macOS)

- La tabla dimensiona su documento al número real de filas y al ancho del área visible; difiere la actualización al terminar de montar la ventana. Las portadas incrustadas/locales también usan la piscina de trabajo y memoria acotada.
- Amplía la prueba nativa de 4096 filas a las dimensiones del documento y verifica que una cola restaurada con aleatorio acepte recomendaciones sin reiniciar la pista actual, manteniendo el límite por artista.

## 0.83.5 · Auditoría de cola, radio y carga de interfaz (macOS)

- Cola en NSTableView con reutilización de celdas, portadas de 128 px cancelables, actualizaciones agrupadas y salida inmediata sin transición de toda la biblioteca. El botón superior alterna la cola y la X vuelve a la ruta anterior.
- Selección individual en Inicio, Música, Recientes y búsqueda: solo la pista elegida; radio hasta 16 próximas pistas mediante Nøise ADN. Respeta reproducir todo, playlists y álbumes, repetición, modo offline y el aleatorio. La afinidad conservadora permite recomendaciones cuando faltan metadatos sin mezclar géneros/idiomas contradictorios. La cola sincronizada rechaza publicaciones de instantáneas obsoletas; no depende de que esté abierta la vista.
- Identificadores de cola reutilizados al guardar, filtrado de catálogo y construcción/ranking del grafo cancelables fuera de la UI, coalescencia de escritura local, combinación de estadísticas fuera del actor principal, observación limitada de controles y ventanas de 80 elementos en listas extensas. No altera las tablas del servidor.
- Pruebas de política de radio, preservación de metadata, escrituras coalescentes y montaje/cierre de tabla macOS con 4096 entradas sintéticas. Las pruebas no sustituyen una sesión real con reproducción, servidor, dispositivos y perfil del usuario.

## 0.83.4 · Atmósfera en movimiento y reapertura (macOS)

- Fondo oscuro multicolor de la portada con dos campos cromáticos de baja resolución en movimiento continuo (42 y 57 s), interpolados por Core Animation; respeta reducir movimiento. Ondas de mayor contraste limitadas al título, incluso mientras se buscan letras. Barra y cursor blancos, salida con X.
- «Mostrar» reactiva el contenido, cancela el aparcado durante la restauración asíncrona, desoculta la aplicación y reconstruye la vista si la ventana estaba cerrada/aparcada. Conserva la ruta, cola y reproducción. No sustituye la raíz de una ventana existente por una superficie vacía; las animaciones se suspenden cuando no es visible.
- Sin cambios en iOS/PWA. Pendiente validar la reapertura prolongada y el rendimiento visual en un Mac real.

## 0.83.3 · Diseño panorámico y letras fluidas (macOS)

- Dos columnas centradas y adaptables al tamaño de la ventana; portada, título/artista, favorito, progreso con tiempos y transporte básico. Sin volumen, Data, Connections ni otros módulos.
- Fondo cromático generado en una textura de 112×76 a partir de la portada, fuera del hilo principal; transición ligera y giro de portada con los keyframes de Nøise.
- Canvas nativo CoreText con caché de 56 composiciones de texto, centro vertical animado y relleno horizontal por palabra usando los intervalos del proveedor. Voces secundarias/solapadas conservan su propio reloj; una letra LRC sin tiempos de palabra no inventa sincronización.
- Se mantiene la búsqueda aislada, cancelación de resultados antiguos y plazo de 12 s; actualizaciones de controles acotadas, solo dibujo de letras a 30 Hz y ondas del título a 12 Hz mientras se reproduce. Pendiente revisión visual y de rendimiento en macOS real.

## 0.83.2 · Aislamiento nativo del reproductor expandido (macOS)

- Sustituye el reproductor expandido SwiftUI por un único montaje AppKit con controles, portada estática, texto nativo y ondas del título. No existe un árbol de letras SwiftUI ni un indicador animado durante la búsqueda.
- Búsqueda de letras totalmente separada del modelo de navegación, con prioridad a descarga/archivo local/caché. Tarea de utilidad cancelable, entrega incremental y límite visual de 12 s con reintento; salir por el botón o Escape no espera al proveedor.
- Renderiza como máximo nueve líneas cercanas y cuatro voces secundarias; conserva sus marcas de tiempo, colorea las palabras con su progreso y permite desplazarse y saltar a una línea sin crear toda la jerarquía de la letra.
- Registro de hitos en Console (categoría ExpandedPlayer, sin nombres de canciones), guardas estructurales. Si continúa el bloqueo, obtener una muestra del proceso en Monitor de Actividad; pendiente verificar en hardware real.

## 0.83.1 · Reproductor expandido ligero (solo macOS)

- La biblioteca y el reproductor expandido se montan de forma excluyente, sin transición de ventana completa; el audio y la ruta de navegación se conservan.
- Portada estática con transición entre canciones, título, favorito, controles mínimos, progreso y letras sincronizadas; sin módulos Data, Connections, Universe, Moments, fondos de gran tamaño ni vídeo en esta vista. Las ondas se recortan al título a un máximo de 15 Hz, sin instalar un medidor de audio.
- Lectura y preparación de letras fuera del hilo principal; solo las voces activas actualizan su progreso, con sincronización de palabras conservada.
- Connections y Universe retirados del cliente Mac, conservados en iOS. Nøise Data permanece disponible fuera del reproductor. Pendiente comprobar la apertura y consumo real en hardware Mac.

## 0.83.0 · Perfil, actividad y colecciones (macOS)
- Perfil propio con racha global, identidad, acciones rápidas, artistas recientes y playlists públicas; perfiles de amigos con actividad autorizada de Nøise Social.
- Burbujas de actividad en el borde derecho de Inicio, ampliables al pasar el cursor, con carátula, perfil, canción y like por escucha.
- Bandeja de mensajes con avatares y vista previa local, cabecera de chat con perfil/actualizar/Blend, adjuntos de música sin burbuja.
- Música con búsqueda local, reproducción y descarga automática; encabezados de colecciones con navegación de propietario/artista, portadas y controles nativos.
- Sin cambios de versión o interfaz en iOS ni en la PWA. Se requiere QA visual en macOS.

## 0.82.1 · Portada en el sistema (iOS 0.4.2)

- Publica la carátula estática mediante `MPMediaItemPropertyArtwork` y el estado nativo de reproducción en macOS. Compatible con consumidores de Now Playing como el Centro de control y, según su configuración/versión, Boring Notch.
- iOS publica la misma información para pantalla de bloqueo, Centro de control y accesorios compatibles. Usa las portadas locales cuando existen, limita la imagen del sistema a 768 px y cancela resultados obsoletos. No se abre un endpoint ni se comparten URLs privadas.
- Corregida la verificación ARM64 de CI iOS: el archivo de entrada debe preceder a `-verify_arch`.

## 0.82.0 · Rendimiento y reposo de macOS

- Apaga animaciones, vídeos y medición visual cuando la ventana no es visible; libera la jerarquía de navegación al minimizar, ocultar o cerrar a bandeja sin perder el modelo de reproducción. Los editores de ajustes/mezclas abiertos conservan su estado.
- Tras 12 s oculto, libera cachés transitorias y, si está en pausa y no hay una preparación Share activa, el decodificador y el motor de audio. Una canción en reproducción sigue sin interrupciones; al reanudar se usa el archivo local primero.
- Portadas ajustadas a píxeles de pantalla, caché de 12–48 MiB de coste estimado, hasta 1–3 trabajos compartidos, cancelación al salir la última vista, menor concurrencia con 8 GB o presión de memoria y una descarga simultánea nueva en segundo plano.
- Cola y reproductor expandido con suscripciones específicas; intervalos de comprobación más lentos cuando están inactivos, sin cambiar la frecuencia de la barrera Share.
- Auditoría estática; medir CPU/RAM y fugas de memoria reales con Instruments en macOS. Consulta `docs/PERFORMANCE.md`.

## 0.81.0 · Caché móvil de reproducción (solo macOS)

- Mantiene la pista actual, hasta dos anteriores y dos siguientes según el orden real de la cola, incluido el aleatorio. Precarga en disco y una transferencia de baja prioridad a la vez, sin esperar a completar la precarga para empezar a escuchar.
- Retira únicamente copias temporales fuera de la ventana; conserva archivos en uso y descargas permanentes. Respeta modo offline, presión de memoria, otras transferencias y un límite de 32 MiB por pista temporal.

## 0.80.1 · Recuperación de cola
- Persiste la fecha del último cambio de orden local y recupera cambios recientes tras cerrar la aplicación antes de una sincronización. El servidor conserva la prioridad de un dispositivo remoto activo.
- Evita que una sesión de invitado sustituya la cola personal.

## 0.80.0 · Cola entre dispositivos y reproductor macOS

- Cola persistente de cuenta y de Nøise Share; mismo orden, canción, posición, aleatorio y repetición en PWA 4.4.x, iOS y macOS. La sincronización usa identificadores de catálogo y revisiones; no sincroniza archivos locales ni toca canciones o playlists.
- Nøise EQ de diez bandas temporalmente desactivado en macOS, incluida la ruta PCM y de streaming; el código y las preferencias se conservan. iOS no cambia su EQ.
- Reproductor expandido minimalista, ondas a todo el ancho, enlaces de artistas y giro de carátula con keyframes de la PWA.
- Letras con voz secundaria en su propia línea temporal y progreso de palabra real; la precisión depende del proveedor. Compilación Apple y pruebas simultáneas en dispositivos pendientes de CI/QA.

## 0.79.0 · macOS · Discografía y centro de descargas

- Catálogo integrado de artistas por páginas de Spotify o Deezer, conservando las colecciones locales y distinguiendo álbumes, EP, sencillos y lanzamientos sin clasificar.
- Centro de descargas con mosaicos, estado de cola y colecciones offline. Las listas de estas colecciones solo contienen canciones guardadas.
- Diagnóstico de recepción de Telegram: distingue mensajes repetidos, archivos distintos y excedentes sin conciliar. El aviso persistente presenta las opciones de la última respuesta que requiere atención; los menús de pistas tienen estado neutro. Sin cambios en la automatización del bot. La transferencia Telegram con sesión real sigue sin validarse.

## 0.78.2 · Toolchain de macOS
- El empaquetado requiere Xcode completo, selecciona automáticamente la instalación estándar si estaban activadas las Command Line Tools y ejecuta Swift mediante xcrun. Comprueba Xcode y SDK antes de instalar dependencias o compilar; evita los errores de macros SwiftUI causados por CLT.
- Si una compilación anterior utilizó otro toolchain, selecciona Xcode con `sudo xcode-select --switch /Applications/Xcode.app/Contents/Developer` y limpia los artefactos con `xcrun swift package clean`.

## 0.78.1 · Empaquetado macOS
- Comprueba Homebrew y las dependencias nativas antes de compilar; reconoce /opt/homebrew/bin/brew aunque no esté en el PATH. Instala LAME y TDLib cuando falten.
- Genera el paquete en un directorio temporal y solo publica la aplicación una vez verificados el icono, el ejecutable, las bibliotecas y la firma. Una compilación fallida no sobrescribe la anterior.
- Muestra progreso al descargar ONNX Runtime.

## 0.78.0 · Aislamiento de la interfaz macOS

- Ajustes y editor de mezclas en un host de presentación independiente; navegación, portadas, filas, transporte y actividad reciben únicamente los cambios relevantes.
- Edición con índice de pares, límites de transiciones en memoria, ondas reutilizables de una sola lectura secuencial y previsualización PCM con motor independiente del actor UI. Abrir el editor ya no pausa la música; solo se pausa al previsualizar.
- El guardado de la biblioteca pasa por una cola serial en segundo plano y el editor espera confirmación de escritura local. La sincronización rebasea los cambios pendientes fuera del hilo principal.
- Las comprobaciones de inicio de sesión de macOS y la lectura/decodificación de portadas salen del hilo principal. Sin cambios de datos de producción ni de la PWA.
- La compilación y las pruebas de interacción (Instruments / MacBook Air M2) deben confirmar el rendimiento real; no se ha medido aquí.

## 0.77.1 · Mezclas y rendimiento macOS

- Mezclas existentes de PWA: pares y marcas originales sincronizados; extensión visual de la barra hasta la marca de salida, sin cambiar el reloj de audio. Preparación local anticipada y alternativa de reproducción normal si una fuente no está lista.
- Editor nativo basado en el editor de Nøise: dos ondas, curvas de volumen y bajos, marcas, duración, velocidad, previsualización, presets y guardado. Archivos locales primero; fuentes de biblioteca autenticada se preparan temporalmente solo si faltan.
- Tarjetas de Audio y descargas aisladas del modelo global, actualización de progreso acotada, medición de almacenamiento a demanda y preferencias en la cola de escritura.

## 0.76.1 · Rendimiento macOS

- Ajustes de audio cargados de forma diferida; EQ y crossfade aplican cambios al soltar el control. Animación de selección de pestaña sin animar toda la página.
- El reloj de reproducción no reconstruye el transporte completo, las tarjetas de Inicio ni los ajustes de audio. Moments prepara su recomendación en segundo plano.
- Consultas e índices locales reutilizados; estadísticas y estado de reproducción guardados en una cola de escritura ordenada. Las claves SHA-256 de descargas existentes no cambian.
- Para ejecutar en modo optimizado: `bash scripts/build-app.sh` (macOS Apple Silicon). En iOS: `open Apps/NoiseiOS/NoiseiOS.xcodeproj`.

## 0.76.0 · Centro de actividad macOS

- Nube fija en el transporte, reproductor expandido y Ajustes: estados reales de descargas locales, importaciones, sincronización, Nøise K y otros trabajos. Aviso persistente de solicitudes pendientes de Telegram, sin modificar el flujo de su servicio.

## Primer hito

- SwiftUI de escritorio: navegación, inicio, búsqueda local, biblioteca,
  favoritos, playlists, álbumes y artistas, mini-player y reproductor expandido.
- Reproducción nativa AVPlayer de archivos locales, descargas y URLs firmadas
  del Worker; controles multimedia de macOS, cola, repetición y aleatorio.
- Acceso con email, validación de membresía del Worker, sesión cifrada por el
  llavero, catálogo paginado y caché separada por despliegue/cuenta.
- Cambios de favoritos y playlists mediante diario local y sincronización CAS
  con el RPC existente; letras LRCLIB y almacenamiento local, además de la
  primera migración de las reglas de tiempo y curvas de Mix Mode (sin conectar
  aún a un motor de mezclas).
- Apariencia clara, oscura, OLED y sistema con ocho acentos de la PWA.

## Tu MacBook Air M2

Requisitos: macOS 14 o posterior y Xcode completo con Swift 5.9+ (Command Line Tools por separado no son suficientes para las macros de SwiftUI en SDK recientes).
No se necesita Node ni Docker. Para Telegram y Nøise K completos utiliza el paquete macOS: TDLib y ONNX Runtime se incorporan durante el empaquetado. Instala [Homebrew](https://brew.sh) antes de ejecutar el script; el script instalará LAME y TDLib cuando falten.

```bash
git clone https://github.com/CrissMzs/NoiseCore.git
cd NoiseCore
open NoiseCore.xcworkspace
```

El workspace raíz reúne los esquemas **NoiseMac** y **NoiseiOS**. En Xcode selecciona el esquema **NoiseMac** y ejecuta con ⌘R.
Alternativamente, compila y empaqueta de forma local:

```bash
swift test
bash scripts/build-app.sh
open 'dist/Nøise.app'
```

La aplicación de desarrollo se firma ad hoc de forma local; todavía no se
distribuye con Developer ID ni notarización. El workflow macOS compila las
pruebas y genera el ZIP de la aplicación cuando puede ejecutarse.

## Conectar con Nøise

1. En la PWA actual, exporta el archivo JSON de configuración de Credenciales.
2. En NøiseCore entra a Perfil → Ajustes → Cuenta → Importar configuración.
3. Inicia sesión con el mismo correo y contraseña. No hay que crear otro usuario,
   bucket o base de datos.
4. La aplicación conserva el catálogo y los cambios pendientes en Application
   Support; los tokens se guardan en el llavero de la cuenta de macOS. Sin
   credenciales se puede elegir una carpeta local desde Biblioteca/Almacenamiento.

El JSON de configuración contiene únicamente `supabaseUrl`, `supabaseKey`
(clave anon o publishable), `workerUrl` y `ownerId`. Nunca utilices una clave
service_role, una clave secreta de R2 ni guardes un token en el repositorio.
No se han ejecutado migraciones ni escrituras administrativas contra
producción; las operaciones de biblioteca solo se envían por acciones del
usuario autenticado.

## Novedades 0.75.1

Vinculación de sesión Telegram a la identidad de cuenta, desvinculación local explícita y validación de duración real de instrumentales antes de activar Nøise K.

## Novedades 0.75.0

- Telegram: seguimiento continuo de la autorización, comprobación de identidad
  de la cuenta y recuperación de sesión cerrada; credenciales en llavero.
- Nøise K: comprobación real del runtime y checksum del modelo, cancelación
  serializada, validación de espacio y del instrumental generado.
- La interfaz actual se acepta como referencia provisional; el nuevo diseño
  se realizará en una fase diferente. No se modifican las pantallas generales.
- Para usar Nøise K en Mac, ejecuta `bash scripts/build-app.sh` y abre
  `dist/Nøise.app`; el Run de Package.swift sin runtime no puede separar voz.
  El workflow incluye inferencia con el modelo fijado y una señal de prueba
  artificial; aún se requiere confirmar la sesión Telegram del propietario.

## Novedades 0.74.0

- Wrapped anual con calendario de México, entrada independiente y veinte historias; Capsule de 50 pistas.
- Descarga automática de playlists por dispositivo. Recuperación acotada de reproducción estancada.

## Novedades 0.73.1

- Ondas de audio en letras del reproductor panorámico, incluido modo carro.

## Novedades 0.73.0

Ajustes nativos con navegación animada, tema monocromático predeterminado para nuevas configuraciones, panel de letras lateral persistente, transporte superior redistribuido, apertura visible y opción de inicio de sesión macOS, miniaturas de playlists con caché local y lectura de letras LRC enriquecidas locales.

## Novedades 0.72.0

Icono nativo de Nøise en la barra de menús: cerrar la ventana principal deja la reproducción y las tareas de la aplicación en segundo plano y oculta el icono del Dock; Mostrar reabre la ventana, Cerrar termina el proceso. El cierre explícito conserva los datos pendientes.

## Novedades 0.71.0

Procesamiento de audio nativo en streaming progresivo compatible mediante MediaToolbox: ecualización, normalización y amplitud visual sin descargar la pista de nuevo. Se conserva la reproducción cuando el formato no admite el tap.

## Novedades 0.70.0

Índice de géneros y ADN reanudable con Spotify y Deezer, sincronización al importar y preparación de audio Nøise K sin descargar permanentemente. La revisión externa queda fuera del avance de implementación.

## Novedades 0.69.0

Edición de álbum y portadas compartidas, numeración desde ediciones verificadas, normalización y recuperación de metadatos por lotes, galería de fotos del artista, optimización del original y limpieza R2 con confirmación triple. Las operaciones de mantenimiento usan exclusivamente los contratos existentes y conservan copias locales. El Worker limita las sustituciones no streaming a 25 MiB; se informa ese límite sin cambiar producción.

## Novedades 0.68.0

Panel administrativo nativo de métricas R2 y PostgreSQL mediante las APIs existentes, con permisos del propietario, paginación validada, simulador de crecimiento con los parámetros congelados de la PWA y consulta solo por acción explícita para limitar consumo. No cambia producción ni ejecuta operaciones de mantenimiento. Se mantiene el registro de paridad visual y de funciones pendientes.

## Novedades 0.67.0

Cabeceras inmersivas de álbum, artista y playlist con mosaicos de 2–4 portadas, diseños anteriores conmutables, pantalla de playlists públicas coherente y selector múltiple de canciones. Descarga automática usando el campo auto compartido de la PWA; cambios persistidos en la biblioteca y planificados en cola nativa sin eliminar descargas existentes. El diseño panorámico de macOS permanece fijo: los estilos de carátula anterior/nuevo de la PWA afectan su disposición vertical móvil, no el transporte de escritorio. Pendiente validar apariencia y comportamiento reales en Mac y con servicios vinculados.

## Novedades 0.66.0

Corrige la inferencia trigonométrica de Connections, añade cola Telegram autorizada con detección de faltantes y finalización por prueba de entrega, recepción inline del bot y seguimiento de subidas. Nøise K permite descargar y preparar canciones remotas de forma persistente y activar el PCM local bajo petición.

## Novedades 0.65.0

Marcadores musicales con CAS, enlaces temporales por posición y página nativa, atmósfera Moments continua con constelaciones, ondas PCM Flow y DJ, tarjeta panorámica integral, árbol Song DNA, Connections por sectores y ajustes ES/EN con diccionario original. Quedan validación real de servicios, traducciones dinámicas y comparación en Mac.

## Novedades 0.64.1

Búsqueda directa de Telegram con paginación, selección autorizada y recuperación de solicitudes; conteo de audios esperados. Pendiente validación con una sesión real.

## Novedades 0.64.0

Telegram mediante TDLib con API ID y hash en llavero, autenticación nativa y cola recuperable desde Spotify/Deezer. Intercambio temporal Nøise K opt-in, siete ramas de Connections, aprendizaje local de Moments/ADN, continuidad Flow y DJ offline, respuestas Data persistentes. Validación funcional de servicios reales y refinamiento visual pendientes.

## Novedades 0.63.0

Caché persistente de letras por cuenta, pista y proveedor, con límite de 24 MiB y 1500 entradas, separada de las descargas explícitas. El panel de almacenamiento contabiliza subidas, Nøise K y caché de letras. La 0.61.0 compiló y empaquetó el binario con 138 pruebas correctas.

## Novedades 0.62.0

Reintentos persistentes a 15, 60 y 180 segundos que no bloquean la siguiente subida, límite de espacio temporal y comprobación de cuenta durante la subida. Las aprobaciones confirmadas actualizan el historial local sin eliminar música.

## Novedades 0.61.0

Editor de orden de playlist con arrastre y controles de teclado/cursor, borrador local que conserva referencias no disponibles y replay seguro ante altas o bajas remotas. Reordenamiento de próximas canciones sin reiniciar una transición PCM comprometida.

## Novedades 0.60.0

Administración nativa del catálogo: edición de artistas y álbum por el propietario, borrado de canción en R2 con confirmación y permisos renovados, conservación de descargas locales. Matriz de paridad consolidada; faltan pruebas del servidor, Telegram y otros flujos marcados.

## Novedades 0.59.0

Subida manual autorizada, compresión MP3 local de 128 kbps por bloques, metadatos editables, cola persistente y recuperación por ID. Realtime incorpora aprobaciones por lotes de veinte. Pendiente verificar en macOS y con el Worker real.

## Novedades 0.58.0

Inicio con iluminación de la portada real, ondas decorativas y botones de alto contraste. Tarjetas y navegación con respuesta al cursor. Connections usa una nebulosa nativa y ondas según la amplitud real del audio PCM. Las animaciones respetan Reducir movimiento y el medidor se activa solo con el mapa visible.

## Novedades 0.57.1

Corrige el progreso indeterminado de descargas. El checksum de ONNX Runtime 1.23.2 se fija al que verificó la compilación 0.56.1, con 131 pruebas aprobadas y paquete completo.

## Novedades 0.57.0

Límite inteligente según memoria, temperatura y ahorro de energía. Cuando termina una descarga conocida se actualiza su disponibilidad sin reconstruir el catálogo y se reducen actualizaciones de progreso repetidas.

## Novedades 0.56.1

Incorpora al empaquetado el segundo método de verificación de la distribución anunciado en 0.56.0.

## Novedades 0.56.0

Tienda sin conexión con búsqueda local, cambio automático de Spotify a Deezer al fallar la consulta inicial, paginación con proveedor fijo y acciones de colección por coincidencias. Reproducción sin red desde la primera canción disponible. Se admite la página oficial de la distribución como fuente secundaria del checksum.

## Novedades 0.55.0

Inicio con tarjeta mensual, accesos a discos y artistas, Música y Recientes. Avisos no bloqueantes y novedades locales. Liquid Glass usa la API nativa con SDK y macOS 26 compatibles y material en sistemas anteriores. Se registra el resumen de la dependencia pública para estabilizar la descarga tras un HTTP 403.

## Novedades 0.54.0

Song DNA desde el menú del reproductor, créditos locales y consulta Deezer con validación de canción, artista, álbum e ISRC. Caché por cuenta y cuatro grupos de créditos. Falta replicar el mapa animado completo.

## Novedades 0.53.0

Bandeja Realtime por cuenta, chats sin leer, historial local y avisos opcionales para mensajes, likes, descargas, Share y aprobaciones. Se detiene al pasar a sin conexión. Pendiente validar entrega con dos cuentas y permisos de macOS.

## Novedades 0.52.0

Cola local Nøise K de hasta treinta canciones por cuenta. Pausar, reanudar, quitar, reintentar y continuar después de errores o reinicios. Las conversiones interrumpidas se reinician por canción.

## Novedades 0.51.0

Nøise K en Audio y reproductor. Instalación opcional, procesamiento local cancelable hasta seis minutos, archivo por cuenta, mezcla de voz con reloj PCM y respaldo original. Las transiciones de Mix Mode conservan el audio original. Faltan la cola de varias pistas y el intercambio temporal.

## Novedades 0.50.1

El paquete Swift externo devolvió 404. La compilación de la app usa el runtime de Microsoft para Apple Silicon, verifica el resumen de la distribución y comprueba la carga de la biblioteca. Las pruebas de DSP no requieren descargar el runtime.

## Novedades 0.50.0

Motor de Nøise K por bloques estéreo a 44,1 kHz con Accelerate y ONNX Runtime, verificación SHA-256 del modelo de la PWA y almacenamiento local. Pruebas de reconstrucción sintética. Pendiente integración de los controles y validación con el modelo real.

## Novedades 0.49.0

ADN en Usuarios para el propietario, con filtro, conteos, afinidades y desglose de hasta cien decisiones. Usa GET /admin-adn sin persistir el historial consultado. Falta validar permisos y datos con cuentas reales.

## Novedades 0.48.0

La transición visual de mezcla utiliza los frames del audio PCM, incluso al pausar, en transporte y vista panorámica. Caché temporal disponible sin red sin marcar descargas permanentes. La lista de pistas se reconstruye al cambiar el catálogo, la carpeta o las descargas. Falta validar la salida de audio y video en hardware.

## Novedades 0.47.0

Inicio con siete módulos configurables por cuenta, tarjetas navegables, top diez, selección diaria y canciones olvidadas a los treinta días. Se filtra por disponibilidad local y se respeta Reducir movimiento. Falta la tarjeta mensual y validar la presentación en Mac.

## Novedades 0.46.0

Inicio sin red conserva las pistas remotas de la cola y selecciona una disponible. Progreso de importación por cuenta y página, pausa, reanudación manual y recuperación antes de guardar. Las listas externas que cambian durante la pausa pueden alterar la posición.

## Novedades 0.45.0

Spotify con autorización PKCE y llavero por cuenta, selector de proveedor, búsqueda global y tienda, importación de likes y playlists por coincidencias en lotes de 999 con descarga opcional. Redirección com.crissmzs.noisecore://spotify/callback. Pendiente validar con OAuth real y reanudar importaciones interrumpidas.

## Novedades 0.44.0

Afinar sesión con cuatro controles persistentes y notas proactivas locales tras 12 segundos de escucha, tres entradas y dos minutos. Pendiente contraste del ranking con el grafo web.

## Novedades 0.43.0

Wrapped con canción del mes en bucle, reintento, silencio y restauración de sesión. Panel rápido de favoritas y playlists, acceso a portadas y tutorial de fijación. Validación de hardware pendiente.

## Novedades 0.42.0

Detección nativa de red, recuperación de descargas y sincronización al reconectar respetando la preferencia manual. Se vuelve a comprobar el archivo local tras obtener una firma. Pendiente prueba de corte de conexión real.

## Novedades 0.41.0

Reanudación en bloques de 2 MiB con ETag fuerte, control de rango, aislamiento de archivos parciales y alternativa de descarga completa. Pendiente validar respuestas del Worker real.

## Novedades 0.40.1

Adjuntos de canción, perfil y playlist pública compatibles con la PWA, tarjetas de invitación y lectura de chat local en modo sin conexión. Corrección de compilación de luminancia. Pendiente prueba entre cuentas.

## Novedades 0.40.0

Paleta dinámica global por portada con segunda dominante, tonos HSL y contraste de la PWA, superficies OLED y caché acotada. Comparación visual pendiente.

## Novedades 0.39.0

Acento por carátula, giro configurable, reloj del modo carro, Liquid Glass parcial con material nativo, foco y aparición por niveles en Connections. Faltan refracción óptica y comparación visual.

## Novedades 0.38.0

Collage de cuatro portadas, animación de Blend tras aceptación, almacenamiento por categoría y recuperación de carpeta en segundo plano con actualización manual. Pendiente validación visual.

## Novedades 0.37.0

Forma de onda local, letra al arrastrar la barra, selección de fragmentos para compartir, archivos LRC junto al audio y cola recuperable sin conexión. Pendiente comparación en hardware.

## Novedades 0.36.0

- Almacenamiento sin cuenta: se recuerda la carpeta elegida, metadatos y portadas extraídas en caché; se recuperan las canciones cuyos archivos siguen disponibles y se restaura la cola sin tener que elegir la carpeta de nuevo. Desvincular elimina el índice local sin borrar los audios.
- El modo sin conexión explícito evita iniciar sincronizaciones de catálogo, biblioteca y estadísticas, cancela las que están en curso y retoma la sincronización al desactivarlo. Las portadas locales y descargadas se consultan primero.
- Indicador Nøise animado de la canción activa, estático cuando se pausa o se solicita reducir movimiento. Las filas solo reciben cambios de identidad/estado, no las actualizaciones del reloj; transiciones de selección y portada con respeto a accesibilidad. Las portadas animadas llenan la máscara y no muestran vídeo de otro álbum.
- QA de interfaz, audio y almacenamiento en hardware real pendiente.

## Novedades 0.35.0

- Actividad social Realtime, caducidad, reproducción/pausa por identidad de escucha, likes y centro de notificaciones de actividad/Share. Compartir la escucha se activa explícitamente por cuenta en el Mac (preferencia web local no disponible); chat global y top musical compartido siguen pendientes.

## Novedades 0.34.0

- Edición de nombre y foto de perfil, preparación del JPEG de 24 KiB, referencia R2 verificada y reutilización de la caché nativa. Foto real en el transporte y perfiles, directorio por cuenta, invalidación Realtime de perfiles/amistades y rotación confirmada del código de amigo. Sin migraciones en producción.

## Novedades 0.33.0

- Búsqueda global Deezer integrada: activación directa o pregunta cuando no hay coincidencias locales, espera de 550 ms, dos consultas simultáneas, hasta 20 filas por tipo, cancelación por consulta/cuenta y resultados parciales. Navegación de artistas, álbumes y playlists; canciones existentes reproducibles y previews públicas separadas. Spotify y flujos de importación siguen pendientes.

## Novedades 0.32.1

- Normalización adaptativa de audio PCM siguiendo la energía RMS de Nøise, límites de ganancia, protección por pico y suavizado; se conserva la preferencia y los ajustes previos. El reloj y las curvas de mezcla no se modifican. Streaming AVPlayer y medición de audio real pendientes.
- Refuerzos de Share/Party en transferencia de dispositivo, señales de borrado y fin de votación.

## Novedades 0.32.0

- Nøise Share y Party nativos: invitaciones, modo anfitrión o ambos, barrera de preparación y comienzo por generación/reloj del servidor, comandos remotos, señal Realtime privada e integración con el transporte. Propuestas, un voto por usuario y ganador siguiente mediante el RPC existente. La prueba de sincronía con dos cuentas y audio físico sigue pendiente.

## Novedades 0.31.1

- Resultados en ventanas de 40 elementos por sección, ampliables con Mostrar más, igual que la PWA. Secciones vacías explícitas, fichas nativas de artistas, álbumes, géneros y playlist con los metadatos y portadas reales.

## Novedades 0.31.0

- Búsqueda musical con normalización de acentos/puntuación, ranking exacto primero y tolerancia tipográfica acotada solo cuando no hay coincidencias, títulos/álbum/artista/tags/géneros. Índice reutilizable y caché de consultas. Destacados de artista/álbum/género, historial de reproducción y categorías por tamaño de biblioteca, filtro offline.

## Novedades 0.30.0

- Nøise Selection desde búsqueda por artista: selección temporal de hasta 50 canciones con referencia representativa, filtros de escena/idioma/afinidad, radio nativa, alternancia tres propias y una descubrimiento; regeneración y guardado explícito con portada. El ranking de búsqueda y la equivalencia numérica del motor de radio con PWA aún requieren comprobación.

## Novedades 0.29.0

- Portadas personalizadas con selección de imagen nativa, recorte cuadrado, límite 24 KiB, caché por cuenta y conversión al identificador R2 r2j existente durante sincronización. Eliminación solo de la referencia en la playlist; no se borran imágenes de R2.

## Novedades 0.28.0

- Descarga automática por favoritas, álbum, artista o catálogo íntegro; reglas locales por cuenta, cola acotada a seis elementos, cancelación selectiva y exclusión de archivos eliminados manualmente hasta reactivar la regla. Las descargas manuales no se cancelan al desactivar una colección.

## Novedades 0.27.0

- Artistas: cinco canciones destacadas según escuchas, últimos usos y altas; discografía por año, propias y apariciones; otros álbumes del artista en detalle. Búsquedas recientes por cuenta (cinco visibles, eliminación individual y limpieza). Destacados Nøise Selection y lanzamientos externos aún pendientes.

## Novedades 0.26.0

- Usuarios colaboradores desde Aprobaciones: listado paginado, alta, suspensión/reactivación, cambio de contraseña, rol de moderador con sus cuatro permisos y eliminación confirmada. Revalida los permisos del Worker antes de cada consulta o acción; no persiste contraseñas ni toca cuentas de producción durante el desarrollo.

## Novedades 0.25.0

- Recientes de Inicio por origen real de reproducción: álbum y playlist se muestran como colecciones y abren su vista; canciones iniciadas individualmente siguen siendo canciones. Historial por cuenta, validación de pertenencia, migración de historial antiguo, origen de álbum persistente y orden de playlists al empezar la reproducción, no al navegar.

## Novedades 0.24.0

- Perfiles públicos y playlists vinculadas con RPC noise_profile_view y noise_follow_list: navegación desde Amigos, paginación, fichas, guardar/quitar y reproducción de la colección original. No duplica una playlist vinculada; revalida el acceso al entrar. Actividad musical de amigos, perfiles editables y mezclas del propietario en playlists vinculadas pendientes.

## Novedades 0.23.0

- Compartir canción con enlace de invitado de 24 horas validado contra el Worker; creación explícita, copia y panel de compartir de macOS. Compartir playlists públicas con código SNR persistente mediante noise_live_playlist, resolución y vista previa reproducible desde biblioteca. Seguir playlists vinculadas, referencias de chat y enlaces PWA aún pendientes.

## Novedades 0.22.0

- Solicitudes y aprobaciones desde Ajustes: paginación del Worker, permisos efectivos del moderador, acordeones por álbum y remitente, publicación individual o por álbum, rechazo con confirmación explícita y progreso persistente mientras se navega. Gestión de cuentas y señal Realtime del catálogo aún pendientes; no se hacen mutaciones hasta una acción autorizada del usuario.

## Novedades 0.21.0

- Retratos de artistas desde el Worker/R2 de Nøise, caché por cuenta y lectura pasiva acotada para Connections/Universe. Al entrar al perfil, y únicamente allí, se permite el POST automático de Deezer como máximo cada 24 horas. Galería de reemplazo y sincronización por índice aún pendientes.

## Novedades 0.20.0

- Preparación especulativa de la siguiente pista en disco, limitada a 32 MiB por transferencia y 128 MiB de caché por cuenta. Primero las descargas y archivos locales. No bloquea el streaming ni reinicia la pista actual; solo anticipa PCM cuando hay buffer suficiente. La primera transición desde streaming AVPlayer y el audio remoto a baja velocidad aún requieren validación.

## Novedades 0.19.0

- Tienda integrada Deezer: búsqueda paginada de canciones, artistas, álbumes y playlists; expansión de colecciones y coincidencias con biblioteca. Preview público aislado del player, con círculo de progreso, pausa segura y retorno condicionado.
- Spotify OAuth, importaciones autorizadas, tareas de tienda y moderación aún pendientes.

## Novedades 0.18.0

- Control entre dispositivos: mismo RPC, identidad de instalación, propietario por lease, transporte remoto, chip de dispositivo activo, comandos y transferencia al Mac. Solo la sesión propietaria emite audio.
- Polling de respaldo; señal Realtime global, liberación anticipada al salir y verificación cruzada con iOS pendientes.

## Novedades 0.17.0

- Nøise Data: acordeones en reproductor, artista y álbum; relay SSE nativo, descripciones cacheadas por cuenta, validación de tres preguntas y respuestas de seguimiento. Reintentos de red y cancelación.
- Song DNA de Deezer, animación exacta de texto y verificación con cuenta/proveedor reales pendientes.

## Novedades 0.16.0

- Moments: historial por franja con sincronización acumulativa sobre el RPC existente, selección por hábitos y fondo nativo que cambia según la hora. Vista previa de 00:00–23:59.
- Modo carro desde el reproductor abierto explícitamente; reloj de 24 h y letras panorámicas. Fase lunar aproximada y cielo ilustrativo (no carta astronómica). Ajustes visuales y comparación en Mac pendientes.

## Novedades 0.15.0

- Nøise DJ local/híbrido: mismos comandos y contrato de intención JSON del relay autenticado, credenciales selladas en Llavero, historial y modo perpetuo sin repeticiones.
- La IA se activa explícitamente; sin ella se buscan candidatos locales. Ask no cambia la reproducción. DJ oculta aleatorio y repetición. Afinado avanzado, proactividad, Data y validación en cuenta real pendientes.

## Novedades 0.14.0

- Wrapped mensual con doce historias, rachas, obsesión, géneros, personalidad y mapa de actividad escalado por mes; Capsule temporal que solo crea una playlist al confirmar Guardar.
- La música de fondo del recap, sus animaciones y la comparación con datos reales de la cuenta quedan pendientes.

## Novedades 0.13.0

- Connections/Universe nativos: anillos acotados, ramas sin duplicados, zoom, desplazamiento y candidatos reales por crédito principal. Sin expansión automática del reproductor.
- Fotos compartidas de artistas, animaciones completas, Moments y Car Mode pendientes; se utiliza portada de la canción como alternativa provisional.

## Novedades 0.12.0

- Flow y recomendaciones incrementales, reglas de afinidad y raíz fija para reproducción automática. Límite de cuatro canciones por artista en cola automática.
- Los sliders de similitud y la cola automática se conservan localmente. DJ, Data y comparación exacta pendientes.

## Novedades 0.11.0
- Letras por palabra con marcas reales de Lyricsfile, Karalyr y LRC enriquecido; roles de voz y coros en su intervalo original.
- Preferencia Kanji, selección Automático/LRCLIB/Karalyr y descarga explícita local para cualquier usuario.
- Sigue pendiente compartir letras, ondas visuales, timeline con letras y comparación interactiva con la PWA.
- El checkpoint 0.10.0 compiló en macOS arm64 con 37 pruebas aprobadas.

## Novedades 0.10.0
- Port del proveedor de portadas animadas de la PWA, con validación exacta de álbum/artista, HLS fMP4 de vídeo sin sonido ni cifrado y límites de tamaño.
- AVPlayerLooper nativo, independiente del audio, únicamente en portada visible del player panorámico y álbum; mini-player siempre estático.
- Caché aislada por cuenta, 6 MiB por portada, 64 MiB totales y revalidación diaria; respeta modo offline y reducción de movimiento.
- Falta comprobar respuesta real del proveedor, transiciones de portada durante Mix Mode y QA visual en el M2.

## Novedades 0.9.0
- Cola de descargas local por cuenta que reanuda trabajos pendientes al relanzar, pausa y reintenta sin bloquear las otras canciones.
- Descarga manual de colecciones, progreso en bytes cuando se conoce el tamaño, deduplicación y selección de 48/96/128 kbps (96 descarga, 128 streaming por defecto).
- Modo offline y prioridad de cualquier calidad local disponible; procesos de bajo consumo con dos transferencias simultáneas.
- Pendientes: auto-descarga por colección, continuidad del archivo parcial por rangos, staging de PCM remoto y validación con una cuenta real.

## Novedades 0.8.0
- Transporte fijo arriba, navegación y buscador lateral, mini-player con metadata y timeline.
- Expansión **exclusivamente** desde el botón situado justo a la derecha de Siguiente; ni portadas, ni reproducción, ni restauración abren la vista.
- Player inmersivo dentro de la ventana: portada, controles y volumen a la izquierda, letras a la derecha, fondo atmosférico de la portada y salida explícita.
- Letras independientes en una ventana emergente pequeña del transporte superior. No se usa una web app.
- Distribución de escritorio solicitada por Criss, con identidad Nøise; comparación visual y QA en hardware pendientes.

## Novedades 0.7.0
- Captura nativa de escucha, omisiones, finalizaciones y repeticiones; no cuenta un salto de la barra como escucha.
- Diario local por dispositivo, sincronización idempotente de estadísticas con el Worker y panel de actividad.
- Nøise Sessions locales disponibles después de las 20:00; aún faltan las historias Wrapped/Capsule.

## Novedades 0.6.0
- Transporte AVAudioEngine con reloj de muestras y bloques PCM acotados.
- Mix Mode y crossfade en cola local, sin reiniciar la pista entrante en el handoff.
- Programación consecutiva para gapless, ecualizador nativo de 10 bandas y preferencias persistentes.
- Los streams remotos mantienen la ruta AVPlayer; pendiente precarga remota y QA de audio en hardware.

## Novedades 0.5.0
- Formato Mix Mode de la PWA, diario CAS por pareja y activación persistente por playlist.
- Editor nativo de volumen, bajos, puntos, duración, marcas y velocidad.
- Formas de onda reales y preview PCM para audios locales/descargados.
- En este checkpoint el transporte principal aún no estaba conectado.

Consulta [el registro de bloques](docs/BLOCKS.md).

## Novedades 0.4.0
- ADN nativo: señales, decaimiento, afinidad por canción, artista y género.
- Blend desde el chat, invitación/rechazo/cancelación/aceptación y playlist privada.
- Lectura de estadísticas propias desde R2, sin transmitirlas a la otra cuenta.
- Pruebas de ranking, límites y creación idempotente de Blend.

## Novedades 0.3.0
- Amigos: código, directorio offline, añadir y eliminar amistades.
- Chat nativo con historial local, paginación e intentos de envío idempotentes.
- Inbox privado de Supabase Realtime, reconexión y conciliación REST.
- Pruebas de mensajes e identidad de participantes.

## Novedades 0.2.0
- Restauración de la cola y posición, manifiesto offline y caché de portadas.
- Playlists fijadas, último uso y protección de revisiones de privacidad.
- Preparación PCM nativa por muestra, curvas, velocidades y marcas de mezclas.
- Pruebas de contratos Auth/CAS, DSP y compilación exclusiva para arm64.

El checkpoint [0.1.0](https://github.com/CrissMzs/NoiseCore/commit/24514b8eab3291a966ae6a3169806e9f0122c119)
compiló correctamente en macOS Apple Silicon y pasó ocho pruebas automatizadas.

Consulta [el avance por función](docs/PARITY.md) y [contratos y validación](docs/ARCHITECTURE.md).

## Cliente nativo iOS (desarrollo)

Abre `NoiseCore.xcworkspace` desde la raíz del repositorio y selecciona el esquema **NoiseiOS**. También se admite abrir `Apps/NoiseiOS/NoiseiOS.xcodeproj` directamente.
La versión iOS 0.4.5 es independiente de la versión macOS y comparte el paquete
NoiseCore. Consulta [alcance y configuración](Apps/NoiseiOS/README.md).
