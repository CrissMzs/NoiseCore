# Matriz de paridad con Nøise 4.2.12

Fuente: CrissMzs/sonora, árbol a7a5750bf42ef2a9b13ebbb29dae6ce6c8e6eb6c.
"Implementado" significa código inicial escrito, no validado en hardware real.

Estado base consolidado en 0.73.0, con incrementos detallados al final. La columna de implementación no deduce avance por revisiones manuales. La validación externa se registra por separado. La cobertura escrita no equivale a una certificación 1:1. La interfaz macOS actual se acepta como referencia provisional por indicación de Criss (26 dic 2026); el rediseño se aplaza y no se cuenta como pendiente de esta entrega.
Referencia congelada: Nøise 4.2.12; los cambios posteriores de la PWA requieren otra comparación.

| Área | Estado del código | Implementación nativa / condiciones externas |
|---|---|---|
| Shell, identidad y aspecto | Implementado | SwiftUI, navegación lateral, transporte fijo superior, expansión explícita, temas OLED/dinámicos, Liquid Glass nativo en macOS 26, hover y movimiento reducido. Barra de menús de macOS con Mostrar/Cerrar, vida del proceso independiente de la ventana; composición nativa, selector de idioma y ajustes por pestañas; falta comparación visual en Mac. |
| Cuenta, catálogo y bibliotecas | Implementado | Email, Keychain, renovación, páginas R2, deduplicación, diario de operaciones local, favoritos, marcadores y playlists sincronizadas, privacidad, fijación y recientes. Falta prueba simultánea con PWA y dos cuentas. |
| Portadas y compartir | Implementado | Portadas personalizadas, mosaicos de 2–4, cabeceras inmersivas y diseños anteriores, referencias, enlaces, canciones y playlists públicas, caché. Falta validación entre dispositivos. |
| Inicio | Implementado | Módulos configurables, recientes por origen, top, selección diaria y olvidadas, tarjeta mensual, paleta por carátula. Falta comparación de animaciones y diseño. |
| Búsqueda y tienda | Parcial; Telegram no funcional según informe de usuario | Índice local, ranking, selección temporal, Spotify/Deezer, colecciones, previews y coincidencias. Importación Spotify con PKCE y páginas reanudables. Telegram TDLib nativo reutiliza API ID/hash con nueva sesión, cola de enlaces y preparación autorizada de faltantes desde Spotify/Deezer. Búsqueda inline del bot y cola autorizada automática por evidencia y subidas confirmadas incluidas. Faltan QA OAuth y Telegram real. El usuario informa que la transferencia no arranca, que aparecen menús como alertas y que se contabilizan más archivos de los esperados; no se considera paridad funcional del bot. |
| Reproductor básico y modo local | Implementado | AVPlayer, prioridad al archivo disponible, caché de audio, cola restaurable, controles macOS y carpeta sin sesión. Falta QA de hardware, permisos y volumen externo. |
| Audio avanzado | Implementado con límites | PCM con AVAudioEngine, normalización, crossfade, gapless; EQ de diez bandas conservado pero temporalmente desactivado en macOS (habilitado en iOS), RMS y normalización adaptativa en streaming progresivo compatible con AVPlayer (tap nativo sin descargar de nuevo); mezcla de voz Nøise K con ONNX opcional y cola. Nøise K prepara una copia de trabajo acotada de la pista remota por petición, independiente de las descargas permanentes, reutiliza archivos existentes y conserva el instrumental offline; separación de una fuente completa (hasta seis minutos), no separación en vivo; intercambio temporal Nøise K conectado al Worker existente, pendiente comprobar con dos dispositivos. |
| Mix Mode | Implementado | Editor de marcas/curvas, vista de ondas, persistencia, precarga condicionada, reloj PCM y mezcla de carátulas ligada a frames. Falta prueba de entrega física, latencia, sleep/wake y red lenta. |
| Descargas y offline | Implementado | Manifiesto, calidad, rango/ETag, reglas automáticas y opción auto de playlists compartida con la PWA, límite inteligente, cola reanudable, detección de red, almacenamiento por categoría. Falta validar Worker y recuperación real. |
| Letras | Implementado | LRC, roles, Kanji, sincronización, archivo local, barra al arrastrar, selección para compartir. Falta contraste visual y prueba de casos límite. |
| Carátulas animadas y modos visuales | Implementado | AVPlayerLooper, caché acotada, Moments, Car Mode y Connections/Universe solo en iOS (retirados de macOS en 0.83.1). Moments aprende también de archivos locales sin sesión, sin subir ese historial. Atmósfera continua de Moments con dieciséis puntos horarios, Luna y Sol opuestos, constelaciones aproximadas y galaxias esquemáticas; ondas PCM con bajo consumo. Falta QA de video y comparación visual. |
| ADN, Flow, DJ y Data | Implementado | Escucha efectiva, diario, pesos, afinidad, recomendaciones locales/híbridas, afinado, proactividad, preguntas contextuales y créditos Deezer. Flow reancla en la última pista cuando se agota, DJ cae al modo local si la IA falla, Data conserva respuestas de seguimiento offline y ADN aprende en almacenamiento local. Falta contraste del ranking y comparación visual del árbol nativo de créditos y el DJ panorámico. |
| Wrapped, Sessions y Capsule | Implementado | Diario, heatmap, historias y audio del recap, cápsula temporal, sesiones locales desde las 20:00. Falta validación visual y audio. |
| Amigos, chat, perfil y Blend | Implementado | Consentimiento, bandeja Realtime, privacidad, perfil, adjuntos, historial offline, Blend bilateral animado, avisos opcionales. Falta prueba con dos cuentas y comparación de perfil público. |
| Share, Party y control remoto | Implementado | RPC existente, invitaciones, dos modos, barrera temporal, propuestas/votos, reconexión, control remoto. Falta probar sincronización de dispositivos. |
| Subida manual y moderación | Implementado con límites | Roles, usuarios, aprobación por canción/álbum, actualización incremental, edición estructurada de metadatos, borrado R2 explícito y cola local de MP3. Falta validar servidor con datos de prueba; mantenimiento masivo de metadatos, edición de álbum y foto, numeración de ediciones públicas, limpieza R2 con triple confirmación y sustitución de originales implementados con las APIs existentes; métricas R2 y Supabase de solo lectura y simulador con parámetros de la referencia; subida desde Telegram reutiliza la cola MP3. Índice de géneros/ADN con consulta Spotify y Deezer, coincidencias conservadoras, cursor local reanudable, publicación explícita y actualización incremental tras importar. La optimización utiliza el contrato de sustitución existente (24 MiB máximo de entrada); la limpieza remota no elimina originales locales. Validación real pendiente. |
| Ajustes y accesibilidad | Implementado | Temas, audio, servicios, offline, notificaciones y recursos. 1,429 traducciones de la interfaz web y etiquetas nativas, idioma ES/EN configurable; quedan mensajes dinámicos por localizar y contraste, foco y teclado por verificar. |
| Target iOS | Fuera de alcance macOS | NoiseCore es reutilizable; la aplicación solicitada actualmente es macOS. La PWA 4.4.x se actualizó exclusivamente para el contrato de cola compartida autorizado. |

**0.20:** prefetch del próximo audio remoto condicionado al buffer, cache limitada y aislada de descargas. La ruta de mezcla PCM necesita las dos fuentes locales/preparadas antes de la transición. Si no están disponibles, conserva la reproducción, sin forzar descargas ni bloquear el stream.

## Validación externa (no contabilizada en el avance de código)
1. CI macOS y empaquetado Apple Silicon: 0.69.0 verificado con 148 pruebas y ZIP. Consultar las ejecuciones de las versiones posteriores. Ejecutar en Mac real sigue pendiente.
2. Validar con una cuenta de prueba real: lectura de catálogo, reproducción,
   renovación de token, cierre de sesión, y pérdida/recuperación de conexión.
3. Confirmar sincronización concurrente con PWA sin perder campos ni cambios.
4. Verificar capturas de cada pantalla lado a lado contra la PWA de referencia.
5. Medir continuidad a distintos sample rates,
   cambios de dispositivo, seek, pausas, sleep/wake y red intermitente.
6. Comparar las funciones y contratos ya migrados contra la referencia congelada; registrar diferencias concretas, no porcentajes de revisión manual.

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

- 0.72.0 · Cierre de ventana a la barra de menús, recuperación de ventana única, reproducción y colas en segundo plano, persistencia al cerrar explícitamente.

- 0.73.0 · Ajustes nativos con navegación animada, tema monocromático predeterminado para nuevas configuraciones, panel de letras lateral persistente, transporte superior redistribuido, apertura visible y opción de inicio de sesión macOS, miniaturas de playlists con caché local y lectura de letras LRC enriquecidas locales.

- 0.73.1 · Ondas de letras panorámicas basadas en amplitud real, sin alterar el transporte, con preferencias de movimiento.

## Cliente iOS nativo (0.1.0)

Target separado `Apps/NoiseiOS/NoiseiOS.xcodeproj` con SwiftUI/AVFoundation,
Keychain y el núcleo compartido. Primera integración de navegación móvil,
biblioteca/catálogo, autenticación, diario offline, importación local,
reproducción local prioritaria, descargas reanudables, portadas y letras con
sincronización real. No equivale a paridad 1:1: ver Apps/NoiseiOS/README.md
para las áreas pendientes, requisitos de firma y pruebas de dispositivo.

### iOS 0.2.0

Integración móvil de estadísticas, Flow, DJ, ADN, Moments, Connections/Universe, Sessions, Wrapped, Amigos/Chat/Blend, búsqueda Deezer/Spotify, Data, ondas de letras, modo carro, portadas animadas y DSP nativo de diez bandas. Crossfade y editor básico de mezclas. Ver README del target por limitaciones y validaciones pendientes; no se declara paridad visual ni funcional completa.

### macOS 0.74.0

Actualización respecto a PWA 4.3.3: Wrapped anual con 20 páginas, ventana de publicación y prueba administrativa de 2026, conservación de ciclos locales, Capsule mensual/anual hasta 50 canciones y entrada mensual independiente de recomendaciones; reglas locales de descarga de playlists, recuperación de AVPlayer con reintentos acotados y renovación en reanudación. Falta verificar compilación, comparación visual y comportamiento en hardware.


### iOS 0.3.0

Transporte PCM local compartido, editor de mezclas con curvas y velocidad,
formas de onda de archivos locales, cola y repetición, recuperación de
reproducción, reglas de descarga automática, Wrapped anual y deck mensual,
base RPC Share/Party y control multidispositivo, historial de chat local
y administración de aprobaciones y usuarios. La sincronización social
completa, el runtime Nøise K para iOS y la paridad visual y administrativa
siguen pendientes. Compilación pendiente de CI; no se declara estabilidad.

### iOS 0.3.1

Navegación de colecciones, biblioteca personal Spotify e importación de coincidencias sin audio externo; ajustes de preparación, pausa y confirmación de Share y selección remota. Pendiente validación y paridad total.


### macOS 0.75.0

Telegram: monitor de autorización independiente de la cola, identidad de
cuenta vía getMe, recuperación tras cierre, validación de los formularios
de autorización y credenciales privadas; no se amplía la obtención de
música de fuentes externas. Sesión real del propietario aún sin verificar.
Nøise K: diagnóstico del motor compilado, checksum del modelo al iniciar,
cancelación serializada, validación del espacio y archivo resultante.
El paquete macOS incluye TDLib y ONNX Runtime; ejecutar directamente el
esquema sin runtime no activa la separación. El workflow ejecuta una prueba
de inferencia con señal artificial y el modelo fijado. Pendiente resultado.
La paridad visual se da por aceptada como criterio de esta fase, no como
certificación de equivalencia gráfica. iOS no cambia.

### macOS 0.75.1

Bloqueo de sesión Telegram que no coincida con la identidad previamente vinculada y desvinculación local explícita; comprobación de duración y formato de instrumentales locales antes de aplicarlos.


### 0.76.0 · macOS · Centro de actividad
- Nube fija global junto al transporte, también en reproductor expandido y Ajustes. Observa las colas y coordinadores existentes, muestra estados de espera/pausa/error, progreso real cuando se conoce y actividad indeterminada cuando no.
- Aviso de atención a Telegram anclado a la nube; el estado de callbacks del coordinador determina su visibilidad, sin cierre por navegación. Acceso a la pantalla existente, sin duplicar acciones del bot. No cambia los servicios ni iOS.
- Pendiente comprobar interacción y posicionamiento del aviso en una ventana real de macOS, incluidos cambios de pantalla y conexión.

### 0.76.1 · macOS · Rendimiento y Ajustes de audio
- Carga diferida de tarjetas de Audio y medición cancelable de almacenamiento, guardando la última lectura durante una nueva medición. EQ y crossfade aplican al finalizar el arrastre; conserva las diez bandas y las funciones.
- Observación selectiva de propiedades de reproducción en el transporte superior, Home, Flow, Moments, EQ y Nøise K. Se elimina publicación redundante de duración/estado en el reloj PCM y se limita la actualización periódica del sistema multimedia.
- Selección previa de Moments en segundo plano por minuto/cambio de catálogo; no en cada tick de audio. La pantalla de actividad construye filas solo al desplegarse.
- Cachés de biblioteca, playlists, favoritos, álbumes, artistas, descargas y reglas automáticas; guardado ordenado fuera del actor principal de estados de reproducción/estadísticas, con vaciado antes de cambiar cuenta o salir. Hash de archivos optimizado sin cambiar claves (pruebas de compatibilidad).
- Pendiente perfilado real en MacBook Air M2 con biblioteca grande, red lenta, reproducción PCM y pestaña Audio. No se cambia la interfaz iOS; la optimización de SHA-256 es común a ambas plataformas.

### 0.77.0 · macOS · Mezclas y fluidez
- El plan de una playlist procede de sus pares JSON de la PWA; una sincronización de biblioteca refresca la mezcla activa. No se vuelven a restringir marcas guardadas durante reproducción. En listas con mezcla se conserva el orden. La barra compacta y expandida usa la marca de salida como límite visual, manteniendo el tiempo real para estadísticas y controles del sistema.
- Preparación PCM deduplicada por par/segmento; precarga acotada de ambas fuentes de la biblioteca autenticada y entrega desde AVPlayer solo cuando la gráfica PCM esté lista. En modo offline se usa lo que ya está disponible. Si no se puede preparar la transición, se conserva la reproducción normal; no se promete mezcla con una fuente que no está disponible.
- Editor con cabecera, dos ondas de la sección de transición, marcas y límites de cadena, selección de audio y curva, puntos y extremos, duración de 1–25 s, velocidades, presets, copiar volumen a bajos, reset no destructivo de las marcas, vista previa y guardado. La referencia es `js/mix-editor.js`; quedan pendientes comparación pixel a pixel y validación física de latencia.
- Tarjetas Audio/Descargas con suscripciones selectivas; se limita la frecuencia de progreso y se elimina el recorrido automático de almacenamiento por cada descarga. Las preferencias pequeñas pasan a escritura ordenada en segundo plano. Se mantiene el estado de cola y no se altera iOS de forma visual.
- Pruebas: caso de pareja PWA persistida, marca 234/250 s, entrada a 34 s, plan automático, repetición de ID y desactivación. Pendiente perfilado con biblioteca real en MacBook Air M2 y comprobación de las mezclas del usuario; los tests unitarios no sustituyen esa prueba.

### 0.77.1 · macOS · Ajuste de entrega y pruebas
- El seek al extremo de una mezcla calcula la marca con la duración exacta del decodificador. Las descargas normales notifican la preparación PCM; si se pierde la marca porque una fuente no está preparada, la barra vuelve al reloj real en vez de quedarse atascada. Se ajusta el diálogo al espacio disponible y se añade una comprobación estructural de las dos ondas, la barra y el aislamiento de Ajustes.

### 0.78.0 · macOS · Aislamiento de ajustes y mezclas
- Implementado: host de hojas desacoplado de los cambios globales, observación selectiva de vistas frecuentes, lectura y reducción de portadas fuera del actor principal, comprobación de login items asíncrona.
- Mezclas: consulta de pares indexada, contexto de dos pistas y vecinos, ajuste de marcas sin normalizar JSON, envolvente de ondas acotada reutilizable sin E/S al arrastrar, motor de preview aislado por generación y persistencia ordenada con confirmación local.
- Pendiente de validación en MacBook Air M2: tiempos de apertura/cierre, edición y guardado con playlists grandes y descargas activas; comprobar también CPU, memoria y reproducción real mediante Instruments. Sin modificaciones de UI iOS ni del contrato PWA.

### 0.78.1 · macOS · Empaquetado
- El registro de una compilación real en el Mac de Criss confirma que Swift terminó en 112.91 s; el fallo fue posterior, por ausencia de Homebrew en el PATH.
- Preflight de Homebrew y dependencias ARM64, empaquetado aislado hasta verificar firma y recursos, progreso de descarga de ONNX Runtime. Pendiente confirmar un empaquetado completo en macOS con Homebrew instalado.

### 0.78.2 · macOS · Toolchain
- Registro de compilación real: SDK de CommandLineTools sin SwiftUIMacros.StateMacro, seguido de diagnósticos derivados sobre self. El script ahora exige Xcode completo, selecciona el Xcode estándar como alternativa sin modificar el ajuste del sistema y usa xcrun para Swift. Pendiente verificar la compilación con Xcode en el equipo del usuario.


### 0.79.0 · macOS · Discografía y centro de descargas
- Consulta integrada de metadatos de discografía por páginas, clasificación de álbumes/EP/sencillos y separación de lanzamientos sin evidencia de tipo; mantiene acceso inmediato a colecciones locales y maneja homónimos con selección explícita.
- Mosaicos de estado, playlists y álbumes descargados; navegación interna con listas limitadas a copias locales, sin cambios en el motor de reproducción ni en iOS.
- Telegram: el contador presenta archivos distintos, esperados, mensajes repetidos y excedentes sin conciliarlos como pistas entregadas. La nube distingue menús de pistas y respuestas pendientes; muestra las etiquetas de la última respuesta y no ejecuta callbacks nuevos. No se ha corregido ni validado el flujo de adquisición del bot, ni se marca en verde.
- Pruebas de clasificación, mezcla de metadatos y presentación de transferencias añadidas. Requiere CI macOS y comprobación real de UI/servicios; entorno de edición Linux sin Swift.

## 0.80.0 · Cola persistente y Share (iOS 0.4.0, PWA 4.4.x)

- Migración aditiva autorizada: dos tablas privadas con RLS y RPC de revisión CAS; cuenta y sala separadas. Solo anfitrión escribe la sala, invitados unidos pueden leer. Código SQL en migrations/playback-queue-sync.sql.
- Cola aleatoria materializada, entradas repetidas preservadas, lectura remota sin iniciar audio y recuperación del orden al transferir. No se exportan archivos locales. Las sesiones antiguas no contienen cola completa hasta que un cliente nuevo la publique.
- EQ macOS desactivado para aislar el lag; no se ha medido su causa. Portada con fases PWA, reproductor expandido simplificado y voces secundarias con reloj independiente. Faltan compilación Apple y prueba simultánea de los tres clientes y de Share con cuentas reales.

**0.80.1 / iOS 0.4.1:** fecha de cambio de cola en el snapshot local, recuperación por revisión y fecha sin modificar los datos de audio.


## 0.81.0 · Caché de reproducción macOS
- Ventana de dos pistas anteriores y dos siguientes alrededor de la actual en el orden efectivo de la cola, con prioridad de precarga por cercanía futura. Respeta bordes, repetición y cambios de cola.
- Caché de disco exclusiva, evacuación fuera de ventana en segundo plano, protección de audio PCM/AVPlayer en uso y archivos de editor independientes. Descargas permanentes e iOS sin cambios de comportamiento. Pausa precargas ante búfer insuficiente, otras transferencias o falta de conexión; 32 MiB por pista.
- Pruebas unitarias de ventana, calidad local alternativa y limpieza selectiva; compilación y reproducción real pendientes de Xcode/CI.


## 0.82.0 · Rendimiento y bandeja macOS
- Estado de visibilidad separado del modelo de audio. Suspende animación, carátula de vídeo, solicitudes visuales de letras, medición visual y actualización de destacados cuando no hay ventana visible; retira el árbol de navegación al minimizar/ocultar/cerrar salvo ajustes o el editor de mezclas activos. La ruta sigue en el modelo pero el scroll/estado visual temporal puede reiniciarse.
- Libera recursos del reproductor pausado tras 12 segundos oculto; conserva posición y orden, no toca una sesión Share ni la reproducción activa. Reloj PCM inactivo en pausa (solo Mac).
- Presupuesto de imágenes por píxeles y RAM, trabajos compartidos cancelables y acotados; elimina cachés de búsqueda, grafo inactivo, imágenes y letras prescindibles bajo presión o en reposo. No elimina datos persistentes ni la ventana temporal de audio.
- Reduce notificaciones de alta frecuencia a la cola y vista expandida, evita validar miles de IDs de cola entre consultas RPC, reduce sondeos inactivos y limita nuevas descargas a una cuando la ventana no es visible. Sin cambios en producción, PWA o comportamiento de iOS.
- Auditoría de código y guardas estructurales; cifras de memoria/CPU, fugas reales y fluidez todavía requieren Instruments y QA en Mac físico.


## 0.82.1 · MediaPlayer (iOS 0.4.2)
- Coordinador compartido de Now Playing con portada estática `MPMediaItemArtwork`, estado explícito en macOS, y metadatos coherentes durante salto de pista, mezcla, pausa y parada. Una única portada de máximo 768 px; caché existente primero, carga asíncrona y generación contra resultados obsoletos. No requiere puertos, claves ni servicios nuevos.
- Se corrige la posición del argumento de entrada de `lipo` en el script y la CI iOS (la ejecución anterior compiló ambos targets de macOS/iOS simulador pero falló en esta verificación).
- Pruebas unitarias del ciclo de vida/cancelación con bitmap sintético. El notch de terceros, la pantalla de bloqueo y los dispositivos Bluetooth/CarPlay requieren prueba física; no se afirma compatibilidad específica ya verificada.

## 0.83.0 · Perfil y colecciones (solo UI macOS)
- Referencia: `profileIdentityMarkup`, `profileMusicActivity`, `ownProfilePage`, `chatPage`, `chatRows`, `collectionPage` y `detail` de la PWA. Racha global por días únicos con actividad y gracia de ayer; umbrales originales 3, 11, 51. No se muestran las estadísticas privadas de amigos.
- Borde derecho de Inicio: actividad real de amigos que están reproduciendo, expansión por hover, foto, canción y like persistente por identificador de escucha vía RPC existente. No modifica la distribución de la página ni muestra actividad cuando está oculta/sin conexión.
- Perfil: edición y código, identidad/rol, compartir referencia, amigos, mensajes y playlists públicas. Artistas recientes de amigos provienen del RPC existente `noise_social_top_snapshot`, filtrados por amistad; no se altera la configuración de privacidad ni se realizan migraciones.
- Bandeja local ordenada por última conversación, chat con cabecera fija, acceso al perfil, actualización, Blend, adjuntos sin fondo y scroll al enviar. Música tiene un filtro propio y controles de descarga/reproducción; álbum, artista y playlist conservan su cabecera inmersiva/legacy y navegación interactiva.
- Pruebas unitarias de racha y decodificación de actividad reciente autorizada. La paridad visual exacta (incluido hover, espaciados a distintas resoluciones y UI real) y el funcionamiento con dos cuentas requieren prueba manual en macOS. Sin cambios en la UI de iOS o en la PWA.


## 0.83.1 · Pantalla completa ligera (macOS)

- Se retiran Connections y Universe de la navegación, menús y renderizado del cliente Mac; su implementación compartida permanece para iOS.
- Reproductor expandido independiente de la biblioteca; portada estática con transición, título con ondas pequeñas de 15 Hz, favorito, transporte, progreso y letras. Sin módulos adicionales ni desenfoque de ventana completa. No se instala ni reconfigura el medidor al abrir/cerrar. Nøise Data continúa en las vistas de álbum y artista.
- Lectura de disco e indexación de voces de letras fuera del hilo principal, actualización localizada de palabra/voz activa, cancelación de resultados obsoletos y scroll sin animaciones en el modo ligero.
- Las pruebas estructurales verifican la separación del árbol y la ausencia de módulos; el bloqueo reportado requiere validación interactiva en un Mac. No se modifican iOS, PWA ni los datos del servidor.


## 0.83.2 · Aislamiento del reproductor expandido (macOS)

El bloqueo reportado continuó en 0.83.1 mientras se mostraba «Buscando letra…». Se sustituyó la vista expandida por AppKit, con dibujo acotado de letras, temporizador de 12 Hz (ondas solo cuando hay letra y se está reproduciendo) y controles que no dependen de resultados ni suscripciones de SwiftUI. La búsqueda trabaja sobre una instantánea de cuenta fuera del actor principal, recibe resultados incrementales y abandona la espera a los 12 s; las respuestas después de salir se descartan. Conserva las marcas de palabra y coro, el avance de mezclas y la navegación por artista/álbum, sin vídeo o giro 3D en pantalla completa. Los cambios de portadas se muestran estáticos; no hay cambios a iOS, PWA o base de datos. La causa exacta requiere muestra de proceso de macOS: las pruebas de estructura/compilación no demuestran una ausencia de freeze interactivo.


## 0.83.3 · Diseño panorámico, carátula y letras (macOS)

Se conserva el aislamiento AppKit de 0.83.2. El bloque de reproducción se centra en su columna, con medidas relativas a la altura/anchura; fondo cromático de baja resolución preparado fuera del hilo principal, giro de carátula con los keyframes de Nøise sin desenfoque de ventana. CoreText da forma solo a las líneas visibles, anima la posición central, atenúa las líneas lejanas y permite el relleno horizontal real de cada palabra. Las voces de fondo, paralelas o coros concurrentes usan intervalos independientes; no se inventan marcas de palabra para un LRC sencillo. Un LRC local se muestra primero y puede adquirir sincronización más rica mediante los proveedores configurados. Se conserva la cancelación de búsquedas y el límite de 12 s. Sin cambios de iOS/PWA ni del motor de audio; validación visual y de rendimiento en Mac pendiente.


## 0.83.4 · Atmósfera en movimiento y restauración de ventana (macOS)

Dos capas ampliadas de la textura de portada de 112×76 se mueven en órbitas suaves de 42/57 s mediante posiciones interpoladas por Core Animation, con velo oscuro y sin desenfoques de pantalla completa ni dibujo de fondo por fotograma en Swift. Se detienen al ocultar la vista, respetan la reducción de movimiento y se actualizan al cambiar de carátula. Ondas más claras detrás del título incluso sin letra, progreso blanco independiente del acento, salida X y Escape. Se mantienen el canvas de letras y su búsqueda aislada.

El anfitrión ya no reemplaza el contenido por Color.clear durante el aparcado. Mostrar cancela el estado de cierre, desoculta y reactiva la app, conserva la intención de mostrar hasta recibir visibilidad real (con reintento acotado), y cambia la identidad de la vista al restaurar una ventana aparcada/cerrada. La ruta y el motor no se reinician; el reproductor expandido no se reabre automáticamente tras cerrar la ventana. Una ventana minimizada conserva la jerarquía, pero mantiene el presupuesto reducido y desactiva las tareas visuales; cerrar realmente la ventana permite liberar la escena. Validación de la corrección del gris tras horas en bandeja y consumo interactivo pendiente en Mac real.


## 0.83.5 · Auditoría de estabilidad: cola, ADN y navegación (macOS)

Causas encontradas en código: la cola usaba una jerarquía SwiftUI de filas con varias suscripciones y transición animada del árbol de navegación; un clic individual en Música/Recientes podía poner el catálogo completo en reproducción, y el aleatorio bloqueaba radio. No se observó el bloqueo real del Mac del usuario ni se atribuye a una llamada específica del servidor sin muestra de proceso.

La cola usa una tabla AppKit virtualizada, datos agrupados a 100 ms, portada pequeña cancelable y cierre explícito sin modificar la cola. El modo radio sigue el orden seleccionado, respeta colecciones manuales y repetición; el grafo y ADN se calculan fuera del hilo principal con cancelación cooperativa, ventana de hasta 16 recomendaciones, control de peticiones obsoletas y alternativa conservadora cuando falta metadata. El orden de mezcla se conserva al evitar modificar índices de una transición PCM comprometida. El contrato remoto no se cambia; conserva las marcas locales de radio cuando el orden remoto coincide. Las instantáneas de cola se construyen fuera de UI y validan su revisión antes de publicar.

Se reducen las notificaciones de reloj hacia los controles, las escrituras redundantes de un mismo estado, el coste de combinar estadísticas y la cantidad inicial de vistas SwiftUI al volver a una biblioteca grande. Se conservan los contextos completos de reproducción. Pruebas sintéticas de cola nativa (4096 entradas), política de radio y persistencia. Queda comprobar con Instruments/muestra de proceso en Mac real si persisten cuelgues, y medir RAM, CPU, mezcla y recuperación de sesiones durante varias horas. No se modifica la PWA, UI de iOS, ni Supabase/R2.


## 0.83.6 · Ajuste de la cola nativa (macOS)

Documento del NSTableView dimensionado explícitamente al área disponible y al número de filas; se difiere la actualización de la tabla al siguiente turno tras la unión a la ventana. Se amplía la prueba de apertura/cierre a geometría del documento y una prueba de cola restaurada con aleatorio y adición de recomendaciones sin mover la posición actual. Las portadas de datos incrustados usan la misma piscina acotada y cancelable de decodificación y la caché de memoria de las demás portadas. No se cambian iOS/PWA ni los servicios.

## 0.83.7 · Estabilidad de letras y navegación (macOS)
- El panel derecho ya no monta la antigua lista SwiftUI por palabra y `ScrollViewReader`, ni anima el ancho de todo el contenido. Reutiliza el lienzo nativo del reproductor expandido, con reloj local, búsqueda cancelable y fecha límite. Mantiene sincronización, descarga y compartir fragmento; descarga explícita en disco fuera del hilo principal.
- Monocromático: fondo #101010 y panel #171717. Artista 188 pt, álbum 150 pt, controles contiguos. El diseño de playlists se conserva.
- Sidebar: Inicio, Biblioteca, Amigos, Estadísticas y playlists. Tienda y Añadir música en Ajustes > General; los accesos a Favoritas, Descargas y Almacenamiento siguen en Biblioteca. DJ permanece en Inicio.
- Estadísticas y Wrapped de racha fuera de la UI y actualizaciones dirigidas en Inicio/portadas animadas. No se modifican PWA, iOS ni contratos en producción.
- Pruebas de montaje/cierre, cancelación y navegación con el host real. Las pruebas automatizadas no acreditan que una sesión larga en el Mac físico esté libre de cuelgues.

## 0.83.8 · Estadísticas, actividad y recuperación de portadas (macOS)
- La vista de estadísticas conserva la primera instantánea completada; las actualizaciones del diario sustituyen solo los datos pendientes, no la tarea activa. Se descartan resultados de otra cuenta, y racha/mapa se calculan junto a los cuatro periodos. No requiere respuesta remota ni oclusión visible.
- La nube refleja estados de los coordinadores existentes: espera, recepción, descarga local, preparación, compresión, subida, reintento y atención. Los errores de importación muestran la etapa, el código disponible y el próximo intento; no se modifica autorización, adquisición de contenido ni contratos remotos. No se verificó la causa de un HTTP remoto real.
- Las portadas estáticas se habilitan al restaurar la ventana, sin depender de la notificación de oclusión de la animación; las tareas de imagen ya canceladas no se reutilizan. El panel nativo de letras reanuda la pista actual aunque la ventana todavía notifique oclusión; se reinicia su temporizador con una frecuencia reducida en ese estado y se descartan búsquedas previas al cierre. Se conservan las cachés locales y el presupuesto de memoria.
- Pruebas sintéticas de estadísticas y recuperación de la piscina de imágenes. Compilación y pruebas interactivas en Mac real pendientes. Sin cambios a PWA, iOS o producción.

## 0.83.9 · Cristal nativo, interacción de filas y consumo (macOS)
- La composición de la referencia propia de Nøise usa un único NSVisualEffectView con mezcla detrás de la ventana; barra de reproducción flotante, sidebar, cabeceras y letras con tarjetas y líneas de separación. Se conserva el dibujo y sincronización de letras. Temas y ajustes previos quedan comentados, no se borran las preferencias. El fondo depende del escritorio, no de colores copiados. En modo de bajo consumo o reducción de transparencia se usa un fondo sólido.
- El indicador de espera usa un trazo explícito de contraste sin depender del tinte de ProgressView. Corazón junto al título, volumen siempre visible, iconos de AirPlay y Share independientes, transporte central con tiempos y barra nativa Liquid Glass en macOS 26 y SDK compatible.
- AirPlay se activa explícitamente y usa AVRoutePickerView vinculado al AVPlayer real. El usuario puede volver al motor PCM local; la cola, posición y entrada de escucha se conservan. Durante el modo AirPlay no se ejecutan mezclas PCM ni procesamiento vocal; para conservar el motor PCM se puede seleccionar la salida de sonido del sistema. No se promete compatibilidad sin prueba de receptor físico.
- La superficie completa de hover en TrackRow es un botón detrás de los controles propios; los botones de artista, álbum, favorito, descarga, créditos y menú no se convierten en acciones de reproducción. Se mantienen los accesos a estadísticas y servicios.
- Reducción de trabajo: observación acotada de la barra a 4 Hz y cambios de contadores del toolbar, giro de portada a 30 Hz, interpolación publicada de la transición coalescida mientras está oculta, temporizadores de sincronización más espaciados en reposo y liberación temprana de recursos inactivos. El reloj de render de PCM y sus transiciones/precarga se conservan. No se midió energía en hardware real.

## 0.83.10 · Barra superior y sidecar compartido (macOS)
- Título nativo y controles separados. Barra de progreso blanca de 3 puntos, indicador de 10 puntos, arrastre con previsualización de letra y acceso por teclado de accesibilidad.
- Ancho compartido de cola/letras guardado localmente mediante UserDefaults; límites adaptados a la ventana y arrastre sin animación del árbol de navegación. Se mantiene la ruta y la cola nativa virtualizada.
- Moments/DJ y ondas del título del reproductor expandido retirados de Mac, incluida la sincronización de Moments; no se borran sus datos históricos y se mantienen Flow, IA para Nøise Data y otros clientes.
- Validación: comprobación estática local; pruebas de interacción y compilación de macOS pendientes en Xcode.


## 0.83.11 · iOS 0.4.3: primer bloque visual PWA y energía
- iOS: se portan los componentes de Inicio (carrusel, accesos, recientes, Flow/DJ y playlists), Biblioteca (Sessions, favoritas, descargadas, marcadores y playlists), Buscar (píldora, historial, géneros, filtros y catálogo), mini reproductor persistente y reproductor expandido (portada, controles, letra integrada con roles y sincronización de palabras, gestos), usando la paleta de la PWA para el tema oscuro. Los temas persistidos conservan su elección.
- Se observan las notificaciones del modo de bajo consumo de Apple en ambos clientes: decoración, vídeo de portadas, medidor visual y refrescos en reposo se reducen; no se interrumpe el transporte ni se sustituye la cola sincronizada. Las letras siguen solicitándose si están visibles.
- La sincronización de la cola entre plataformas, Nøise Share y el servidor existente no se modifican. Sin medición energética ni comparación visual en hardware real todavía. No se declara coincidencia pixel a pixel; la compilación es responsabilidad de CI/Xcode.


## iOS 0.4.4 · Auditoría de transferencias y tienda
| Área | Estado del código iOS | Límites de esta entrega |
|---|---|---|
| Descarga local Nøise | Cola duradera basada en DownloadQueue y migración de pendientes anteriores, calidad fija por tarea, reintentos no bloqueantes, pausa, retirada y manifiesto. | En suspensión se conserva el punto de descarga; no hay garantía de sesión background continua. |
| Tienda integrada | Preferencia por cuenta, buscador y discografía paginados, separación álbum/EP/single, coincidencias de biblioteca, descarga local y playlist. | Solo metadatos oficiales y archivos ya disponibles bajo autorización; no se adquiere audio de terceros. |
| Importación/subida | Cola por cuenta, permisos de servidor, copia local acotada, metadatos y portada, MP3 compatible sin recomprimir, subida idempotente, confirmación y reintentos. | Compresión de otros archivos necesita framework nativo LAME generado por el script. No validado con un iPhone ni con credenciales reales. |
| Bot/Telegram | Se verificó que la integración TDLib antigua pertenece exclusivamente a macOS. Se ofrece importación manual de archivos autorizados enviados por Telegram. | No hay sesión TDLib ni automatización directa de bot en iOS; no se marca como migrado. |
| Progreso global | Nube desde mini player/navegación; detalles de preparación, compresión, subida y descarga, fallos y reintentos. | Validación visual y energética pendiente en hardware real. |

La versión Mac permanece en 0.83.11. No se modifican PWA, R2, Supabase, bot de Mac ni sincronización Connect. Se prepara el encoder de Apple Silicon en CI; en el entorno Linux no se ejecuta Xcode ni Swift.

## iOS 0.4.5 · Vinculación de Telegram

| Área | Implementación | Pendiente |
| --- | --- | --- |
| Cuenta Telegram | UI nativa de teléfono, códigos, 2FA y recuperación, TDLib opcional, llavero y base de datos cifrada por cuenta; no sondeo permanente de chat. | Preparar framework oficial iOS y probar autenticación, cierre y recuperación en dispositivo. |
| Identidad del bot | Validación de username público, usuario de tipo bot y ID; identidad persistente y revalidación al recuperar sesión. | Pruebas de conexión real. No implementa automatización de descarga o solicitudes de medios. |
| Importación | Se conserva el flujo de archivos propios/autorizados, compresión y subida de 0.4.4. | Prueba de backend y dispositivo. |

Sin cambios de servicios, datos ni flujo macOS/PWA. Pruebas unitarias de identidad añadidas; compilación Xcode pendiente.

## 0.84.0 · iOS 0.5.0 — Nøise Connect entre tres clientes
Código implementado: presencia por instalación con caducidad de 45 s, control de cuenta, selección de equipo remoto, relevo en dos etapas (origen pausa antes de confirmar, destino restaura canción/posición/cola), recuperación de destino desconectado y acceso persistente al menú Transmitir. Las versiones previas conservan la transferencia local anterior; solo los clientes actualizados se anuncian como destinos. Migración común: `CrissMzs/sonora/cloud/noise-device-control.sql`. Pendientes: desplegar SQL, pruebas simultáneas en macOS/iOS/PWA, permisos de autoplay en Safari.

## 0.84.1 · iOS 0.5.1 — Subida y metadatos

- Ambos clientes usan las etiquetas AVFoundation, campos estructurados editables, catálogo remoto comprobado y deduplicación conservadora de la PWA antes del procesamiento.
- El recibo R2 debe devolver los metadatos estructurados; una discrepancia no se anuncia como éxito. Las tareas duplicadas conservan el ID existente y no vuelven a subir.
- Índice de géneros Deezer compartido, persistente por cuenta, con referencias verificadas, reintentos y preservación del objeto de metadatos del índice. No se inventan géneros cuando no hay coincidencia inequívoca.
- Pendiente prueba integrada en dispositivos con archivos reales autorizados y verificación de almacenamiento remoto. No se cambia el Worker ni los esquemas.

## 0.84.2 — Compilación

Centro de actividades: usa ImportGenreIndexer del núcleo compartido. Capturas explícitas para las tareas de letras y subida en Swift. Sin cambios en el flujo de descargas.

## 0.84.3 — Energía y recuperación de ventana (macOS)
- AVPlayer para reproducción local ordinaria; PCM reservado a funciones de mezcla, gapless, crossfade, voz, normalización o seek explícito de mezcla. Sin cambio en resolución local-first ni precarga ±2. Los cambios de audio que requieran PCM se aplican a la siguiente pista si no hay preparación actual compatible; las mezclas explícitas pueden usar la promoción existente durante reproducción.
- Ventanas PCM de lectura secuencial, bypass de normalizador sin activar, tap condicional y reloj de audio de presentación reducido sin ventana, con cadencia original en Share activo. Pausa el grafo PCM de fondo cuando está listo y pausado.
- La ventana cerrada libera jerarquía; Mostrar remonta con ruta y estado de audio del modelo. En ocultación/minimización se conserva una hoja de edición activa. Slot de portadas por generación; recuperación autenticada de red y reintento acotado de portada firmada rechazada. Se respeta modo sin conexión explícito.
- Se limita a tres rebases de historial por respuesta de estadísticas; no se descartan acumulados. Escritura de sesiones/escuchas cada 15 s aproximadamente sin ventana y al pausar, cambiar de canción, volver a la ventana o salir.
- Comprobación estática local y casos de regresión nuevos para política PCM, continuidad de muestras, cancelación de portadas, renovación de firma y cierre/reapertura. Compilación y medición de consumo real pendientes. No se tocó el backend, la PWA ni las pantallas iOS.

## 0.84.4 — Presentación dual de mezcla y edición ligera en Mac
- Misma fase de animación de portadas de la barra de reproducción y pantalla completa. Dos letras en su área existente; sincronización independiente desde el reloj PCM, incluyendo delay y rate. La entrante se amplía y desplaza a la anterior. No se duplican temporizadores de render ni se activa una segunda vista SwiftUI.
- Precarga de una pista candidata en los últimos 25 segundos antes de una mezcla personalizada, o al detectar un crossfade activo; se cancelan las solicitudes al ocultar o cambiar de cuenta/pista.
- Editor de escritorio con línea de tiempo a la izquierda e inspector a la derecha. Forma de onda ilustrativa fija y explícitamente etiquetada; no se analizan archivos ni se descargan para abrir/guardar. Previsualización real bajo demanda, reutilización de sus archivos de sesión y limpieza al cerrar. Los límites se calculan con las duraciones de catálogo; si faltan, se mantienen las validaciones existentes.
- Pruebas de geometría y continuidad de las letras añadidas; sin compilación o medición de rendimiento en Mac en el entorno de edición.

## 0.84.5 · iOS 0.5.2 — Sincronización y estabilidad visual

- Revisión de biblioteca compartida consultada cada 8 s en clientes activos; mantiene el mismo CAS y los diarios offline.
- Restauración del tray protegida contra eventos de oclusión transitorios; no desmonta la ventana hasta un cierre/ocultación real.
- Letras de la mezcla conservadas durante el relevo; frecuencia de render adaptada, fondo estático y blur opcional.
- Pendiente: comprobar el consumo con Instruments y la restauración con hardware macOS/iOS real.


## 0.84.6 — Carga de pantalla completa (macOS)
- La carga de metadatos, portadas y letras se activa con el contenido de ventana, sin depender de la oclusión que regula las animaciones. Muestreo inicial al montar/reanudar y temporizador en modos comunes del run loop; al suspender se mantiene la cancelación de solicitudes.
- Botones de título y artista sin texto de marcador de AppKit. Regresión de montaje con animaciones desactivadas y cambio de canción durante la suspensión; pendiente ejecución en CI y comprobación real en macOS.
