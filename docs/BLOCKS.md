# Migración por bloques · referencia 4.2.12
Objetivo: paridad visual y funcional con CrissMzs/sonora (a7a5750bf42ef2a9b13ebbb29dae6ce6c8e6eb6c), exclusivamente SwiftUI/AppKit/AVFoundation. No se cambia la PWA ni su infraestructura. Una casilla de «portado» indica que hay código conectado, **no** que se ha verificado la paridad 1:1. Solo se marca «validado» al comparar comportamiento y resultados con la PWA en un Mac y una cuenta real.

| Bloque | Referencia web | Estado nativo |
|---|---|---|
| 01 · Cuenta, inicio de sesión, catálogo, caché | config.js, cloud.js, library-sync.js | Portado inicial 0.1–0.2; 0.8 shell superior/lateral; QA pendiente |
| 02 · Biblioteca, playlists, búsquedas, álbum y artista | app.js, library-index.js, playlist-visibility.js | Parcial 0.1–0.2; 0.25 recientes por colección y orden al reproducir; 0.27 discografía y recientes; 0.29 portadas r2j; 0.30 Selection; 0.31 ranking exacto/fuzzy, categorías y destacados; búsqueda global, collage y QA pendientes |
| 03 · Player, cola, controles del sistema | player.js, playback-source.js, player-sheet.js | 0.8 transporte superior y expansión explícita; QA pendiente |
| 04 · Mix Mode: modelo, editor, persistencia y audio | playlist-mix.js, mix-editor.js, player.js | 0.5: editor/persistencia/preview; 0.6: transporte PCM local conectado; QA y caso remoto pendientes |
| 05 · Audio: transporte PCM, reproducción continua, crossfade, EQ, K, normalización | player.js, audio-preferences.js, equalizer.js, audio-processing.js | 0.6: PCM, gapless/crossfade/EQ local; 0.20 caché acotada del siguiente audio remoto cuando hay buffer; K, normalización, transición inicial desde streaming y QA pendientes |
| 06 · Descargas offline y calidad | app.js, playback-source.js, large-audio.js | 0.9: cola durable, reanudación de trabajos, calidad, descargas de colección manuales y modo offline; 0.28: auto-descargas por colección y catálogo; rangos y QA pendientes |
| 07 · Letras y portada animada, player completo | app.js, player-sheet.js, player-132.css | 0.8 player panorámico y LRC; 0.10 portadas animadas y caché; 0.11 letras por palabra, roles, Kanji y descarga; compartir, timeline, ondas y QA pendientes |
| 08 · Amigos, perfiles, chat y Blend | social.js, social-chat.js, noise-blend.js | Parcial 0.3–0.4; 0.24 perfiles públicos y playlists vinculadas; actividad y QA pendientes |
| 09 · Estadísticas, ADN, Wrapped, Sessions, Capsule | music-discovery.js, monthly-wrapped.js, listening-sessions.js | 0.7: captura, diario CAS, panel de actividad y Sessions locales; 0.14 Wrapped, Capsule y mapa de actividad; audio de recap y admin pendientes |
| 10 · Flow, DJ, reproducir a continuación, Data | music-discovery.js, dj-session.js, app.js | 0.12 Flow y reproducción automática; 0.15 DJ offline/híbrido y relay; 0.17 Data de canción/artista/álbum y preguntas; afinado avanzado, proactividad, Song DNA y comparación pendientes |
| 11 · Connections, Universe, Moments, Car Mode | app.js, visualizadores, player-132.css | 0.13 Connections/Universe con ramas reales; 0.16 Moments (historial/selección/ambientes), modo carro inicial; 0.21 retratos R2 con lectura pasiva y revisión diaria desde perfil; galería, animaciones y QA pendientes |
| 12 · Share, Party, control remoto, compartir canciones | app.js, servicios Realtime y Worker | 0.18 control entre dispositivos conectado al RPC; 0.23 enlace de invitado y códigos SNR de playlist; 0.24 seguir playlists públicas; Share/Party y referencias de chat pendientes |
| 13 · Tienda, importación autorizada, cola y moderación | app.js, Worker | 0.19 catálogo integrado Deezer y previews; 0.22 cola de aprobación, álbum y permisos por rol; 0.26 gestión de usuarios y permisos; Spotify, importaciones autorizadas y mantenimiento pendientes |
| 14 · Ajustes, temas, Liquid Glass, idiomas, onboarding | app.js, appearance.css | Parcial |
| 15 · Comparativa visual y funcional, hardware M2 y coexistencia | pruebas PWA y pruebas nativas | Pendiente |

## Registro de entregas
- 0.1.0: shell, cuenta, catálogo, reproducción AVPlayer, biblioteca y letras.
- 0.2.0: cola persistente, pin/privacidad, modelo PCM y caché.
- 0.3.0: directorio social y chat.
- 0.4.0: ADN y Blend, 21 pruebas macOS superadas.
- 0.5.0: interfaz y edición de Mix Mode, persistencia por pareja, formas de onda reales y previsualización PCM; pendiente transporte continuo.
- 0.6.0: transporte PCM, mapeo por frames, continuidad de fase y EQ para archivos; AVPlayer como ruta alternativa.
- 0.7.0: estadísticas, captura de ADN, CAS por dispositivo y Sessions locales.
- 0.8.0: distribución de macOS solicitada; botón exclusivo tras Siguiente, pantalla inmersiva y separación de letras/cola.
- 0.9.0: descarga local por calidad, cola reanudable, prioridad offline y gestión de colecciones.
- 0.10.0: port de portadas animadas de la PWA con decodificador nativo y caché aislada del audio.
- 0.11.0: letras por palabra y roles, descarga local y ajustes de proveedor; 0.10.0 verificó 37 tests.
- 0.12.0: grafo musical, Flow y reproducción a continuación; admisión por afinidad, raíz estable, límite de artistas y ADN subordinado.
- 0.13.0: Connections/Universe nativos, anillos y rama round-robin, selección de canciones y navegación sin expansión automática.
- 0.14.0: resumen mensual, rachas y heatmap en calendario, 12 historias, Capsule temporal con guardado explícito e idempotente.
- 0.15.0: DJ con comandos, intención estricta, relay, llavero y modo perpetuo; ask sin sustituir música.
- 0.16.0: Moments con franjas acumulativas, RPC de sincronización, ambientes nativos y vista previa horaria, modo carro inicial.
- 0.17.0: Nøise Data, relay SSE, cache de descripciones y tres preguntas con respuestas de seguimiento.
- 0.18.0: control por propietario, lease, transporte/conmutación remotos y transferencia mediante el RPC existente.
- 0.19.0: catálogo Deezer paginado, coincidencias con biblioteca y preview transitorio separado.

- 0.20.0: cache especulativa por cuenta, prioridad a audio local, preparación PCM sin reiniciar el transporte.

- 0.21.0: retratos compartidos de artistas, carga acotada, comprobación diaria disparada desde perfil.

- 0.22.0: solicitudes y moderación de canciones/álbumes por permisos del Worker.

- 0.23.0: enlaces de invitado de canciones y código de playlist pública, compartir nativo y vista previa.

- 0.24.0: perfiles proyectados y playlists públicas vinculadas por RPC.

- 0.25.0: historial de Inicio por origen real, navegación de álbum/playlist y orden de uso de playlists.

- 0.26.0: administración de colaboradores y roles del Worker, confirmaciones y validación por permiso.

- 0.27.0: clasificación de álbumes y colaboraciones, destacados de artista e historial de búsqueda.

- 0.28.0: reglas de descarga automática, alimentación acotada, promoción manual y cancelación selectiva.

- 0.29.0: portadas de playlist, JPEG de 24 KiB, caché local y sincronización r2j compatible.

- 0.30.0: Nøise Selection por artista, radio filtrada por evidencia, selección temporal y guardado explícito.

- 0.31.0: índice de búsqueda musical exacta/fuzzy, últimos escuchados, categorías y destacados por tipo.

- 0.31.1: ventana incremental de 40 por sección, fichas de resultados y estados vacíos.

- 0.32.0: Share y Party nativos, RPC y señales existentes, barrera de sincronización, anfitrión/invitado, votaciones y cinta de propuestas; prueba de integración real pendiente.

- 0.32.1: normalización PCM adaptativa y persistencia compatible, refuerzo de Share/Party.

- 0.33.0: búsqueda global Deezer nativa, prompt y modo directo, 4 categorías, resultados parciales y navegación.

- 0.34.0: foto/nombre de perfil, R2 personal compatible, código de amigo y directorio/invalidación Realtime.

- 0.35.0: actividad social, likes y avisos con caducidad, señales Realtime y compartir opt-in local.

- 0.36.0: carpeta local persistente con índice y portadas, control de sincronización en offline explícito, indicador Nøise activo y refinamiento de animaciones de navegación y portadas. QA de hardware pendiente.

- 0.37.0 · Forma de onda local, letra al arrastrar la barra, selección de fragmentos para compartir, archivos LRC junto al audio y cola recuperable sin conexión. Pendiente comparación en hardware.

- 0.38.0 · Collage de cuatro portadas, animación de Blend tras aceptación, almacenamiento por categoría y recuperación de carpeta en segundo plano con actualización manual. Pendiente validación visual.

- 0.39.0 · Acento por carátula, giro configurable, reloj del modo carro, Liquid Glass parcial con material nativo, foco y aparición por niveles en Connections. Faltan refracción óptica y comparación visual.

- 0.40.0 · Paleta dinámica global por portada con segunda dominante, tonos HSL y contraste de la PWA, superficies OLED y caché acotada. Comparación visual pendiente.

- 0.40.1 · Adjuntos de canción, perfil y playlist pública compatibles con la PWA, tarjetas de invitación y lectura de chat local en modo sin conexión. Corrección de compilación de luminancia. Pendiente prueba entre cuentas.

- 0.41.0 · Reanudación en bloques de 2 MiB con ETag fuerte, control de rango, aislamiento de archivos parciales y alternativa de descarga completa. Pendiente validar respuestas del Worker real.

- 0.42.0 · Detección nativa de red, recuperación de descargas y sincronización al reconectar respetando la preferencia manual. Se vuelve a comprobar el archivo local tras obtener una firma. Pendiente prueba de corte de conexión real.

- 0.43.0 · Wrapped con canción del mes en bucle, reintento, silencio y restauración de sesión. Panel rápido de favoritas y playlists, acceso a portadas y tutorial de fijación. Validación de hardware pendiente.

- 0.44.0 · Afinar sesión con cuatro controles persistentes y notas proactivas locales tras 12 segundos de escucha, tres entradas y dos minutos. Pendiente contraste del ranking con el grafo web.

- 0.45.0 · Spotify con autorización PKCE y llavero por cuenta, selector de proveedor, búsqueda global y tienda, importación de likes y playlists por coincidencias en lotes de 999 con descarga opcional. Redirección com.crissmzs.noisecore://spotify/callback. Pendiente validar con OAuth real y reanudar importaciones interrumpidas.

- 0.46.0 · Inicio sin red conserva las pistas remotas de la cola y selecciona una disponible. Progreso de importación por cuenta y página, pausa, reanudación manual y recuperación antes de guardar. Las listas externas que cambian durante la pausa pueden alterar la posición.

- 0.47.0 · Inicio con siete módulos configurables por cuenta, tarjetas navegables, top diez, selección diaria y canciones olvidadas a los treinta días. Se filtra por disponibilidad local y se respeta Reducir movimiento. Falta la tarjeta mensual y validar la presentación en Mac.

- 0.48.0 · La transición visual de mezcla utiliza los frames del audio PCM, incluso al pausar, en transporte y vista panorámica. Caché temporal disponible sin red sin marcar descargas permanentes. La lista de pistas se reconstruye al cambiar el catálogo, la carpeta o las descargas. Falta validar la salida de audio y video en hardware.

- 0.49.0 · ADN en Usuarios para el propietario, con filtro, conteos, afinidades y desglose de hasta cien decisiones. Usa GET /admin-adn sin persistir el historial consultado. Falta validar permisos y datos con cuentas reales.

- 0.50.0 · Motor de Nøise K por bloques estéreo a 44,1 kHz con Accelerate y ONNX Runtime, verificación SHA-256 del modelo de la PWA y almacenamiento local. Pruebas de reconstrucción sintética. Pendiente integración de los controles y validación con el modelo real.

- 0.50.1 · El paquete Swift externo devolvió 404. La compilación de la app usa el runtime de Microsoft para Apple Silicon, verifica el resumen de la distribución y comprueba la carga de la biblioteca. Las pruebas de DSP no requieren descargar el runtime.

- 0.51.0 · Nøise K en Audio y reproductor. Instalación opcional, procesamiento local cancelable hasta seis minutos, archivo por cuenta, mezcla de voz con reloj PCM y respaldo original. Las transiciones de Mix Mode conservan el audio original. Faltan la cola de varias pistas y el intercambio temporal.

- 0.52.0 · Cola local Nøise K de hasta treinta canciones por cuenta. Pausar, reanudar, quitar, reintentar y continuar después de errores o reinicios. Las conversiones interrumpidas se reinician por canción.

- 0.53.0 · Bandeja Realtime por cuenta, chats sin leer, historial local y avisos opcionales para mensajes, likes, descargas, Share y aprobaciones. Se detiene al pasar a sin conexión. Pendiente validar entrega con dos cuentas y permisos de macOS.

- 0.54.0 · Song DNA desde el menú del reproductor, créditos locales y consulta Deezer con validación de canción, artista, álbum e ISRC. Caché por cuenta y cuatro grupos de créditos. Falta replicar el mapa animado completo.

- 0.55.0 · Inicio con tarjeta mensual, accesos a discos y artistas, Música y Recientes. Avisos no bloqueantes y novedades locales. Liquid Glass usa la API nativa con SDK y macOS 26 compatibles y material en sistemas anteriores. Se registra el resumen de la dependencia pública para estabilizar la descarga tras un HTTP 403.

- 0.56.0 · Tienda sin conexión con búsqueda local, cambio automático de Spotify a Deezer al fallar la consulta inicial, paginación con proveedor fijo y acciones de colección por coincidencias. Reproducción sin red desde la primera canción disponible. Se admite la página oficial de la distribución como fuente secundaria del checksum.

- 0.56.1 · Incorpora al empaquetado el segundo método de verificación de la distribución anunciado en 0.56.0.

- 0.57.0 · Límite inteligente según memoria, temperatura y ahorro de energía. Cuando termina una descarga conocida se actualiza su disponibilidad sin reconstruir el catálogo y se reducen actualizaciones de progreso repetidas.

- 0.57.1 · Corrige el progreso indeterminado de descargas. El checksum de ONNX Runtime 1.23.2 se fija al que verificó la compilación 0.56.1, con 131 pruebas aprobadas y paquete completo.

- 0.58.0 · Inicio con iluminación de la portada real, ondas decorativas y botones de alto contraste. Tarjetas y navegación con respuesta al cursor. Connections usa una nebulosa nativa y ondas según la amplitud real del audio PCM. Las animaciones respetan Reducir movimiento y el medidor se activa solo con el mapa visible.

- 0.59.0 · Subida manual autorizada, compresión MP3 local de 128 kbps por bloques, metadatos editables, cola persistente y recuperación por ID. Realtime incorpora aprobaciones por lotes de veinte. Pendiente verificar en macOS y con el Worker real.

- 0.60.0 · Administración nativa del catálogo: edición de artistas y álbum por el propietario, borrado de canción en R2 con confirmación y permisos renovados, conservación de descargas locales. Matriz de paridad consolidada; faltan pruebas del servidor, Telegram y otros flujos marcados.

- 0.61.0 · Editor de orden de playlist con arrastre y controles de teclado/cursor, borrador local que conserva referencias no disponibles y replay seguro ante altas o bajas remotas. Reordenamiento de próximas canciones sin reiniciar una transición PCM comprometida.

- 0.62.0 · Reintentos persistentes a 15, 60 y 180 segundos que no bloquean la siguiente subida, límite de espacio temporal y comprobación de cuenta durante la subida. Las aprobaciones confirmadas actualizan el historial local sin eliminar música.

- 0.63.0 · Caché persistente de letras por cuenta, pista y proveedor, con límite de 24 MiB y 1500 entradas, separada de las descargas explícitas. El panel de almacenamiento contabiliza subidas, Nøise K y caché de letras. La 0.61.0 compiló y empaquetó el binario con 138 pruebas correctas.

- 0.64.0 · Telegram mediante TDLib con API ID y hash en llavero, autenticación nativa y cola recuperable desde Spotify/Deezer. Intercambio temporal Nøise K opt-in, siete ramas de Connections, aprendizaje local de Moments/ADN, continuidad Flow y DJ offline, respuestas Data persistentes. Validación funcional de servicios reales y refinamiento visual pendientes.

- 0.64.1 · Búsqueda directa de Telegram con paginación, selección autorizada y recuperación de solicitudes; conteo de audios esperados. Pendiente validación con una sesión real.

- 0.65.0 · Marcadores musicales con CAS, enlaces temporales por posición y página nativa, atmósfera Moments continua con constelaciones, ondas PCM Flow y DJ, tarjeta panorámica integral, árbol Song DNA, Connections por sectores y ajustes ES/EN con diccionario original. Quedan validación real de servicios, traducciones dinámicas y comparación en Mac.

- 0.66.0 · Corrige la inferencia trigonométrica de Connections, añade cola Telegram autorizada con detección de faltantes y finalización por prueba de entrega, recepción inline del bot y seguimiento de subidas. Nøise K permite descargar y preparar canciones remotas de forma persistente y activar el PCM local bajo petición.

- 0.67.0 · Cabeceras inmersivas de álbum, artista y playlist con mosaicos de 2–4 portadas, diseños anteriores conmutables, pantalla de playlists públicas coherente y selector múltiple de canciones. Descarga automática usando el campo auto compartido de la PWA; cambios persistidos en la biblioteca y planificados en cola nativa sin eliminar descargas existentes. El diseño panorámico de macOS permanece fijo: los estilos de carátula anterior/nuevo de la PWA afectan su disposición vertical móvil, no el transporte de escritorio. Pendiente validar apariencia y comportamiento reales en Mac y con servicios vinculados.

- 0.68.0 · Panel administrativo nativo de métricas R2 y PostgreSQL mediante las APIs existentes, con permisos del propietario, paginación validada, simulador de crecimiento con los parámetros congelados de la PWA y consulta solo por acción explícita para limitar consumo. No cambia producción ni ejecuta operaciones de mantenimiento. Se mantiene el registro de paridad visual y de funciones pendientes.

- 0.69.0 · Edición de álbum y portadas compartidas, numeración desde ediciones verificadas, normalización y recuperación de metadatos por lotes, galería de fotos del artista, optimización del original y limpieza R2 con confirmación triple. Las operaciones de mantenimiento usan exclusivamente los contratos existentes y conservan copias locales. El Worker limita las sustituciones no streaming a 25 MiB; se informa ese límite sin cambiar producción.

- 0.70.0 · Índice de géneros y ADN reanudable con Spotify y Deezer, sincronización al importar y preparación de audio Nøise K sin descargar permanentemente. La revisión externa queda fuera del avance de implementación.

- 0.71.0 · Procesamiento de audio nativo en streaming progresivo compatible mediante MediaToolbox: ecualización, normalización y amplitud visual sin descargar la pista de nuevo. Se conserva la reproducción cuando el formato no admite el tap.

- 0.72.0 · Barra de menús nativa con Mostrar y Cerrar; cierre de la ventana sin detener la reproducción.

- 0.73.0 · Ajustes nativos con navegación animada, tema monocromático predeterminado para nuevas configuraciones, panel de letras lateral persistente, transporte superior redistribuido, apertura visible y opción de inicio de sesión macOS, miniaturas de playlists con caché local y lectura de letras LRC enriquecidas locales.
