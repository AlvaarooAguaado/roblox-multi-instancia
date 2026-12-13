# Roblox Multi-Instancia 1.0.1 — Edición clásica (ligera)

![Windows](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![Version](https://img.shields.io/badge/version-1.0.1-64748b)
![License](https://img.shields.io/badge/license-MIT-green)

Esta es la **edición clásica** de Roblox Multi-Instancia: una aplicación **WinForms** sencilla, sin navegador y sin servidor local. Abre varios clientes de Roblox y guarda tus cuentas con la cookie cifrada con DPAPI.

> **Edición congelada.** No recibe funciones nuevas ni cambios de diseño. La v1.0.1 solo corrige la apertura simultánea de varias cuentas; el resto sigue igual que la v1.0.0. Solo se tocará si una actualización de Roblox o Windows la rompe; si arreglarla es complicado, se marcará como obsoleta y se recomendará la edición moderna.

> **¿Quieres la interfaz nueva?** Usa la [edición moderna](https://github.com/AlvaarooAguaado/roblox-multi-instancia/tree/main/modern), con tema oscuro/morado. Si tu PC va justo de RAM, esta clásica es la opción ligera.

![Captura de la edición clásica](captura.png)

> **Proyecto no oficial.** No está afiliado ni respaldado por Roblox Corporation.
> Usa solo cuentas propias. Guardar cookies y abrir varias instancias puede ir contra los Términos de Uso de Roblox; úsalo bajo tu responsabilidad. No compartas cookies con nadie.

## Características

- **Multi-instancia:** abre de 1 a 10 clientes a la vez.
- **Cuentas guardadas:** guarda cada cuenta con su cookie `.ROBLOSECURITY` cifrada con DPAPI (solo tu usuario de Windows puede descifrarla).
- **Abrir una o varias:** doble clic para una cuenta o marca varias y pulsa **Abrir marcadas**.
- **Entrada directa a una experiencia:** guarda un ID o enlace y el cliente entra al juego.
- **Cerrar los demás clientes:** opcional, útil para cambiar de cuenta.
- **Sin navegador y sin servidor local:** la interfaz es una ventana WinForms normal.
- **Sin instalación ni administrador:** solo PowerShell 5.1 (incluido en Windows).

## Requisitos

- Windows 10/11 de 64 bits.
- PowerShell 5.1 (viene con Windows).
- Roblox instalado y abierto al menos una vez.
- **No necesita Edge, Chrome ni ningún navegador.**
- No hace falta ejecutar como administrador.

## Instalación y uso

1. Descarga **`RobloxMulti-Classic-v1.0.1.zip`** desde la [release v2.1.2](https://github.com/AlvaarooAguaado/roblox-multi-instancia/releases/tag/v2.1.2), o el ZIP original de la [release v1.0.0](https://github.com/AlvaarooAguaado/roblox-multi-instancia/releases/tag/v1.0.0).
2. Descomprime el proyecto en una carpeta.
3. Doble clic en **RobloxMulti.vbs** (sin ventana de consola), o en **Iniciar.bat**.
4. En **Cuentas guardadas**, pulsa **Añadir cuenta**.
5. Pega la cookie `.ROBLOSECURITY` y pulsa **Guardar**.
6. Haz doble clic en la cuenta (o selecciónala y pulsa **Abrir cuenta**).

Si prefieres ejecutarlo desde PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\RobloxMulti.ps1
```

### Cómo obtener la cookie

1. Inicia sesión en <https://www.roblox.com> con la cuenta que quieras guardar.
2. Instala una extensión para ver cookies, por ejemplo **Cookie-Editor** (Chrome, Edge o Firefox).
3. Estando en roblox.com, abre la extensión y busca la cookie llamada `.ROBLOSECURITY`.
4. Copia su valor completo y pégalo en el campo **Cookie `.ROBLOSECURITY`**. También puedes pulsar **Pegar**.

> La cookie es como una contraseña: quien la tenga puede entrar en la cuenta. No la compartas con nadie.
> Si cambias la contraseña o cierras la sesión en roblox.com, la cookie caduca y tendrás que añadir una nueva.

## Pestaña Multi-instancia

La pestaña **Multi-instancia** abre clientes sin cuenta guardada: elige cuántos quieres (1-10), opcionalmente un ID de experiencia o un enlace `roblox://...` y pulsa **Abrir clientes**. Después inicia sesión a mano en cada ventana.

## Cómo funciona

- **Varias instancias:** Roblox impide un segundo cliente porque el primero mantiene abiertos los objetos `ROBLOX_singletonEvent` y `ROBLOX_singletonMutex`. La app enumera los handles de `RobloxPlayerBeta.exe` / `RobloxPlayerLauncher.exe` con `NtQuerySystemInformation` y cierra solo esos handles con `DuplicateHandle`. No instala nada, no modifica archivos de Roblox y no usa drivers.
- **Cuentas guardadas:** pide un ticket de autenticación a Roblox usando la cookie guardada (flujo de *client assertion* + CSRF) y lanza el cliente con el protocolo `roblox-player:`. La cookie solo se envía a dominios de Roblox y se guarda cifrada con DPAPI (`CurrentUser`).
- **Interfaz WinForms:** toda la UI está dentro de `RobloxMulti.ps1`. No hay carpeta `ui/` ni servidor HTTP.

## Datos guardados y privacidad

Las cuentas se guardan en:

```text
%APPDATA%\RobloxMulti\accounts.json
```

Las cookies van cifradas con DPAPI (`CurrentUser`). El archivo no contiene las cookies en texto plano. Si lo copias a otro PC u otro usuario de Windows, las cuentas aparecerán pero las cookies no se podrán descifrar; tendrás que volver a añadirlas.

- No hay nube, telemetría ni cuentas externas.
- No hay navegador ni servidor local que pueda exponer la cookie.
- La interfaz nunca muestra la cookie guardada; solo el nombre y los datos de la cuenta.

**No subas nunca `accounts.json` al repositorio.** Ya está excluido en `.gitignore`.

## Diferencias con la edición moderna

| | Clásica | Moderna |
|---|---|---|
| Interfaz | WinForms | Web oscura/morada |
| Navegador | No | Edge/Chrome |
| Servidor local | No | Sí, en `127.0.0.1` |
| Consumo | Bajo | Medio |
| Animaciones | Mínimas | Sí |
| Estado | Congelada | Activa |

Las dos usan el mismo `accounts.json`, así que puedes cambiar de edición sin volver a añadir las cuentas. **No las ejecutes a la vez**: comparten archivo y bloqueo de instancia.

## Problemas frecuentes

- **«La cookie no es válida o ha caducado»**: vuelve a iniciar sesión en roblox.com y copia una cookie nueva.
- **«No se pudo conectar con Roblox»**: revisa la conexión o el antivirus; la app necesita acceso a `roblox.com`, `auth.roblox.com` y `users.roblox.com`.
- **El cliente se abre sin sesión**: guarda una experiencia (ID o enlace) en la cuenta; así se usa el modo de juego con ticket en lugar de abrir la app.
- **No aparece `RobloxPlayerBeta.exe`**: abre Roblox una vez para que se instale.
- **Windows bloquea el `.ps1` descargado**: clic derecho → **Propiedades** → **Desbloquear**, o ejecuta `Unblock-File .\RobloxMulti.ps1`.

## Aviso legal

- Proyecto **no oficial**, sin relación con Roblox Corporation. «Roblox» es una marca de Roblox Corporation.
- Pensado para **cuentas propias** y uso personal/educativo.
- Guardar cookies y abrir varias instancias puede ir contra los **Términos de Uso** de Roblox. El autor no se responsabiliza de suspensiones, bloqueos o pérdidas de cuenta.
- No uses esta herramienta para compartir cuentas, robar cookies ni actividades no permitidas.
- El software se ofrece **tal cual**, sin garantías. Consulta [LICENSE](LICENSE).

## Licencia

[MIT](LICENSE).

[Volver al selector de ediciones](https://github.com/AlvaarooAguaado/roblox-multi-instancia)
