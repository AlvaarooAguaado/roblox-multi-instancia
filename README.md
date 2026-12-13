# Roblox Multi-Instancia

![Windows](https://img.shields.io/badge/platform-Windows%2010%2F11-0078D6)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE)
![Ediciones](https://img.shields.io/badge/ediciones-moderna%20%2B%20cl%C3%A1sica-a855f7)
![License](https://img.shields.io/badge/license-MIT-green)

Aplicación local para **Windows** que abre **varios clientes de Roblox a la vez** y guarda tus cuentas para abrirlas con un clic. El motor es **PowerShell 5.1 + DPAPI**, sin instalador, sin drivers y sin modificar los archivos de Roblox.

Hay **dos ediciones**. Usan el mismo motor y los mismos datos; cambia la interfaz, las dependencias y el consumo.

## Elige tu edición

| | **Moderna** | **Clásica** |
|---|---|---|
| Interfaz | Web oscura con acentos morados | WinForms, sencilla y funcional |
| Navegador | Edge o Chrome en modo app | **No usa navegador** |
| Servidor local | Sí, interno en `127.0.0.1` | **No usa servidor** |
| Consumo | Medio | Bajo |
| Estado | Activa: recibe novedades | Congelada: solo mantenimiento crítico |
| Descarga | [ZIP moderno](https://github.com/AlvaarooAguaado/roblox-multi-instancia/releases/download/v2.1.2/RobloxMulti-Modern-v2.1.1.zip) | [ZIP clásico](https://github.com/AlvaarooAguaado/roblox-multi-instancia/releases/download/v2.1.2/RobloxMulti-Classic-v1.0.1.zip) |
| Código | [`modern/`](modern/) | [`classic/`](classic/) |

**¿Cuál uso?**

- PC con 4 GB de RAM o justo de recursos, o sin Edge/Chrome: **Clásica**.
- PC normal (8 GB o más) y quieres la interfaz nueva: **Moderna**.

La edición clásica es la **v1.0.1 congelada**: la misma app de la v1.0.0 con el fix de apertura simultánea. No recibe funciones nuevas y solo se toca si una actualización de Roblox o Windows la rompe. Si eso pasa y arreglarla es complicado, se marcará como obsoleta y se recomendará la moderna.

## Capturas

| Moderna | Clásica |
|:---:|:---:|
| [![Edición moderna](modern/captura.png)](modern/README.md) | [![Edición clásica](classic/captura.png)](classic/README.md) |

## Descargas

En la release **v2.1.2** están las dos ediciones:

- **Moderna:** `RobloxMulti-Modern-v2.1.1.zip` (sin cambios; la 2.1.1 ya funciona)
- **Clásica:** `RobloxMulti-Classic-v1.0.1.zip` (con el fix de apertura simultánea)

También queda disponible la release original de la clásica: [v1.0.0](https://github.com/AlvaarooAguaado/roblox-multi-instancia/releases/tag/v1.0.0).

Para usar cualquiera de las dos:

1. Descarga el ZIP de la edición que quieras.
2. Descomprímelo en una carpeta.
3. Doble clic en **RobloxMulti.vbs** o en **Iniciar.bat**.

No hace falta instalar nada más. La moderna abrirá una ventana de Edge/Chrome en modo app; la clásica abrirá una ventana normal de Windows.

## Qué comparten

- El mismo motor de cuentas, cifrado DPAPI y lógica de multi-instancia.
- El mismo archivo de datos: `%APPDATA%\RobloxMulti\accounts.json`.
- Puedes cambiar de una edición a otra sin volver a añadir las cuentas.
- **No ejecutes las dos a la vez**: comparten archivo y bloqueo de instancia.
- Sin nube, sin telemetría y sin cuentas externas.

Las cookies se guardan cifradas con DPAPI y **nunca llegan al navegador**. En la edición moderna, la interfaz solo recibe datos públicos; las llamadas a Roblox y el descifrado ocurren en PowerShell.

## Estructura del repositorio

```text
modern/   Edición moderna: launcher, motor, interfaz web y estilos
classic/  Edición clásica: launcher y UI WinForms dentro de RobloxMulti.ps1
```

Cada carpeta tiene su propio README con instrucciones, requisitos y detalles. El `LICENSE` MIT está en la raíz y también dentro de cada edición.

## Requisitos

- Windows 10/11 de 64 bits.
- PowerShell 5.1 (incluido en Windows).
- Roblox instalado y abierto al menos una vez.
- La edición moderna necesita Edge o Chrome; la clásica no.
- No hace falta ejecutar como administrador.

## Aviso legal

- Proyecto **no oficial**, sin relación con Roblox Corporation. «Roblox» es una marca de Roblox Corporation.
- Pensado para **cuentas propias** y uso personal/educativo.
- Guardar cookies y abrir varias instancias puede ir contra los **Términos de Uso** de Roblox. El autor no se responsabiliza de suspensiones, bloqueos o pérdidas de cuenta.
- No uses esta herramienta para compartir cuentas, robar cookies ni actividades no permitidas.
- El software se ofrece **tal cual**, sin garantías. Consulta [LICENSE](LICENSE).

## Licencia

[MIT](LICENSE).

Si este proyecto te resulta útil, deja una estrella: ayuda a que otros lo encuentren.
