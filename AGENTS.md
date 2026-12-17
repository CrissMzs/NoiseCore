# NøiseCore
- Port nativo de Nøise (CrissMzs/sonora), con Swift/SwiftUI/AppKit/AVFoundation; no WebView, Electron ni Tauri.
- Los contratos actuales de Supabase y R2 son la referencia. No modificar producción, esquemas ni el repositorio PWA sin petición explícita. Nunca incluir tokens, credenciales privadas o datos de usuario en Git.
- Mantener la compatibilidad macOS/Apple Silicon; conservar NoiseCore reutilizable por iOS.
- Registrar las funciones realmente implementadas y las pendientes en docs/PARITY.md. Las pruebas unitarias y la compilación no sustituyen las pruebas de UI, hardware y backend.
- Commits incrementales a main por petición de Criss. Actualizar versión nativa, ejecutar pruebas/CI y corregir fallos de compilación antes de anunciar estabilidad.
- Requisito permanente de Criss (2026-12-17): paridad 1:1 con SU PWA Nøise de todas sus funciones, interfaces y lógica. Las dos referencias de Apple Music solo indican la organización del escritorio y del reproductor panorámico; conservar tipografía, paleta, iconos, logo y componentes propios de Nøise.
- macOS: navegación/búsqueda lateral, transporte de reproducción fijo arriba y contenido debajo. El botón «Reproductor a pantalla completa» va inmediatamente a la derecha de «Siguiente» (adelantar).
- **Nunca** abrir el reproductor expandido al reproducir, cambiar canción, seleccionar una carátula, entrar a una pantalla, restaurar estado o abrir letras/cola. Solo el botón explícito de expansión en el transporte superior llama a openExpandedPlayer(). No restaurar el estado expandido al relanzar la app.
- Al abrir, llenar el área de contenido de la ventana nativa, sin hoja ni modal, con carátula/título/controles a la izquierda, letras sincronizadas a la derecha, fondo propio de Nøise, y botón explícito de salida. Mantener la navegación y reproducción al cerrar. No forzar un cambio de Space de macOS.
