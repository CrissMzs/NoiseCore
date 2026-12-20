# Arquitectura

## Separación

- `Sources/NoiseCore`: modelos Swift Codable, configuración, REST,
  sincronización, almacenamiento con namespace, parsing LRC y reglas Mix.
  Biblioteca Swift para reutilizar en un futuro target iOS.
- `Sources/NoiseMac`: SwiftUI, AppKit (selección de archivos y NSImage),
  AVFoundation/MediaPlayer, estado de navegación.
- No hay cambios de esquema, SQL ni Worker en este repositorio.

## Contratos reales

Basados en js/config.js, js/cloud.js, js/library-sync.js, js/playlist-mix.js,
js/playlist-visibility.js, js/appearance.js, cloud/worker.js y
cloud/noise-library-incremental.sql.

| Servicio | Contrato |
|---|---|
| Supabase Auth | /auth/v1/token?grant_type=password y refresh_token |
| Worker R2 | GET /me, GET /catalog?cursor=..., GET /sign?key=... |
| Biblioteca | GET /rest/v1/sonora_library?select=data,updated_at&user_id=eq.<uid> |
| Escritura biblioteca | POST /rest/v1/rpc/noise_library_sync {p_version,p_stats:[],p_library} |
| Letras | GET /lyrics?title=...&artist=...&album=...&duration=... |
| Social | RPC noise_social_directory, noise_social_add_friend, noise_social_remove_friend |
| Chat | GET/POST /noise-chat?peer=... y canal privado realtime:noise-k-v1:<uid> |
| R2 estadísticas | POST /personal-stats {version:null,rows:[]} (lectura de snapshot para ADN; no se escribe en Postgres) |
| Blend | RPC noise_blend_invitation: p_peer, p_action, p_candidates, p_invitation_id |

Las URLs firmadas deben ser HTTPS, de la misma autoridad del Worker y ruta
/audio. No se persisten las URLs firmadas del catálogo. Se renueva el token
mediante una sola operación compartida; la generación de sesión evita respuestas
tardías después de cambiar de usuario. Los tokens no se imprimen.

La biblioteca emplea un diario de operaciones idempotentes. Se lee el
snapshot más reciente, se reaplican operaciones explícitas sin reconstruir
toda la playlist, se intenta CAS por updated_at y se repite cuando Supabase
devuelve un snapshot por conflicto. Se conservan claves desconocidas (mix,
visibilidad, portadas, integraciones). No se escribe una biblioteca vacía al
arrancar. La escritura local del diario es atómica y la confirmación solo
retira los identificadores que efectivamente se enviaron.

## Chat
El historial se conserva por cuenta y conversación; el cliente valida los
participantes y deduplica por remitente e ID. El envío persiste un UUID y
timestamp durante la ventana de idempotencia del Worker. Los broadcasts
privados solo actualizan la conversación activa; la conciliación periódica
por REST recupera eventos perdidos. El cliente no crea tablas ni modifica
las políticas Realtime. Faltan notificaciones globales y adjuntos. Blend valida el estado autorizado por
el RPC, no el texto del chat. Solo se envían hasta 80 IDs de canciones cuando
el usuario acepta o invita; no se comparten contadores ni historial con el
otro usuario. El resultado se guarda con un único diario de creación de
playlist privada, sin modificar una playlist equivalente existente. La
captura de estadísticas nativas y el port completo de animaciones están
pendientes.

## Reproducción

El checkpoint usa AVPlayer para reproducción nativa remota por rango y local.
Prioriza archivos seleccionados/descargados antes de cualquier solicitud a la
red. Una nueva selección cancela la anterior y valida su generación; no se
realiza una transición audible falsa ni se declara "mix" funcional.

Próximo motor: AVAudioEngine/AudioUnit con dos buses, reloj común de muestras,
decodificación en buffers acotados y automatización de volumen/EQ, manteniendo
streaming nativo cuando falten buffers. Portar las reglas de continuidad desde
playlist-mix.js y cubrir las ventanas con pruebas antes de conectar el editor.
La planificación `MixPlan` ya usa segundos fuente, 1–25s, velocidad .75–1.25,
curvas y restricción consecutiva de 5s. `TransitionFrames` calcula la posición
por frame y `PCMTransitionRenderer` decodifica rangos acotados de AVAudioFile,
prepara un buffer estéreo y un filtro low-shelf de 160 Hz. Aún no se ha
conectado este renderer al transporte para no simular una entrega continua.

## Limitación de verificación inicial

El código se escribe en Linux sin Xcode. El workflow sí corre en un runner
macOS 15 arm64 de GitHub Actions: el checkpoint 0.1.0 compiló, pasó las ocho
pruebas y generó un artefacto. Esto no equivale a QA interactivo en tu Mac.


## Transporte de audio 0.6
Para archivos compatibles se usa AVAudioEngine con un único AVAudioPlayerNode
y un AVAudioUnitEQ. PCMFileReader lee tramos acotados (hasta 8192 frames
solicitados por el player) fuera del actor de UI y convierte a estéreo a 48 kHz.
Los bloques se programan consecutivamente, y PCMClockSpan mapea el reloj de
render a la posición fuente y al índice de la cola. Mix Mode prepara la ventana
y recuperación de velocidad; al terminar el bloque se continúa en la marca
exacta, incluso tras la entrega de la segunda pista a la interfaz. Si una
transición no está preparada a tiempo, no se retrocede en el audio ni se
espera a la red. El modo AVPlayer continúa disponible para streams y
decodificadores incompatibles. Falta validar latencia, conexión a dispositivos,
precarga remota y continuidad audible en hardware.


## Estadísticas 0.7
ListeningTracker contabiliza avance de tiempo real acotado por reloj monotónico,
y usa la unión de intervalos fuente para determinar la cobertura de escucha.
Seeking, buffering y pausas invalidan la muestra previa. El diario por cuenta
mantiene un identificador de dispositivo y contadores acumulativos; el Worker
recibe lotes de hasta 250 filas con versión CAS. La conciliación por máximos
no reenvía las filas de otros dispositivos ni elimina cambios concurrentes.
Nøise Sessions se guardan en otro archivo local y no se suben.


## Descargas 0.9
OfflineStore mantiene las rutas hash existentes por ID y fuente, y encuentra
cualquier variante completa antes de pedir una firma remota. La cola durable
registra ID, metadatos, fuente elegida, fase y reintento; nunca guarda una URL
firmada. Los trabajos activos pasan a pendientes al reiniciar y se reanudan
automáticamente, sin asumir que un archivo parcial sea reproducible. Los
errores de red reciben hasta dos reintentos con retroceso y pasan al final de
la cola. Pausa y modo offline cancelan transferencias sin eliminar canciones
ya descargadas. Por cuenta, el límite inicial es dos transferencias. La lista
de archivos completos se construye con una sola lectura del directorio para
evitar miles de consultas al sistema de archivos.


## Portadas animadas 0.10
Se mantiene el contrato del servicio de artwork usado por la PWA. Solo se
envían artista y álbum; no se envían credenciales ni ID de cuenta. Los recursos
mediáticos se restringen a HTTPS y los hosts del proveedor de arte, sin
redirects. Se eligen variantes AVC de hasta 720px, HLS VOD no cifradas, con
init MP4 que incluye exclusivamente un track de vídeo, máximo 45 segundos,
40 segmentos y 6 MiB. Se validan rangos, tamaños y cajas MP4 antes de persistir.
El índice local tiene máximo 64 MiB/160 entradas, revalidación diaria y
fallback estático; se mantiene la calidad si solo se ofrece una versión inferior.
No se inicia ninguna reproducción de audio extra, y ninguna portada abre el
player expandido.


## Letras 0.11
Los tiempos de las palabras se leen de Lyricsfile 1.0/1.1 (subconjunto YAML
seguro), Karalyr estructurado o LRC enriquecido; no se fabrican duraciones.
Se valida título/créditos/álbum y tolerancia temporal de la PWA. Los coros
y voces paralelas conservan sus intervalos y el lado original. Los proveedores
opcionales no bloquean el resultado estándar. Una descarga explícita se
guarda por cuenta y canción, aparte de la caché de sesión. No hay escrituras
de letras en R2.
