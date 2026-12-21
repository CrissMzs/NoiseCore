# Matriz de paridad con Nøise 4.2.12

Fuente: CrissMzs/sonora, árbol a7a5750bf42ef2a9b13ebbb29dae6ce6c8e6eb6c.
"Implementado" significa código inicial escrito, no validado en hardware real.

| Área | Estado | Observaciones |
|---|---|---|
| Shell de escritorio y logo | Implementado | SwiftUI, navegación lateral y controles arriba; diseño Nøise. 0.36 indicador de canción activa y animaciones acotadas de portada/selección. Comparación visual en Mac pendiente. |
| Cuenta | Implementado | Email + contraseña, /me, Keychain, renovación, credenciales importables. |
| Catálogo R2 | Implementado | Paginación 100, metadatos y género, deduplicación, caché. |
| Bibliotecas | Implementado parcial | Favoritos, playlist crear/editar/borrar/añadir/quitar/privacidad, orden de uso y fijación (hasta cuatro). |
| Portadas personalizadas, compartir | Parcial | 0.23 código persistente y vista previa de playlist pública; 0.29: selección y eliminación de portada, JPEG acotado, caché local y referencia r2j con autenticación en el Worker; se muestra en biblioteca, Inicio, perfil y detalle. Referencias de chat/PWA, collage y QA pendientes. |
| Inicio | Parcial | Actual, recientes por origen real (0.25), últimos añadidos, playlists; faltan módulos dinámicos y personalización de PWA. |
| Búsqueda | Parcial | Local, títulos/álbumes/artistas/playlist. 0.27 historial de búsqueda, cinco recientes visibles; 0.30: destacado de artista y Nøise Selection temporal/regenerable y guardado explícito. 0.31–0.31.1: ranking local PWA exacto/fuzzy, destacados de artista/álbum/género, categorías y recientes, separación offline, paginación de 40 por sección. 0.33: búsqueda global Deezer directa/por confirmación, 550 ms, consultas de dos en dos, fichas y navegación, coincidencias y preview. Spotify, importaciones y QA comparativa pendientes. |
| Reproductor básico | Implementado | AVPlayer, URL firmada, archivo local primero, controles macOS, seek, cola persistente. Expansión exclusiva por botón a la derecha de Siguiente. |
| Audio preciso | Parcial | AVAudioEngine, reloj común PCM, crossfade/gapless y EQ para archivos locales y descargados. 0.32.1 normalización RMS adaptativa local/PCM con los parámetros de la PWA, sin alterar el reloj de mezcla. Falta procesamiento de streaming, Nøise K y QA de audio físico. |
| Mix Mode | Parcial | Modelo de marcas y curvas, editor nativo, persistencia por pareja, formas de onda y previsualización PCM local; transporte PCM conectado a la cola local; falta precarga remota y QA 1:1. |
| Descargas | Parcial | Archivo completo, manifiesto, cola persistente, pausa, reintentos, calidad, descarga manual de colección y modo offline. 0.28: auto-descarga por favoritas, álbum, artista y catálogo, cola gradual y reglas locales. 0.36: sincronizaciones suspendidas en offline explícito y reanudadas al salir. Falta reanudación por rangos, almacenamiento global y QA. |
| Local sin cuenta | Implementado | Selección de carpeta, extracción de metadatos y portada; 0.36 índice persistente, recuperación de archivos disponibles y cola, caché local de arte, desvinculación. QA de permisos/volúmenes externos pendiente. |
| Letras | Parcial | LRC, caché local, búsqueda Worker, scroll por tiempo, vista panorámica y popover independiente. Palabra por palabra, Kanji, roles y descarga local. Falta compartir, timeline con letras, ondas y QA. |
| Portada animada | Parcial | Proveedor de la PWA, validación y descarga fMP4 video-only, AVPlayerLooper, ajustes y caché acotada. Falta QA del proveedor, transición durante Mix Mode y otras vistas (Car Mode). |
| Nøise Moments / Connections / Universe | Parcial | 0.13 mapa Connections/Universe conectado al catálogo; 0.16 Moments conectado y modo carro inicial; 0.21 retratos compartidos /artist-photo y revisión en perfil cada día; galería, índice, animaciones y gestos completos pendientes. |
| ADN | Parcial | Pesos, decaimiento, normalización y afinidad desde estadísticas existentes para Blend. Captura nativa por escucha efectiva y sincronización del diario; falta administración y QA. |
| Flow, DJ, autoplay | Parcial | Flow y autoplay conectados en 0.12; DJ local/híbrido en 0.15; 0.17 Data conectado; afinado, proactividad, Song DNA de Deezer y contraste con la PWA pendientes. |
| Wrapped / Sessions / Capsule | Parcial | Estadísticas R2 y sesiones locales desde las 20:00, panel de actividad; 0.14 historias, heatmap y Capsule conectados; audio de recap, animaciones y QA pendientes. |
| Amigos y chat | Parcial | Directorio y código, añadir/eliminar, mensajes, historial y reconexión por inbox privado; aún sin QA con dos cuentas. |
| Blend | Parcial | Consentimiento bilateral en RPC existente, IDs candidatos, playlist privada sin duplicados; falta probar con dos cuentas y portar animación completa. |
| Perfiles sociales | Parcial | 0.24 perfiles públicos proyectados y playlists vinculadas; 0.34 edición de perfil y foto R2, caché, directorio global y señal de perfiles/amistades, rotación de código. 0.35 actividad de amigos y likes por escucha, centro de avisos y Share; publicación con consentimiento de esta instalación (desactivada inicialmente). Mensajes globales, top musical/recientes y mezclas compartidas pendientes. |
| Nøise Share / Party / control remoto | Parcial | 0.18 control por lease/RPC y transferencia; 0.23 enlaces de invitado y códigos SNR; 0.32: RPC noise_share_v3, señal Realtime Share/dispositivo, invitaciones, dos modos, barrera ready/scheduled/started y recuperación, control remoto y Party con propuestas/votos/ganador. Realtime de demás eventos y QA de dos cuentas/dispositivos pendientes. |
| Tienda | Parcial | 0.19 catálogo Deezer y previews públicas; 0.33 búsqueda integrada y colecciones Deezer desde Buscar; Spotify, importaciones autorizadas y gestión de tareas pendientes. |
| Moderación/administración | Parcial | 0.22 solicitudes, decisiones de canción/álbum y permisos del Worker; 0.26 gestión de usuarios/roles; mantenimiento y señal Realtime pendientes. |
| Ajustes avanzados | Pendiente | Dynamic palette, Liquid Glass, idioma, rendimiento, audio, tutoriales y avisos de versión. |
| Pruebas de regresión iOS/macOS | Pendiente | iOS será otro target; la PWA no cambia. |

**0.20:** prefetch del próximo audio remoto condicionado al buffer, cache limitada y aislada de descargas. No garantiza transición PCM si la pista saliente está en AVPlayer ni si el archivo entrante no termina de descargarse.

## Puertas de calidad
1. Compilar y ejecutar en macOS 14/15+ Apple Silicon; CI macOS debe estar verde.
2. Validar con una cuenta de prueba real: lectura de catálogo, reproducción,
   renovación de token, cierre de sesión, y pérdida/recuperación de conexión.
3. Confirmar sincronización concurrente con PWA sin perder campos ni cambios.
4. Verificar capturas de cada pantalla lado a lado contra la PWA de referencia.
5. Migrar motor avanzado y medir continuidad a distintos sample rates,
   cambios de dispositivo, seek, pausas, sleep/wake y red intermitente.
6. Incorporar módulos restantes siguiendo sus contratos y pruebas originales.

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
