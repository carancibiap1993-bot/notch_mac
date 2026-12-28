# Notch — la Isla Dinámica del iPhone, en el notch del Mac

[![Descargar](https://img.shields.io/badge/Descargar-Notch.zip-7c6cff?style=for-the-badge&logo=apple)](https://github.com/carancibiap1993-bot/notch_mac/releases/latest/download/Notch.zip)
![macOS 13+](https://img.shields.io/badge/macOS-13%2B-black?style=flat-square) ![Swift](https://img.shields.io/badge/SwiftUI-orange?style=flat-square&logo=swift&logoColor=white) ![Licencia MIT](https://img.shields.io/badge/licencia-MIT-green?style=flat-square)

> 🇬🇧 **Dynamic Island for your MacBook notch** — music controls, file shelf, battery and a shift countdown. Free, open source, never covers your menu bar.

![Notch](docs/notch.png)

App gratuita para macOS que convierte el notch del MacBook en una **Isla Dinámica** como la del iPhone. Muestra lo que está pasando en segundo plano sin tapar nunca la barra de menús.

## Qué hace

- **Se adapta a la barra:** mide los menús de la app activa y los íconos de la derecha, y solo usa el espacio libre. Si no cabe, se achica a una versión mini.
- **Música:** Spotify y Apple Music, con carátula, onda y controles (anterior, pausa y siguiente). Si la app de música está al frente, no se repite en el notch.
- **Turno minero:** días que faltan para subir o bajar de turno (4x4, 4x3, 5x2, 7x7, 10x10, 14x14).
- **Bandeja de archivos:** arrastra archivos al notch y sácalos después hacia otra carpeta, un correo o un chat.
- **Batería:** aparece mientras carga o cuando baja del 20%.
- **Al pasar el mouse** se expande con tarjetas de vidrio estilo macOS. Al hacer clic en una tarjeta se abre su app, y la ✕ oculta esa actividad.
- **Clic derecho:** menú nativo para elegir qué mostrar y configurar tu turno.

## Requisitos

- Un Mac **con notch** (MacBook Air o Pro con Apple Silicon).
- macOS 13 Ventura o superior.

## Instalar (descarga directa)

1. Descarga **Notch.zip** desde [Releases](../../releases/latest) y descomprímelo.
2. Arrastra **Notch.app** a la carpeta **Aplicaciones**.
3. La primera vez, macOS va a decir que es de un *desarrollador no identificado*, porque la app no está firmada con una cuenta de pago de Apple. Para abrirla:
   - Haz **clic derecho sobre Notch.app → Abrir → Abrir**, o
   - en **Ajustes del Sistema → Privacidad y seguridad**, baja hasta el final y presiona **Abrir igualmente**.

   Si sigue sin abrir, ejecuta esto en Terminal:
   ```
   xattr -dr com.apple.quarantine /Applications/Notch.app
   ```
4. Activa **Notch** en **Ajustes del Sistema → Privacidad y seguridad → Accesibilidad**. Lo necesita para saber dónde terminan los menús y no taparlos.
5. La primera vez que suene música, macOS te pedirá permiso para que Notch lea Spotify o Música. Acéptalo.

No aparece en el Dock. Se abre con Spotlight (⌘ + Espacio → "Notch") y se cierra con clic derecho sobre el notch → **Salir de Notch**. Para que se abra sola al encender el Mac, agrégala en **Ajustes del Sistema → General → Ítems de inicio**.

## Compilar desde el código

No necesitas Xcode, solo las herramientas de línea de comandos:

```
xcode-select --install
git clone https://github.com/carancibiap1993-bot/notch_mac.git
cd notch_mac
bash build.sh
```

`build.sh` compila con `swiftc`, arma `Notch.app`, la copia a Aplicaciones y la abre. Todo el código está en un solo archivo, `Notch.swift` (SwiftUI + AppKit).

## Hecho con

Swift · SwiftUI · AppKit — creado conversando con [Claude](https://claude.ai).

¿Ideas o problemas? Abre un *issue*. Licencia MIT.
