# NøiseCore
- Port nativo de Nøise (CrissMzs/sonora), con Swift/SwiftUI/AppKit/AVFoundation; no WebView, Electron ni Tauri.
- Los contratos actuales de Supabase y R2 son la referencia. No modificar producción, esquemas ni el repositorio PWA sin petición explícita. Nunca incluir tokens, credenciales privadas o datos de usuario en Git.
- Mantener la compatibilidad macOS/Apple Silicon; conservar NoiseCore reutilizable por iOS.
- Registrar las funciones realmente implementadas y las pendientes en docs/PARITY.md. Las pruebas unitarias y la compilación no sustituyen las pruebas de UI, hardware y backend.
- Commits incrementales a main por petición de Criss. Actualizar versión nativa, ejecutar pruebas/CI y corregir fallos de compilación antes de anunciar estabilidad.
