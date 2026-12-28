# macOS · comprobación de rendimiento

Comprobar en una compilación Release (no en una sesión del depurador). Usar la misma biblioteca, las mismas preferencias y el mismo archivo local autorizado para comparar versiones. El consumo real depende del formato, normalización, mezclas, portadas, hardware y actividad de sincronización. No hay objetivos de MB o CPU garantizados sin medir.

1. Abrir la app y navegar por inicio, búsqueda, artista, playlist, ajustes de audio y descargas. Abrir/cerrar el editor de mezclas 10 veces. Comprobar que no aparecen ciclos persistentes de objetos del editor en Instruments > Allocations y Leaks.
2. Reproducir una pista local, abrir letras y modo expandido, cerrar a bandeja durante 30–60 s. Confirmar que el sonido sigue, pasa de pista y la cola de cinco pistas continúa priorizando audio local. Volver a mostrar y comprobar que se restauran letras y animaciones.
3. Pausar, cerrar a bandeja 30–60 s. Comparar CPU y huella de memoria antes/después de los 12 s de reposo. Mostrar, reanudar y comprobar posición y cola, después repetir desde controles multimedia del sistema.
4. Minimizar y ocultar con Cmd-H. Probar volver a mostrar, pantalla cubierta, modo oscuro y fotos sin conexión. La ruta se guarda en el modelo; al desmontar las vistas puede reiniciarse el scroll o un filtro temporal. Los ajustes y el editor de mezclas abiertos no se desmontan por ocultación.
5. Probar Nøise Share (anfitrión/invitado), descarga permanente activa y nueva descarga mientras está en bandeja. La reproducción/transferencias activas no deben cancelarse; las nuevas descargas se serializan hasta mostrar la ventana.
6. En Xcode usar Product > Profile: Time Profiler para localizar tiempo en main thread y render; Allocations para marcar generaciones antes/después de repetir cada navegación; Leaks para observar referencias persistentes; Energy Log para actividad oculta. Validar con un Mac de 8 GB si es posible. Distinguir una caché purgable de un objeto que crece sin límite.

Para una comparación sencilla, con la app abierta: `bash scripts/profile-macos.sh 60` (RSS aproximado, no huella física; no sustituye a Instruments). Repetir en la bandeja reproduciendo y en pausa.
