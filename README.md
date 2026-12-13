# Roblox Multi-Instancia

![Windows](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![Version](https://img.shields.io/badge/version-2.0.0-a855f7)
![License](https://img.shields.io/badge/license-MIT-green)

Aplicación local para **Windows** que abre **varios clientes de Roblox a la vez** y guarda tus cuentas para abrirlas con un clic, sin escribir la contraseña en cada ventana. La versión 2.0 estrena una interfaz web oscura con acentos morados, servida desde tu propio PC y abierta en una ventana de app de Edge o Chrome.

El motor sigue siendo **PowerShell 5.1 + DPAPI**, sin instalador, sin drivers y sin modificar los archivos de Roblox.

![Captura de la interfaz de Roblox Multi-Instancia](captura.png)

> **Proyecto no oficial.** No está afiliado ni respaldado por Roblox Corporation.
> Usa solo cuentas propias. Guardar cookies y abrir varias instancias puede ir contra los Términos de Uso de Roblox; úsalo bajo tu responsabilidad. No compartas cookies con nadie.

## Novedades de la versión 2.0

- **Interfaz completamente nueva:** tema oscuro, acentos morados, tarjetas, modales y animaciones suaves.
- **App web local:** el servidor escucha solo en `127.0.0.1` y la interfaz se abre en modo app.
- **Cookies fuera del navegador:** la UI nunca recibe `.ROBLOSECURITY`; las llamadas a Roblox y el cifrado ocurren en PowerShell.
- **Trabajos en segundo plano:** abrir cuentas o lanzar varias instancias ya no bloquea la interfaz.
- **Registro de actividad en vivo:** consulta qué está haciendo la app sin abrir una consola.
- **Vista Multi-instancia renovada:** elige de 1 a 10 clientes, una experiencia opcional y libera el bloqueo de instancia.
- **Ajustes integrados:** cierre de otros clientes, liberación de mutex, carpeta de datos y salida segura.
- **Compatible con tus datos anteriores:** conserva el formato de `accounts.json` y las cookies cifradas con DPAPI.

## Características

- **Multi-instancia:** abre de 1 a 10 clientes a la vez.
- **Cuentas guardadas:** guarda cada cuenta con su cookie `.ROBLOSECURITY` cifrada con DPAPI (solo tu usuario de Windows puede descifrarla).
- **Abrir una o varias:** pulsa **Abrir** en una tarjeta o marca varias y usa **Abrir seleccionadas**.
- **Entrada directa a una experiencia:** guarda un ID o un enlace y el cliente entra al juego.
- **Cerrar los demás clientes:** opcional, útil para cambiar de cuenta.
- **Búsqueda y filtros:** encuentra cuentas por nombre, usuario o experiencia.
- **Sin instalación ni administrador:** solo PowerShell 5.1 (incluido en Windows).

## Requisitos

- Windows 10/11 de 64 bits.
- PowerShell 5.1 (viene con Windows).
- Roblox instalado y abierto al menos una vez.
- Edge o Chrome para la ventana de app. Si no están, se usa el navegador predeterminado.
- No hace falta ejecutar como administrador.

## Instalación y uso

1. Descarga la release **v2.0.0** desde la sección [Releases](https://github.com/AlvaarooAguaado/roblox-multi-instancia/releases) o el código del repositorio.
2. Descomprime el proyecto en una carpeta.
3. Doble clic en **RobloxMulti.vbs** (sin ventana de consola) o en **Iniciar.bat**.
4. En **Tus cuentas**, pulsa **Añadir cuenta**.
5. Pega la cookie `.ROBLOSECURITY` y pulsa **Guardar cuenta**.
6. Pulsa **Abrir** en la tarjeta de la cuenta.

La interfaz se abre automáticamente en una ventana de app. Para cerrar la app correctamente, usa **Ajustes → Salir de la app** o cierra la ventana: el servidor local se detendrá solo.

Si prefieres ejecutarlo desde PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\RobloxMulti.ps1
```

Para ver el registro en la consola:

```powershell
powershell -ExecutionPolicy Bypass -File .\RobloxMulti.ps1 -Console
```

### Cómo obtener la cookie

1. Inicia sesión en <https://www.roblox.com> con la cuenta que quieras guardar.
2. Instala una extensión para ver cookies, por ejemplo **Cookie-Editor** (Chrome, Edge o Firefox).
3. Estando en roblox.com, abre la extensión y busca la cookie llamada `.ROBLOSECURITY`.
4. Copia su valor completo y pégalo en el campo **Cookie `.ROBLOSECURITY`**. También puedes pulsar **Pegar**.

> La cookie es como una contraseña: quien la tenga puede entrar en la cuenta. No la compartas con nadie.
> Si cambias la contraseña o cierras la sesión en roblox.com, la cookie caduca y tendrás que añadir una nueva.

## Vista Multi-instancia

La vista **Multi-instancia** abre clientes sin cuenta guardada:

1. Elige cuántos clientes quieres (1-10).
2. Opcionalmente, escribe un ID de experiencia o un enlace de Roblox.
3. Pulsa **Abrir clientes**.
4. Inicia sesión a mano en cada ventana.

La opción **Liberar el bloqueo de instancia** cierra los handles que impiden abrir un segundo cliente. Es lo recomendado para la mayoría de casos.

## Vista Actividad

El registro muestra en tiempo real:

- Aperturas de cuentas y lanzamientos de clientes.
- Cuentas añadidas, editadas o eliminadas.
- Liberación de bloqueos y cierre de clientes.
- Errores de validación de cookies o de conexión con Roblox.

Puedes vaciarlo con **Limpiar** sin afectar a tus cuentas ni a la configuración.

## Cómo funciona

- **Varias instancias:** Roblox impide un segundo cliente porque el primero mantiene abiertos los objetos `ROBLOX_singletonEvent` y `ROBLOX_singletonMutex`. La app enumera los handles de `RobloxPlayerBeta.exe` / `RobloxPlayerLauncher.exe` con `NtQuerySystemInformation` y cierra solo esos handles con `DuplicateHandle`. No instala nada, no modifica archivos de Roblox y no usa drivers.
- **Cuentas guardadas:** pide un ticket de autenticación a Roblox usando la cookie guardada (flujo de *client assertion* + CSRF) y lanza el cliente con el protocolo `roblox-player:`. La cookie solo se envía a dominios de Roblox y se guarda cifrada con DPAPI (`CurrentUser`).
- **Servidor local:** PowerShell sirve la interfaz en `127.0.0.1` con un puerto aleatorio y un token de sesión. La API rechaza peticiones sin el token. Al cerrar la ventana, el servidor se apaga.

## Datos guardados y privacidad

Las cuentas se guardan en:

```text
%APPDATA%\RobloxMulti\accounts.json
```

Las cookies van cifradas con DPAPI (`CurrentUser`). El archivo no contiene las cookies en texto plano. Si lo copias a otro PC u otro usuario de Windows, las cuentas aparecerán pero las cookies no se podrán descifrar; tendrás que volver a añadirlas.

- La interfaz **nunca recibe** la cookie: solo recibe ID, nombre, experiencia y fecha de uso.
- El servidor escucha **solo en `127.0.0.1`** y exige un token local.
- No hay nube, telemetría ni cuentas externas.
- El perfil del navegador en modo app se guarda dentro de la carpeta de datos local; no se sube a ningún sitio.

**No subas nunca `accounts.json` al repositorio.** Ya está excluido en `.gitignore`.

## Problemas frecuentes

- **«La cookie no es válida o ha caducado»**: vuelve a iniciar sesión en roblox.com y copia una cookie nueva.
- **«No se pudo conectar con Roblox»**: revisa la conexión o el antivirus; la app necesita acceso a `roblox.com`, `auth.roblox.com` y `users.roblox.com`.
- **El cliente se abre sin sesión**: guarda una experiencia (ID o enlace) en la cuenta; así se usa el modo de juego con ticket en lugar de abrir la app.
- **No aparece `RobloxPlayerBeta.exe`**: abre Roblox una vez para que se instale.
- **Windows bloquea el `.ps1` descargado**: clic derecho → **Propiedades** → **Desbloquear**, o ejecuta `Unblock-File .\RobloxMulti.ps1`.
- **La interfaz no se abre**: ejecuta `RobloxMulti.ps1 -Console` y revisa el mensaje; también puedes abrir la dirección que aparece en el registro.
- **Quiero empezar de cero**: cierra la app, borra `%APPDATA%\RobloxMulti\accounts.json` y vuelve a abrirla.

## Aviso legal

- Proyecto **no oficial**, sin relación con Roblox Corporation. «Roblox» es una marca de Roblox Corporation.
- Pensado para **cuentas propias** y uso personal/educativo.
- Guardar cookies y abrir varias instancias puede ir contra los **Términos de Uso** de Roblox. El autor no se responsabiliza de suspensiones, bloqueos o pérdidas de cuenta.
- No uses esta herramienta para compartir cuentas, robar cookies ni actividades no permitidas.
- El software se ofrece **tal cual**, sin garantías. Consulta [LICENSE](LICENSE).

## Licencia

[MIT](LICENSE).

Si este proyecto te resulta útil, deja una ⭐: ayuda a que otros lo encuentren.
