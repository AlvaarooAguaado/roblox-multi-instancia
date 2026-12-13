#requires -version 5.1
<#
    Roblox Multi-Instancia 1.0.1
    ----------------------------
    Abre varios clientes de Roblox a la vez y guarda cuentas para abrirlas
    con un clic (sin escribir la contraseña en cada ventana).

    Cómo funciona:
      - Para abrir varias instancias se cierran los handles llamados
        "ROBLOX_singleton*" de los procesos de Roblox (el bloqueo que impide
        abrir un segundo cliente).
      - Las cuentas se guardan con su cookie .ROBLOSECURITY cifrada con DPAPI
        (solo la puede descifrar tu usuario de Windows). Al abrir una cuenta,
        la app pide un ticket de autenticación a Roblox y lanza el cliente
        directamente con ese ticket.

    Uso: doble clic en RobloxMulti.vbs (sin ventana de consola)
         o ejecutar: powershell -ExecutionPolicy Bypass -File RobloxMulti.ps1

    Usa solo cuentas propias. Guardar cookies y abrir varias cuentas puede ir
    contra los términos de Roblox; úsalo bajo tu responsabilidad.
#>

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.Net.Http

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::Expect100Continue = $false
}
catch { }

[void][System.Windows.Forms.Application]::EnableVisualStyles()

if (-not ('RobloxMulti.MutexKiller' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace RobloxMulti
{
    public static class MutexKiller
    {
        private const int SystemExtendedHandleInformation = 64;
        private const int ObjectNameInformation = 1;
        private const int ObjectTypeInformation = 2;
        private const uint ProcessDupHandle = 0x0040;
        private const uint DuplicateCloseSource = 0x0001;
        private const uint DuplicateSameAccess = 0x0002;
        private const int StatusInfoLengthMismatch = unchecked((int)0xC0000004);
        private const int StatusBufferTooSmall = unchecked((int)0xC0000023);

        [StructLayout(LayoutKind.Sequential)]
        private struct HandleEntry
        {
            public IntPtr Object;
            public IntPtr ProcessId;
            public IntPtr Handle;
            public uint GrantedAccess;
            public ushort CreatorBackTraceIndex;
            public ushort ObjectTypeIndex;
            public uint HandleAttributes;
            public uint Reserved;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct UnicodeString
        {
            public ushort Length;
            public ushort MaximumLength;
            public IntPtr Buffer;
        }

        [DllImport("ntdll.dll")]
        private static extern int NtQuerySystemInformation(int infoClass, IntPtr buffer, int length, out int returnLength);

        [DllImport("ntdll.dll")]
        private static extern int NtQueryObject(IntPtr handle, int infoClass, IntPtr buffer, int length, out int returnLength);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern IntPtr OpenProcess(uint access, bool inherit, int processId);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool DuplicateHandle(IntPtr sourceProcess, IntPtr sourceHandle, IntPtr targetProcess,
                                                   out IntPtr targetHandle, uint access, bool inherit, uint options);

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool CloseHandle(IntPtr handle);

        [DllImport("kernel32.dll")]
        private static extern IntPtr GetCurrentProcess();

        private static string QueryString(IntPtr handle, int infoClass, int initialSize)
        {
            int needed;
            NtQueryObject(handle, infoClass, IntPtr.Zero, 0, out needed);

            int size = Math.Max(needed, initialSize);
            for (int attempt = 0; attempt < 4; attempt++)
            {
                IntPtr buffer = Marshal.AllocHGlobal(size);
                try
                {
                    int status = NtQueryObject(handle, infoClass, buffer, size, out needed);
                    if (status == 0)
                    {
                        UnicodeString s = (UnicodeString)Marshal.PtrToStructure(buffer, typeof(UnicodeString));
                        if (s.Buffer == IntPtr.Zero || s.Length == 0) return string.Empty;
                        return Marshal.PtrToStringUni(s.Buffer, s.Length / 2);
                    }
                    if (status != StatusInfoLengthMismatch && status != StatusBufferTooSmall) return null;
                }
                finally
                {
                    Marshal.FreeHGlobal(buffer);
                }
                size *= 2;
            }
            return null;
        }

        /// <summary>
        /// Cierra los handles llamados "ROBLOX_singleton*" (evento/mutex) en los
        /// procesos indicados. Devuelve cuántos handles se cerraron.
        /// </summary>
        public static int CloseSingletonHandles(string[] processNames)
        {
            if (processNames == null || processNames.Length == 0) return 0;

            List<int> pids = new List<int>();
            foreach (string name in processNames)
            {
                try
                {
                    foreach (Process p in Process.GetProcessesByName(name)) pids.Add(p.Id);
                }
                catch { }
            }
            if (pids.Count == 0) return 0;

            int size = 1 << 20;
            IntPtr buffer = IntPtr.Zero;
            while (true)
            {
                buffer = Marshal.AllocHGlobal(size);
                int returned;
                int status = NtQuerySystemInformation(SystemExtendedHandleInformation, buffer, size, out returned);
                if (status == 0) break;

                Marshal.FreeHGlobal(buffer);
                buffer = IntPtr.Zero;

                if (status == StatusInfoLengthMismatch && size < (1 << 28))
                {
                    size *= 2;
                    continue;
                }
                return 0;
            }

            int closed = 0;
            try
            {
                long count = Marshal.ReadIntPtr(buffer).ToInt64();
                int entrySize = Marshal.SizeOf(typeof(HandleEntry));
                long entries = buffer.ToInt64() + IntPtr.Size * 2;
                IntPtr self = GetCurrentProcess();

                for (long i = 0; i < count; i++)
                {
                    HandleEntry entry = (HandleEntry)Marshal.PtrToStructure(
                        new IntPtr(entries + i * entrySize), typeof(HandleEntry));

                    int pid = entry.ProcessId.ToInt32();
                    if (!pids.Contains(pid)) continue;

                    IntPtr process = OpenProcess(ProcessDupHandle, false, pid);
                    if (process == IntPtr.Zero) continue;

                    try
                    {
                        IntPtr copy;
                        if (!DuplicateHandle(process, entry.Handle, self, out copy, 0, false, DuplicateSameAccess))
                            continue;

                        try
                        {
                            string type = QueryString(copy, ObjectTypeInformation, 512);
                            if (type != "Event" && type != "Mutant") continue;

                            string objectName = QueryString(copy, ObjectNameInformation, 1024);
                            if (string.IsNullOrEmpty(objectName)) continue;
                            if (objectName.IndexOf("ROBLOX_singleton", StringComparison.OrdinalIgnoreCase) < 0) continue;

                            IntPtr dummy;
                            if (DuplicateHandle(process, entry.Handle, self, out dummy, 0, false,
                                                DuplicateCloseSource | DuplicateSameAccess))
                            {
                                CloseHandle(dummy);
                                closed++;
                            }
                        }
                        finally
                        {
                            CloseHandle(copy);
                        }
                    }
                    finally
                    {
                        CloseHandle(process);
                    }
                }
            }
            finally
            {
                Marshal.FreeHGlobal(buffer);
            }

            return closed;
        }
    }
}
'@
}

# ---------------------------------------------------------------- utilidades

function Write-Log {
    param([string]$Message)
    if (-not $script:log) { return }
    $script:log.AppendText(('[{0}] {1}{2}' -f (Get-Date -Format 'HH:mm:ss'), $Message, [Environment]::NewLine))
    $script:log.SelectionStart = $script:log.TextLength
    $script:log.ScrollToCaret()
    [System.Windows.Forms.Application]::DoEvents()
}

function Get-RobloxExe {
    $roots = @(
        (Join-Path $env:LOCALAPPDATA 'Roblox\Versions'),
        (Join-Path ${env:ProgramFiles(x86)} 'Roblox\Versions'),
        (Join-Path $env:ProgramFiles 'Roblox\Versions')
    )

    $candidates = foreach ($root in $roots) {
        if (Test-Path -LiteralPath $root) {
            Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $exe = Join-Path $_.FullName 'RobloxPlayerBeta.exe'
                if (Test-Path -LiteralPath $exe) { Get-Item -LiteralPath $exe }
            }
        }
    }

    $best = $candidates | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($best) { return $best.FullName }
    return $null
}

function Get-RobloxCount {
    return @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue).Count
}

function Close-SingletonMutex {
    return [RobloxMulti.MutexKiller]::CloseSingletonHandles(@('RobloxPlayerBeta', 'RobloxPlayerLauncher'))
}

function Wait-SingletonRelease {
    param(
        [int]$TimeoutSeconds = 10,
        [int]$PollMilliseconds = 300,
        [int]$SettleMilliseconds = 700
    )
    # Espera a que el cliente cree ROBLOX_singletonMutex/Event antes de
    # liberarlos. Sin esta espera, al abrir dos cuentas seguidas una de las
    # dos ventanas se queda bloqueada y termina cerrándose.
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $released = 0

    while ((Get-Date) -lt $deadline) {
        [System.Windows.Forms.Application]::DoEvents()
        $closed = Close-SingletonMutex
        if ($closed -gt 0) {
            $released += $closed
            # Algunos clientes crean el mutex y el evento por separado.
            Start-Sleep -Milliseconds $SettleMilliseconds
            [System.Windows.Forms.Application]::DoEvents()
            $extra = Close-SingletonMutex
            if ($extra -gt 0) {
                $released += $extra
                continue
            }
            break
        }
        Start-Sleep -Milliseconds $PollMilliseconds
    }

    return $released
}

function Close-AllRobloxClients {
    $names = @('RobloxPlayerBeta', 'RobloxPlayerLauncher')
    $processes = @()
    foreach ($name in $names) {
        $processes += @(Get-Process -Name $name -ErrorAction SilentlyContinue)
    }
    if ($processes.Count -eq 0) { return 0 }

    $total = $processes.Count
    foreach ($process in $processes) {
        try { [void]$process.CloseMainWindow() } catch { }
    }

    $deadline = (Get-Date).AddSeconds(4)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
        [System.Windows.Forms.Application]::DoEvents()
        $left = 0
        foreach ($name in $names) {
            $left += @(Get-Process -Name $name -ErrorAction SilentlyContinue).Count
        }
        if ($left -eq 0) { return $total }
    }

    foreach ($name in $names) {
        foreach ($process in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try { $process.Kill() } catch { }
        }
    }
    Start-Sleep -Milliseconds 500
    return $total
}

# ------------------------------------------------------- cuentas guardadas

$script:StoreDir = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'RobloxMulti'
$script:StorePath = Join-Path $script:StoreDir 'accounts.json'
$script:Accounts = @()
$script:CloseOthers = $true

function Protect-Cookie {
    param([string]$Cookie)
    if (-not $Cookie) { return '' }
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Cookie)
    $entropy = New-Object byte[] 0
    $protected = [System.Security.Cryptography.ProtectedData]::Protect(
        $bytes, $entropy, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    return [Convert]::ToBase64String($protected)
}

function Unprotect-Cookie {
    param([string]$Protected)
    if (-not $Protected) { return '' }
    $bytes = [Convert]::FromBase64String($Protected)
    $entropy = New-Object byte[] 0
    $plain = [System.Security.Cryptography.ProtectedData]::Unprotect(
        $bytes, $entropy, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
    return [System.Text.Encoding]::UTF8.GetString($plain)
}

function Normalize-Cookie {
    param([string]$Value)
    if (-not $Value) { return '' }
    $cookie = $Value.Trim()
    $cookie = $cookie -replace '(?i)^\s*cookie\s*:\s*', ''
    $cookie = $cookie -replace '(?i)^\.ROBLOSECURITY\s*=\s*', ''
    if ($cookie.Length -ge 2 -and $cookie.StartsWith('"') -and $cookie.EndsWith('"')) {
        $cookie = $cookie.Substring(1, $cookie.Length - 2)
    }
    $cookie = $cookie -replace '\s+', ''
    return $cookie
}

function Save-Store {
    try {
        if (-not (Test-Path -LiteralPath $script:StoreDir)) {
            New-Item -ItemType Directory -Path $script:StoreDir -Force | Out-Null
        }

        $accounts = @()
        foreach ($account in @($script:Accounts)) {
            $accounts += [ordered]@{
                id          = [string]$account.Id
                username    = [string]$account.Username
                displayName = [string]$account.DisplayName
                userId      = [long]$account.UserId
                cookie      = [string]$account.CookieProtected
                place       = [string]$account.Place
                added       = [string]$account.Added
                lastUsed    = [string]$account.LastUsed
            }
        }

        $payload = [ordered]@{
            version     = 1
            closeOthers = [bool]$script:CloseOthers
            accounts    = $accounts
        }

        $json = $payload | ConvertTo-Json -Depth 6
        $temp = $script:StorePath + '.tmp'
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($temp, $json, $utf8)
        Move-Item -LiteralPath $temp -Destination $script:StorePath -Force
    }
    catch {
        Write-Log ('No se pudieron guardar las cuentas: ' + $_.Exception.Message)
    }
}

function Initialize-Store {
    $script:Accounts = @()
    $script:CloseOthers = $true

    if (-not (Test-Path -LiteralPath $script:StorePath)) { return }

    try {
        $raw = Get-Content -LiteralPath $script:StorePath -Raw -ErrorAction Stop
        if ([string]::IsNullOrWhiteSpace($raw)) { return }
        $data = $raw | ConvertFrom-Json -ErrorAction Stop

        if ($null -ne $data.closeOthers) {
            $script:CloseOthers = [bool]$data.closeOthers
        }

        $loaded = @()
        foreach ($item in @($data.accounts)) {
            if ($null -eq $item -or -not $item.id) { continue }
            $userId = 0
            if ($null -ne $item.userId) {
                try { $userId = [long]$item.userId } catch { $userId = 0 }
            }
            $loaded += [pscustomobject]@{
                Id              = [string]$item.id
                Username        = [string]$item.username
                DisplayName     = [string]$item.displayName
                UserId          = $userId
                CookieProtected = [string]$item.cookie
                Place           = [string]$item.place
                Added           = [string]$item.added
                LastUsed        = [string]$item.lastUsed
            }
        }
        $script:Accounts = $loaded
    }
    catch {
        Write-Log ('No se pudieron cargar las cuentas guardadas: ' + $_.Exception.Message)
        try {
            Copy-Item -LiteralPath $script:StorePath -Destination ($script:StorePath + '.bak') -Force
        }
        catch { }
        $script:Accounts = @()
    }
}

# --------------------------------------------------------------- API Roblox

$script:UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

function Invoke-RobloxHttp {
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [ValidateSet('GET', 'POST')][string]$Method = 'GET',
        [string]$Cookie = '',
        [hashtable]$Headers = @{},
        [object]$Body = $null,
        [string]$ContentType = 'application/x-www-form-urlencoded'
    )

    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseCookies = $false
    $handler.AllowAutoRedirect = $true
    $handler.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate

    $client = New-Object System.Net.Http.HttpClient -ArgumentList $handler
    $client.Timeout = [TimeSpan]::FromSeconds(15)
    $request = $null
    $response = $null

    try {
        $request = New-Object System.Net.Http.HttpRequestMessage
        $request.Method = New-Object System.Net.Http.HttpMethod -ArgumentList $Method
        $request.RequestUri = [Uri]$Uri
        [void]$request.Headers.TryAddWithoutValidation('User-Agent', $script:UserAgent)
        [void]$request.Headers.TryAddWithoutValidation('Accept', 'application/json, text/plain, */*')
        if ($Cookie) {
            [void]$request.Headers.TryAddWithoutValidation('Cookie', '.ROBLOSECURITY=' + $Cookie)
        }
        foreach ($key in $Headers.Keys) {
            [void]$request.Headers.TryAddWithoutValidation([string]$key, [string]$Headers[$key])
        }
        if ($null -ne $Body) {
            $request.Content = New-Object System.Net.Http.StringContent -ArgumentList ([string]$Body), ([System.Text.Encoding]::UTF8), $ContentType
        }

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        try {
            $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $headerTable = @{}
            foreach ($header in $response.Headers) {
                $headerTable[$header.Key.ToLowerInvariant()] = (@($header.Value) -join ', ')
            }
            foreach ($header in $response.Content.Headers) {
                $headerTable[$header.Key.ToLowerInvariant()] = (@($header.Value) -join ', ')
            }
            return [pscustomobject]@{
                Status  = [int]$response.StatusCode
                Content = $text
                Headers = $headerTable
            }
        }
        finally {
            $response.Dispose()
        }
    }
    catch {
        $inner = $_.Exception
        while ($inner.InnerException) { $inner = $inner.InnerException }
        if ($inner -is [System.Threading.Tasks.TaskCanceledException] -or $inner -is [System.TimeoutException]) {
            throw 'Roblox tardó demasiado en responder. Inténtalo de nuevo.'
        }
        if ($inner -is [System.Net.Http.HttpRequestException] -or $inner -is [System.Net.WebException]) {
            throw 'No se pudo conectar con Roblox. Comprueba tu conexión a Internet.'
        }
        throw
    }
    finally {
        if ($request) { $request.Dispose() }
        $client.Dispose()
        $handler.Dispose()
    }
}

function Get-RobloxApiError {
    param($Response)
    if ($Response -and $Response.Content) {
        try {
            $json = $Response.Content | ConvertFrom-Json
            if ($json.errors) {
                $messages = @()
                foreach ($errorItem in @($json.errors)) {
                    if ($errorItem.message) { $messages += [string]$errorItem.message }
                }
                if ($messages.Count -gt 0) { return ($messages -join ' ') }
            }
        }
        catch { }
    }
    if ($Response) {
        switch ($Response.Status) {
            401 { return 'La cookie no es válida o ha caducado.' }
            403 { return 'Solicitud rechazada (403). Puede que la cookie haya caducado o Roblox pida una verificación.' }
            429 { return 'Demasiadas solicitudes. Espera un minuto y vuelve a intentarlo.' }
            default {
                if ($Response.Status -ge 500) { return 'Roblox está teniendo problemas. Inténtalo más tarde.' }
            }
        }
    }
    return 'Error desconocido.'
}

function Get-RobloxUserInfo {
    param([string]$Cookie)

    $headers = @{ Referer = 'https://www.roblox.com/'; Origin = 'https://www.roblox.com' }
    $response = Invoke-RobloxHttp -Uri 'https://users.roblox.com/v1/users/authenticated' -Cookie $Cookie -Headers $headers

    if ($response.Status -eq 200 -and $response.Content) {
        try {
            $json = $response.Content | ConvertFrom-Json
            $name = [string]$json.name
            $id = [long]$json.id
            if ($name -and $id -gt 0) {
                return [pscustomobject]@{
                    Name        = $name
                    DisplayName = [string]$json.displayName
                    Id          = $id
                }
            }
        }
        catch { }
    }

    try {
        $alt = Invoke-RobloxHttp -Uri 'https://www.roblox.com/my/account/json' -Cookie $Cookie -Headers $headers
        if ($alt.Status -eq 200 -and $alt.Content) {
            $json = $alt.Content | ConvertFrom-Json
            $name = [string]$json.Name
            $id = [long]$json.UserId
            if ($name -and $id -gt 0) {
                return [pscustomobject]@{
                    Name        = $name
                    DisplayName = [string]$json.DisplayName
                    Id          = $id
                }
            }
        }
    }
    catch { }

    if ($response.Status -eq 401) {
        throw 'La cookie no es válida o ha caducado. Vuelve a iniciar sesión en roblox.com y copia una nueva.'
    }

    $detail = Get-RobloxApiError -Response $response
    throw ('Roblox no aceptó la cookie (HTTP {0}). {1}' -f $response.Status, $detail)
}

function Get-RobloxAuthTicket {
    param([string]$Cookie)

    $baseHeaders = @{ Referer = 'https://www.roblox.com/'; Origin = 'https://www.roblox.com' }

    # 1) Roblox exige un "client assertion" ligado a la sesión.
    $assertResponse = Invoke-RobloxHttp -Uri 'https://auth.roblox.com/v1/client-assertion' -Cookie $Cookie -Headers $baseHeaders
    $assertion = $null
    $assertError = $null
    if ($assertResponse.Status -eq 200 -and $assertResponse.Content) {
        try {
            $assertJson = $assertResponse.Content | ConvertFrom-Json
            if ($assertJson.clientAssertion) { $assertion = [string]$assertJson.clientAssertion }
        }
        catch { }
    }

    if (-not $assertion) {
        $assertError = Get-RobloxApiError -Response $assertResponse
        if ($assertResponse.Status -eq 401) {
            throw 'La cookie no es válida o ha caducado. Vuelve a iniciar sesión en roblox.com y copia una nueva.'
        }
        if ($assertResponse.Status -eq 429) {
            throw 'Demasiadas solicitudes a Roblox. Espera un minuto y vuelve a intentarlo.'
        }
    }

    # 2) Token CSRF. Un POST sin token devuelve 403 con la cabecera x-csrf-token.
    $first = Invoke-RobloxHttp -Uri 'https://auth.roblox.com/v1/authentication-ticket/' -Method POST -Cookie $Cookie -Headers $baseHeaders -Body ''
    if ($first.Headers['rbx-authentication-ticket']) {
        return $first.Headers['rbx-authentication-ticket']
    }

    $csrf = $first.Headers['x-csrf-token']
    if (-not $csrf) {
        $logout = Invoke-RobloxHttp -Uri 'https://auth.roblox.com/v2/logout' -Method POST -Cookie $Cookie -Headers $baseHeaders -Body ''
        $csrf = $logout.Headers['x-csrf-token']
    }
    if (-not $csrf) {
        $detail = if ($assertError) { $assertError } else { Get-RobloxApiError -Response $first }
        throw ('No se pudo iniciar la autenticación con Roblox. ' + $detail)
    }

    # 3) Canje del client assertion por el ticket de autenticación.
    $attempts = @()
    if ($assertion) {
        $attempts += [pscustomobject]@{
            Body        = 'clientAssertion=' + [Uri]::EscapeDataString($assertion)
            ContentType = 'application/x-www-form-urlencoded'
        }
        $attempts += [pscustomobject]@{
            Body        = (@{ clientAssertion = $assertion } | ConvertTo-Json -Compress)
            ContentType = 'application/json'
        }
    }
    $attempts += [pscustomobject]@{
        Body        = ''
        ContentType = 'application/x-www-form-urlencoded'
    }

    $lastResponse = $first
    foreach ($attempt in $attempts) {
        $headers = @{
            Referer      = 'https://www.roblox.com/'
            Origin       = 'https://www.roblox.com'
            'X-CSRF-TOKEN' = $csrf
        }
        $response = Invoke-RobloxHttp -Uri 'https://auth.roblox.com/v1/authentication-ticket/' -Method POST -Cookie $Cookie -Headers $headers -Body $attempt.Body -ContentType $attempt.ContentType
        $lastResponse = $response
        if ($response.Headers['rbx-authentication-ticket']) {
            return $response.Headers['rbx-authentication-ticket']
        }
        if ($response.Headers['x-csrf-token']) {
            $csrf = $response.Headers['x-csrf-token']
        }
    }

    $detail = Get-RobloxApiError -Response $lastResponse
    if ($assertError -and $detail -eq 'Error desconocido.') { $detail = $assertError }
    throw ('Roblox no devolvió un ticket de autenticación. ' + $detail)
}

function Get-PlaceIdFromText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $value = $Text.Trim()
    if ($value -match '^\d+$') { return $value }
    if ($value -match '(?i)placeId=(\d+)') { return $Matches[1] }
    if ($value -match '(?i)/games/(\d+)') { return $Matches[1] }
    if ($value -match '(?i)/game/(\d+)') { return $Matches[1] }
    return $null
}

function New-RobloxLaunchUri {
    param(
        [Parameter(Mandatory = $true)][string]$Ticket,
        [string]$PlaceId = ''
    )

    $launchTime = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $trackerId = '{0}{1}' -f (Get-Random -Minimum 500000 -Maximum 600000), (Get-Random -Minimum 10000 -Maximum 90000)

    if ($PlaceId) {
        $placeUrl = 'https://assetgame.roblox.com/game/PlaceLauncher.ashx?request=RequestGame&browserTrackerId={0}&placeId={1}&isPlayTogetherGame=false' -f $trackerId, $PlaceId
        $encoded = [Uri]::EscapeDataString($placeUrl)
        return ('roblox-player:1+launchmode:play+gameinfo:{0}+launchtime:{1}+placelauncherurl:{2}+browsertrackerid:{3}+robloxLocale:es_es+gameLocale:es_es+LaunchExp:InApp' -f $Ticket, $launchTime, $encoded, $trackerId)
    }

    return ('roblox-player:1+launchmode:app+gameinfo:{0}+launchtime:{1}+browsertrackerid:{2}+robloxLocale:es_es+gameLocale:es_es+LaunchExp:InApp' -f $Ticket, $launchTime, $trackerId)
}

# =========================================================== INTERFAZ =======

$script:busy = $false

$script:form = New-Object System.Windows.Forms.Form
$script:form.Text = 'Roblox Multi-Instancia'
$script:form.ClientSize = New-Object System.Drawing.Size(660, 632)
$script:form.StartPosition = 'CenterScreen'
$script:form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedSingle
$script:form.MaximizeBox = $false
$script:form.Font = New-Object System.Drawing.Font('Segoe UI', 9)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'Roblox Multi-Instancia'
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI', 15, [System.Drawing.FontStyle]::Bold)
$lblTitle.AutoSize = $true
$lblTitle.Location = New-Object System.Drawing.Point(16, 10)
$script:form.Controls.Add($lblTitle)

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = 'Tus cuentas guardadas y varios clientes de Roblox, con un clic.'
$lblSub.ForeColor = [System.Drawing.Color]::DimGray
$lblSub.AutoSize = $true
$lblSub.Location = New-Object System.Drawing.Point(18, 44)
$script:form.Controls.Add($lblSub)

$script:btnExit = New-Object System.Windows.Forms.Button
$script:btnExit.Text = 'Salir'
$script:btnExit.Location = New-Object System.Drawing.Point(562, 14)
$script:btnExit.Size = New-Object System.Drawing.Size(80, 28)
$script:form.Controls.Add($script:btnExit)

$script:tabs = New-Object System.Windows.Forms.TabControl
$script:tabs.Location = New-Object System.Drawing.Point(14, 72)
$script:tabs.Size = New-Object System.Drawing.Size(632, 430)
$script:tabs.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$script:form.Controls.Add($script:tabs)

# --------------------------------------------------- pestaña de cuentas

$tabAccounts = New-Object System.Windows.Forms.TabPage
$tabAccounts.Text = 'Cuentas guardadas'
$tabAccounts.Padding = New-Object System.Windows.Forms.Padding(8)
$script:tabs.TabPages.Add($tabAccounts)

$script:listAccounts = New-Object System.Windows.Forms.ListView
$script:listAccounts.Location = New-Object System.Drawing.Point(8, 8)
$script:listAccounts.Size = New-Object System.Drawing.Size(450, 300)
$script:listAccounts.View = 'Details'
$script:listAccounts.CheckBoxes = $true
$script:listAccounts.FullRowSelect = $true
$script:listAccounts.MultiSelect = $false
$script:listAccounts.HideSelection = $false
$script:listAccounts.HeaderStyle = 'Nonclickable'
$script:listAccounts.ShowItemToolTips = $true
[void]$script:listAccounts.Columns.Add('Cuenta', 130)
[void]$script:listAccounts.Columns.Add('Nombre', 115)
[void]$script:listAccounts.Columns.Add('Experiencia', 80)
[void]$script:listAccounts.Columns.Add('Último uso', 105)
$tabAccounts.Controls.Add($script:listAccounts)

$script:btnAddAccount = New-Object System.Windows.Forms.Button
$script:btnAddAccount.Text = 'Añadir cuenta'
$script:btnAddAccount.Location = New-Object System.Drawing.Point(466, 8)
$script:btnAddAccount.Size = New-Object System.Drawing.Size(138, 32)
$tabAccounts.Controls.Add($script:btnAddAccount)

$script:btnEditAccount = New-Object System.Windows.Forms.Button
$script:btnEditAccount.Text = 'Editar'
$script:btnEditAccount.Location = New-Object System.Drawing.Point(466, 48)
$script:btnEditAccount.Size = New-Object System.Drawing.Size(138, 32)
$tabAccounts.Controls.Add($script:btnEditAccount)

$script:btnDeleteAccount = New-Object System.Windows.Forms.Button
$script:btnDeleteAccount.Text = 'Eliminar'
$script:btnDeleteAccount.Location = New-Object System.Drawing.Point(466, 88)
$script:btnDeleteAccount.Size = New-Object System.Drawing.Size(138, 32)
$tabAccounts.Controls.Add($script:btnDeleteAccount)

$script:btnOpenAccount = New-Object System.Windows.Forms.Button
$script:btnOpenAccount.Text = 'Abrir cuenta'
$script:btnOpenAccount.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$script:btnOpenAccount.Location = New-Object System.Drawing.Point(466, 132)
$script:btnOpenAccount.Size = New-Object System.Drawing.Size(138, 40)
$tabAccounts.Controls.Add($script:btnOpenAccount)

$script:btnOpenChecked = New-Object System.Windows.Forms.Button
$script:btnOpenChecked.Text = 'Abrir marcadas'
$script:btnOpenChecked.Location = New-Object System.Drawing.Point(466, 178)
$script:btnOpenChecked.Size = New-Object System.Drawing.Size(138, 34)
$tabAccounts.Controls.Add($script:btnOpenChecked)

$script:btnHelp = New-Object System.Windows.Forms.Button
$script:btnHelp.Text = '¿Cómo añadir una cuenta?'
$script:btnHelp.Location = New-Object System.Drawing.Point(466, 218)
$script:btnHelp.Size = New-Object System.Drawing.Size(138, 38)
$tabAccounts.Controls.Add($script:btnHelp)

$script:chkCloseOthers = New-Object System.Windows.Forms.CheckBox
$script:chkCloseOthers.Text = 'Cerrar los demás clientes de Roblox antes de abrir'
$script:chkCloseOthers.AutoSize = $true
$script:chkCloseOthers.Location = New-Object System.Drawing.Point(8, 316)
$tabAccounts.Controls.Add($script:chkCloseOthers)

$lblAccountsHint = New-Object System.Windows.Forms.Label
$lblAccountsHint.Text = 'Marca las casillas de las cuentas que quieras abrir y pulsa "Abrir marcadas". Doble clic abre una sola cuenta. Las cookies se guardan cifradas con tu usuario de Windows.'
$lblAccountsHint.ForeColor = [System.Drawing.Color]::DimGray
$lblAccountsHint.Location = New-Object System.Drawing.Point(8, 342)
$lblAccountsHint.Size = New-Object System.Drawing.Size(600, 40)
$tabAccounts.Controls.Add($lblAccountsHint)

# ------------------------------------------------ pestaña multi-instancia

$tabMulti = New-Object System.Windows.Forms.TabPage
$tabMulti.Text = 'Multi-instancia'
$tabMulti.Padding = New-Object System.Windows.Forms.Padding(8)
$script:tabs.TabPages.Add($tabMulti)

$lblNum = New-Object System.Windows.Forms.Label
$lblNum.Text = 'Clientes:'
$lblNum.AutoSize = $true
$lblNum.Location = New-Object System.Drawing.Point(20, 24)
$tabMulti.Controls.Add($lblNum)

$script:numClients = New-Object System.Windows.Forms.NumericUpDown
$script:numClients.Location = New-Object System.Drawing.Point(92, 21)
$script:numClients.Size = New-Object System.Drawing.Size(70, 25)
$script:numClients.Minimum = 1
$script:numClients.Maximum = 10
$script:numClients.Value = 2
$tabMulti.Controls.Add($script:numClients)

$lblPlace = New-Object System.Windows.Forms.Label
$lblPlace.Text = 'Enlace o ID (opcional):'
$lblPlace.AutoSize = $true
$lblPlace.Location = New-Object System.Drawing.Point(20, 62)
$tabMulti.Controls.Add($lblPlace)

$script:txtPlace = New-Object System.Windows.Forms.TextBox
$script:txtPlace.Location = New-Object System.Drawing.Point(180, 59)
$script:txtPlace.Size = New-Object System.Drawing.Size(420, 25)
$tabMulti.Controls.Add($script:txtPlace)

$script:chkMutex = New-Object System.Windows.Forms.CheckBox
$script:chkMutex.Text = 'Cerrar el bloqueo de instancia única antes de cada cliente'
$script:chkMutex.Checked = $true
$script:chkMutex.AutoSize = $true
$script:chkMutex.Location = New-Object System.Drawing.Point(18, 98)
$tabMulti.Controls.Add($script:chkMutex)

$script:btnMultiOpen = New-Object System.Windows.Forms.Button
$script:btnMultiOpen.Text = 'Abrir clientes'
$script:btnMultiOpen.Font = New-Object System.Drawing.Font('Segoe UI', 9, [System.Drawing.FontStyle]::Bold)
$script:btnMultiOpen.Location = New-Object System.Drawing.Point(18, 134)
$script:btnMultiOpen.Size = New-Object System.Drawing.Size(170, 38)
$tabMulti.Controls.Add($script:btnMultiOpen)

$script:btnKillMutex = New-Object System.Windows.Forms.Button
$script:btnKillMutex.Text = 'Cerrar bloqueo'
$script:btnKillMutex.Location = New-Object System.Drawing.Point(200, 134)
$script:btnKillMutex.Size = New-Object System.Drawing.Size(150, 38)
$tabMulti.Controls.Add($script:btnKillMutex)

$lblMultiHint = New-Object System.Windows.Forms.Label
$lblMultiHint.Text = 'Abre varias ventanas sin cuenta guardada; inicia sesión a mano en cada una. El enlace o ID de experiencia solo se usa si escribes algo.'
$lblMultiHint.ForeColor = [System.Drawing.Color]::DimGray
$lblMultiHint.Location = New-Object System.Drawing.Point(20, 190)
$lblMultiHint.Size = New-Object System.Drawing.Size(570, 60)
$tabMulti.Controls.Add($lblMultiHint)

# --------------------------------------------------------------- registro

$script:log = New-Object System.Windows.Forms.TextBox
$script:log.Multiline = $true
$script:log.ReadOnly = $true
$script:log.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
$script:log.BackColor = [System.Drawing.Color]::White
$script:log.Font = New-Object System.Drawing.Font('Consolas', 8.25)
$script:log.Location = New-Object System.Drawing.Point(14, 510)
$script:log.Size = New-Object System.Drawing.Size(632, 86)
$script:form.Controls.Add($script:log)

$script:lblStatus = New-Object System.Windows.Forms.Label
$script:lblStatus.Text = 'Roblox abierto: 0 procesos'
$script:lblStatus.ForeColor = [System.Drawing.Color]::DimGray
$script:lblStatus.AutoSize = $true
$script:lblStatus.Location = New-Object System.Drawing.Point(16, 604)
$script:form.Controls.Add($script:lblStatus)

# ------------------------------------------------------ funciones de la UI

function Get-CheckedAccounts {
    $result = @()
    if (-not $script:listAccounts) { return @() }
    foreach ($item in $script:listAccounts.CheckedItems) {
        $id = [string]$item.Tag
        $account = $script:Accounts | Where-Object { [string]$_.Id -eq $id } | Select-Object -First 1
        if ($account) { $result += $account }
    }
    return $result
}

function Update-Status {
    $count = Get-RobloxCount
    $accounts = @($script:Accounts).Count
    $checked = @(Get-CheckedAccounts).Count
    $script:lblStatus.Text = ('Roblox abierto: {0} proceso(s)   |   Cuentas guardadas: {1}   |   Marcadas: {2}' -f $count, $accounts, $checked)
}

function Format-LastUsed {
    param([string]$Value)
    if (-not $Value) { return 'Nunca' }
    try { return ([datetime]$Value).ToString('dd/MM/yyyy HH:mm') }
    catch { return 'Nunca' }
}

function Update-AccountButtons {
    $hasSelection = $script:listAccounts.SelectedItems.Count -gt 0
    $hasChecked = @(Get-CheckedAccounts).Count -gt 0
    $enabled = -not $script:busy
    $script:btnAddAccount.Enabled = $enabled
    $script:btnOpenAccount.Enabled = $enabled -and $hasSelection
    $script:btnOpenChecked.Enabled = $enabled -and $hasChecked
    $script:btnEditAccount.Enabled = $enabled -and $hasSelection
    $script:btnDeleteAccount.Enabled = $enabled -and $hasSelection
    $script:btnHelp.Enabled = $enabled
}

function Set-UiBusy {
    param([bool]$Busy)
    $script:busy = $Busy
    $script:form.UseWaitCursor = $Busy
    $script:tabs.Enabled = -not $Busy
    $script:btnExit.Enabled = -not $Busy
    $script:btnMultiOpen.Enabled = -not $Busy
    $script:btnKillMutex.Enabled = -not $Busy
    Update-AccountButtons
    [System.Windows.Forms.Application]::DoEvents()
}

function Refresh-AccountList {
    if (-not $script:listAccounts) { return }

    $selectedId = $null
    if ($script:listAccounts.SelectedItems.Count -gt 0) {
        $selectedId = [string]$script:listAccounts.SelectedItems[0].Tag
    }
    $checkedIds = @{}
    foreach ($existingItem in $script:listAccounts.Items) {
        if ($existingItem.Checked) { $checkedIds[[string]$existingItem.Tag] = $true }
    }

    $script:listAccounts.BeginUpdate()
    try {
        $script:listAccounts.Items.Clear()
        $sorted = @($script:Accounts | Sort-Object `
            @{ Expression = { try { if ($_.LastUsed) { [datetime]::Parse($_.LastUsed) } else { [datetime]::MinValue } } catch { [datetime]::MinValue } }; Descending = $true }, `
            @{ Expression = { $_.Username } })

        foreach ($account in $sorted) {
            $username = if ($account.Username) { $account.Username } else { '(sin usuario)' }
            $item = New-Object System.Windows.Forms.ListViewItem([string]$username)
            [void]$item.SubItems.Add([string]$account.DisplayName)
            if ($account.Place) { [void]$item.SubItems.Add([string]$account.Place) }
            else { [void]$item.SubItems.Add('App Roblox') }
            [void]$item.SubItems.Add((Format-LastUsed $account.LastUsed))
            $item.Tag = [string]$account.Id
            if ($checkedIds.ContainsKey([string]$account.Id)) { $item.Checked = $true }
            [void]$script:listAccounts.Items.Add($item)
        }

        if ($selectedId) {
            foreach ($item in $script:listAccounts.Items) {
                if ([string]$item.Tag -eq $selectedId) {
                    $item.Selected = $true
                    $item.Focused = $true
                    break
                }
            }
        }
    }
    finally {
        $script:listAccounts.EndUpdate()
    }

    Update-AccountButtons
    Update-Status
}

function Show-Message {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [string]$Title = 'Roblox Multi-Instancia',
        [System.Windows.Forms.MessageBoxButtons]$Buttons = [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]$Icon = [System.Windows.Forms.MessageBoxIcon]::Information,
        [System.Windows.Forms.IWin32Window]$Owner = $script:form
    )
    return [System.Windows.Forms.MessageBox]::Show($Owner, $Text, $Title, $Buttons, $Icon)
}

function Show-AccountHelp {
    $text = @'
Cómo añadir una cuenta

1. En tu navegador, inicia sesión en https://www.roblox.com con la cuenta que quieras guardar.
2. Instala una extensión para ver cookies, por ejemplo "Cookie-Editor" (Chrome, Edge o Firefox).
3. Estando en roblox.com, abre la extensión y busca la cookie llamada .ROBLOSECURITY.
4. Copia su valor completo (empieza por _|WARNING... o por una cadena larga) y pégalo en el campo Cookie.
5. Pulsa Guardar. La app comprobará la cookie y mostrará tu usuario.

Importante:
- La cookie es como una contraseña: quien la tenga puede entrar en tu cuenta. No la compartas con nadie.
- Se guarda cifrada con tu usuario de Windows; en otro PC u otro usuario no se puede descifrar.
- Si cambias la contraseña o cierras la sesión en roblox.com, la cookie caduca y tendrás que volver a añadirla.
- Usa solo cuentas propias.
'@
    Show-Message -Text $text -Title 'Cómo añadir una cuenta' | Out-Null
}

# ====================================================== ACCIONES ===========

function Show-AccountDialog {
    param([object]$Existing)

    $isEdit = $null -ne $Existing

    $dlg = New-Object System.Windows.Forms.Form
    if ($isEdit) { $dlg.Text = 'Editar cuenta' } else { $dlg.Text = 'Añadir cuenta' }
    $dlg.ClientSize = New-Object System.Drawing.Size(540, 352)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.ShowInTaskbar = $false
    $dlg.Font = New-Object System.Drawing.Font('Segoe UI', 9)

    $lblAlias = New-Object System.Windows.Forms.Label
    $lblAlias.Text = 'Nombre para la lista (opcional):'
    $lblAlias.AutoSize = $true
    $lblAlias.Location = New-Object System.Drawing.Point(15, 12)
    $dlg.Controls.Add($lblAlias)

    $txtAlias = New-Object System.Windows.Forms.TextBox
    $txtAlias.Location = New-Object System.Drawing.Point(15, 31)
    $txtAlias.Size = New-Object System.Drawing.Size(300, 25)
    if ($isEdit) { $txtAlias.Text = [string]$Existing.DisplayName }
    $dlg.Controls.Add($txtAlias)

    $lblCookie = New-Object System.Windows.Forms.Label
    if ($isEdit) { $lblCookie.Text = 'Cookie .ROBLOSECURITY (vacío = conservar la actual):' }
    else { $lblCookie.Text = 'Cookie .ROBLOSECURITY:' }
    $lblCookie.AutoSize = $true
    $lblCookie.Location = New-Object System.Drawing.Point(15, 66)
    $dlg.Controls.Add($lblCookie)

    $txtCookie = New-Object System.Windows.Forms.TextBox
    $txtCookie.Location = New-Object System.Drawing.Point(15, 85)
    $txtCookie.Size = New-Object System.Drawing.Size(510, 25)
    $txtCookie.UseSystemPasswordChar = $true
    $dlg.Controls.Add($txtCookie)

    $btnSite = New-Object System.Windows.Forms.Button
    $btnSite.Text = 'Abrir roblox.com'
    $btnSite.Location = New-Object System.Drawing.Point(15, 118)
    $btnSite.Size = New-Object System.Drawing.Size(110, 25)
    $dlg.Controls.Add($btnSite)

    $btnPaste = New-Object System.Windows.Forms.Button
    $btnPaste.Text = 'Pegar'
    $btnPaste.Location = New-Object System.Drawing.Point(133, 118)
    $btnPaste.Size = New-Object System.Drawing.Size(75, 25)
    $dlg.Controls.Add($btnPaste)

    $chkShow = New-Object System.Windows.Forms.CheckBox
    $chkShow.Text = 'Mostrar cookie'
    $chkShow.AutoSize = $true
    $chkShow.Location = New-Object System.Drawing.Point(220, 122)
    $dlg.Controls.Add($chkShow)

    $lblCookieInfo = New-Object System.Windows.Forms.Label
    $lblCookieInfo.Text = 'Inicia sesión en roblox.com y copia la cookie con una extensión como Cookie-Editor. No compartas esa cookie.'
    $lblCookieInfo.ForeColor = [System.Drawing.Color]::DimGray
    $lblCookieInfo.Location = New-Object System.Drawing.Point(15, 150)
    $lblCookieInfo.Size = New-Object System.Drawing.Size(510, 34)
    $dlg.Controls.Add($lblCookieInfo)

    $lblPlace = New-Object System.Windows.Forms.Label
    $lblPlace.Text = 'Experiencia (opcional, ID o enlace):'
    $lblPlace.AutoSize = $true
    $lblPlace.Location = New-Object System.Drawing.Point(15, 190)
    $dlg.Controls.Add($lblPlace)

    $txtPlace = New-Object System.Windows.Forms.TextBox
    $txtPlace.Location = New-Object System.Drawing.Point(15, 209)
    $txtPlace.Size = New-Object System.Drawing.Size(300, 25)
    if ($isEdit) { $txtPlace.Text = [string]$Existing.Place }
    $dlg.Controls.Add($txtPlace)

    $lblPlaceHint = New-Object System.Windows.Forms.Label
    $lblPlaceHint.Text = 'Vacío = abrir la app de Roblox.'
    $lblPlaceHint.ForeColor = [System.Drawing.Color]::DimGray
    $lblPlaceHint.AutoSize = $true
    $lblPlaceHint.Location = New-Object System.Drawing.Point(325, 213)
    $dlg.Controls.Add($lblPlaceHint)

    $lblStatus = New-Object System.Windows.Forms.Label
    $lblStatus.Text = ''
    $lblStatus.ForeColor = [System.Drawing.Color]::DimGray
    $lblStatus.Location = New-Object System.Drawing.Point(15, 244)
    $lblStatus.Size = New-Object System.Drawing.Size(510, 40)
    $dlg.Controls.Add($lblStatus)

    $btnSave = New-Object System.Windows.Forms.Button
    $btnSave.Text = 'Guardar'
    $btnSave.Location = New-Object System.Drawing.Point(320, 302)
    $btnSave.Size = New-Object System.Drawing.Size(100, 32)
    $dlg.Controls.Add($btnSave)

    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = 'Cancelar'
    $btnCancel.Location = New-Object System.Drawing.Point(430, 302)
    $btnCancel.Size = New-Object System.Drawing.Size(95, 32)
    $btnCancel.DialogResult = [System.Windows.Forms.DialogResult]::Cancel
    $dlg.Controls.Add($btnCancel)
    $dlg.CancelButton = $btnCancel

    $btnSite.Add_Click({
        try { Start-Process 'https://www.roblox.com/login' | Out-Null } catch { }
    })

    $btnPaste.Add_Click({
        try {
            if ([System.Windows.Forms.Clipboard]::ContainsText()) {
                $txtCookie.Text = [System.Windows.Forms.Clipboard]::GetText().Trim()
                $txtCookie.SelectionStart = 0
                $txtCookie.ScrollToCaret()
            }
        }
        catch { }
    }.GetNewClosure())

    $chkShow.Add_CheckedChanged({
        $txtCookie.UseSystemPasswordChar = -not $chkShow.Checked
    }.GetNewClosure())

    $btnSave.Add_Click({
        $btnSave.Enabled = $false
        try {
            $alias = $txtAlias.Text.Trim()
            $newCookie = Normalize-Cookie $txtCookie.Text
            $placeText = $txtPlace.Text.Trim()
            $placeId = ''

            if ($placeText) {
                $placeId = Get-PlaceIdFromText $placeText
                if (-not $placeId) {
                    $lblStatus.Text = ''
                    Show-Message -Text 'No reconozco esa experiencia. Escribe el ID (por ejemplo 1818) o el enlace del juego.' -Title 'Experiencia no válida' -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning) -Owner $dlg | Out-Null
                    return
                }
            }

            if (-not $isEdit -and -not $newCookie) {
                $lblStatus.Text = 'Pega la cookie .ROBLOSECURITY de la cuenta.'
                return
            }

            $username = ''
            $displayName = ''
            $userId = 0
            $cookieProtected = ''

            if ($newCookie) {
                $lblStatus.Text = 'Comprobando la cookie con Roblox...'
                $dlg.Refresh()
                [System.Windows.Forms.Application]::DoEvents()

                $user = $null
                try {
                    $user = Get-RobloxUserInfo -Cookie $newCookie
                }
                catch {
                    $lblStatus.Text = ''
                    $answer = Show-Message -Text ("No se pudo validar la cookie:`r`n`r`n" + $_.Exception.Message + "`r`n`r`n¿Guardarla de todos modos?") -Title 'Cookie no validada' -Buttons ([System.Windows.Forms.MessageBoxButtons]::YesNo) -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning) -Owner $dlg
                    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
                }

                if ($user) {
                    $username = $user.Name
                    $userId = [long]$user.Id
                    if ($alias) { $displayName = $alias }
                    elseif ($user.DisplayName) { $displayName = $user.DisplayName }
                    else { $displayName = $user.Name }
                }
                elseif ($isEdit) {
                    $username = [string]$Existing.Username
                    $userId = [long]$Existing.UserId
                    if ($alias) { $displayName = $alias }
                    elseif ($Existing.DisplayName) { $displayName = [string]$Existing.DisplayName }
                    else { $displayName = [string]$Existing.Username }
                }
                elseif ($alias) {
                    $username = $alias
                    $displayName = $alias
                }

                $cookieProtected = Protect-Cookie $newCookie
            }
            elseif ($isEdit) {
                $username = [string]$Existing.Username
                $userId = [long]$Existing.UserId
                if ($alias) { $displayName = $alias }
                elseif ($Existing.DisplayName) { $displayName = [string]$Existing.DisplayName }
                else { $displayName = [string]$Existing.Username }
                $cookieProtected = [string]$Existing.CookieProtected
            }

            if (-not $username -and $alias) { $username = $alias }
            if (-not $username) { $username = 'Cuenta' }
            if (-not $displayName) { $displayName = $username }

            if ($isEdit) {
                $id = [string]$Existing.Id
                $added = [string]$Existing.Added
                $lastUsed = [string]$Existing.LastUsed
            }
            else {
                $id = [guid]::NewGuid().ToString('N')
                $added = (Get-Date).ToString('o')
                $lastUsed = ''
            }

            $dlg.Tag = [pscustomobject]@{
                Id              = $id
                Username        = $username
                DisplayName     = $displayName
                UserId          = $userId
                CookieProtected = $cookieProtected
                Place           = $placeId
                Added           = $added
                LastUsed        = $lastUsed
            }

            $dlg.DialogResult = [System.Windows.Forms.DialogResult]::OK
            $dlg.Close()
        }
        catch {
            $lblStatus.Text = ''
            Show-Message -Text ('Error: ' + $_.Exception.Message) -Title 'Cuenta' -Icon ([System.Windows.Forms.MessageBoxIcon]::Error) -Owner $dlg | Out-Null
        }
        finally {
            if ($dlg -and -not $dlg.IsDisposed) { $btnSave.Enabled = $true }
        }
    }.GetNewClosure())

    $result = $dlg.ShowDialog($script:form)
    $accountResult = $dlg.Tag
    $dlg.Dispose()

    if ($result -eq [System.Windows.Forms.DialogResult]::OK -and $accountResult) {
        return $accountResult
    }
    return $null
}

function Save-AccountResult {
    param([object]$Result)
    if ($null -eq $Result) { return }

    $existing = $script:Accounts | Where-Object { [string]$_.Id -eq [string]$Result.Id } | Select-Object -First 1

    if (-not $existing) {
        $existing = $script:Accounts | Where-Object {
            ($Result.UserId -gt 0 -and [long]$_.UserId -eq [long]$Result.UserId) -or
            (($Result.UserId -le 0 -or [long]$_.UserId -le 0) -and $Result.Username -and $_.Username -ieq $Result.Username)
        } | Select-Object -First 1
    }

    if ($existing) {
        $existing.Username = $Result.Username
        $existing.DisplayName = $Result.DisplayName
        $existing.UserId = $Result.UserId
        $existing.CookieProtected = $Result.CookieProtected
        $existing.Place = $Result.Place
        Write-Log ('Cuenta actualizada: ' + $Result.Username)
    }
    else {
        $script:Accounts += $Result
        Write-Log ('Cuenta añadida: ' + $Result.Username)
    }

    Save-Store
    Refresh-AccountList
}

function Get-SelectedAccount {
    if ($script:listAccounts.SelectedItems.Count -eq 0) { return $null }
    $id = [string]$script:listAccounts.SelectedItems[0].Tag
    return ($script:Accounts | Where-Object { [string]$_.Id -eq $id } | Select-Object -First 1)
}

$script:btnAddAccount.Add_Click({
    if ($script:busy) { return }
    try {
        $result = Show-AccountDialog -Existing $null
        if ($result) { Save-AccountResult -Result $result }
    }
    catch {
        Write-Log ('Error al añadir la cuenta: ' + $_.Exception.Message)
        Show-Message -Text ('No se pudo añadir la cuenta: ' + $_.Exception.Message) -Title 'Cuenta' -Icon ([System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
})

$script:btnEditAccount.Add_Click({
    if ($script:busy) { return }
    $selected = Get-SelectedAccount
    if (-not $selected) { return }
    try {
        $result = Show-AccountDialog -Existing $selected
        if ($result) { Save-AccountResult -Result $result }
    }
    catch {
        Write-Log ('Error al editar la cuenta: ' + $_.Exception.Message)
        Show-Message -Text ('No se pudo editar la cuenta: ' + $_.Exception.Message) -Title 'Cuenta' -Icon ([System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
})

$script:btnDeleteAccount.Add_Click({
    if ($script:busy) { return }
    $selected = Get-SelectedAccount
    if (-not $selected) { return }
    $answer = Show-Message -Text ('¿Eliminar la cuenta "' + $selected.Username + '" de la lista? La cookie se borrará de este PC.') -Title 'Eliminar cuenta' -Buttons ([System.Windows.Forms.MessageBoxButtons]::YesNo) -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning)
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $script:Accounts = @($script:Accounts | Where-Object { [string]$_.Id -ne [string]$selected.Id })
    Save-Store
    Refresh-AccountList
    Write-Log ('Cuenta eliminada: ' + $selected.Username)
})

$script:btnHelp.Add_Click({ Show-AccountHelp })

# ================================================= APERTURA ===============

function Open-RobloxAccount {
    param([object]$Account)
    if ($script:busy -or $null -eq $Account) { return }

    Set-UiBusy $true
    try {
        $cookie = ''
        try {
            $cookie = Unprotect-Cookie ([string]$Account.CookieProtected)
        }
        catch {
            throw 'No se pudo descifrar la cookie guardada. Edita la cuenta y vuelve a pegar la cookie.'
        }
        if (-not $cookie) {
            throw 'Esta cuenta no tiene una cookie guardada. Edita la cuenta y añádela.'
        }

        $exe = Get-RobloxExe
        if (-not $exe) {
            Write-Log 'Aviso: no encontré RobloxPlayerBeta.exe; se usará el protocolo de Roblox.'
        }

        $placeId = ''
        if ($Account.Place) {
            $placeId = Get-PlaceIdFromText ([string]$Account.Place)
            if (-not $placeId) {
                throw 'La experiencia guardada no es válida. Edita la cuenta y corrígela.'
            }
        }

        Write-Log ('Obteniendo ticket para {0}...' -f $Account.Username)
        $ticket = Get-RobloxAuthTicket -Cookie $cookie

        if ($script:chkCloseOthers.Checked) {
            Write-Log 'Cerrando los clientes de Roblox abiertos...'
            $closed = Close-AllRobloxClients
            if ($closed -gt 0) { Write-Log ('  -> cerrados {0} proceso(s).' -f $closed) }
            else { Write-Log '  -> no había clientes abiertos.' }
        }
        else {
            $handles = Close-SingletonMutex
            if ($handles -gt 0) { Write-Log ('Bloqueo de instancia liberado ({0} handle(s)).' -f $handles) }
        }

        $uri = New-RobloxLaunchUri -Ticket $ticket -PlaceId $placeId
        $beforePids = @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })

        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = $uri
        $startInfo.UseShellExecute = $true
        [void][System.Diagnostics.Process]::Start($startInfo)

        if ($placeId) {
            Write-Log ('Lanzado cliente para {0} en la experiencia {1}.' -f $Account.Username, $placeId)
        }
        else {
            Write-Log ('Lanzado cliente para {0} (app de Roblox).' -f $Account.Username)
        }
        Write-Log 'Esperando a que arranque el cliente...'

        $deadline = (Get-Date).AddSeconds(25)
        $newProcess = $false
        while ((Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 500
            [System.Windows.Forms.Application]::DoEvents()
            $new = @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue | Where-Object { $beforePids -notcontains $_.Id })
            if ($new.Count -gt 0) { $newProcess = $true; break }
        }

        if ($newProcess) { Write-Log 'Cliente iniciado.' }
        else { Write-Log 'No detecté el proceso, pero el lanzamiento se envió. Revisa las ventanas de Roblox.' }

        $Account.LastUsed = (Get-Date).ToString('o')
        Save-Store
        Refresh-AccountList
    }
    catch {
        Write-Log ('Error al abrir la cuenta: ' + $_.Exception.Message)
        Show-Message -Text $_.Exception.Message -Title 'No se pudo abrir la cuenta' -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
    finally {
        Set-UiBusy $false
        Update-Status
    }
}

function Open-RobloxAccounts {
    param([object[]]$AccountsToOpen)

    $list = @($AccountsToOpen)
    if ($script:busy -or $list.Count -eq 0) { return }

    Set-UiBusy $true
    try {
        $prepared = @()
        foreach ($account in $list) {
            $cookie = ''
            try {
                $cookie = Unprotect-Cookie ([string]$account.CookieProtected)
            }
            catch {
                throw ('No se pudo descifrar la cookie de {0}. Edita esa cuenta y vuelve a pegar la cookie.' -f $account.Username)
            }
            if (-not $cookie) {
                throw ('La cuenta {0} no tiene una cookie guardada.' -f $account.Username)
            }

            $placeId = ''
            if ($account.Place) {
                $placeId = Get-PlaceIdFromText ([string]$account.Place)
                if (-not $placeId) {
                    throw ('La experiencia guardada de {0} no es válida. Edita esa cuenta y corrígela.' -f $account.Username)
                }
            }

            $prepared += [pscustomobject]@{
                Account = $account
                Cookie  = $cookie
                PlaceId = $placeId
            }
        }

        if ($script:chkCloseOthers.Checked) {
            Write-Log 'Cerrando los clientes de Roblox abiertos...'
            $closed = Close-AllRobloxClients
            if ($closed -gt 0) { Write-Log ('  -> cerrados {0} proceso(s).' -f $closed) }
            else { Write-Log '  -> no había clientes abiertos.' }
        }

        $launched = 0
        $errors = @()
        $index = 0
        foreach ($item in $prepared) {
            $index++
            try {
                Write-Log ('Obteniendo ticket para {0}...' -f $item.Account.Username)
                $ticket = Get-RobloxAuthTicket -Cookie $item.Cookie
                $uri = New-RobloxLaunchUri -Ticket $ticket -PlaceId $item.PlaceId

                # Libera los bloqueos de los clientes que ya estuvieran abiertos.
                $handles = Close-SingletonMutex
                if ($handles -gt 0) { Write-Log ('Bloqueo de instancia liberado ({0} handle(s)).' -f $handles) }

                $beforePids = @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
                $startInfo = New-Object System.Diagnostics.ProcessStartInfo
                $startInfo.FileName = $uri
                $startInfo.UseShellExecute = $true
                [void][System.Diagnostics.Process]::Start($startInfo)

                Write-Log ('Lanzado cliente para {0}...' -f $item.Account.Username)
                $deadline = (Get-Date).AddSeconds(20)
                $newProcess = $false
                while ((Get-Date) -lt $deadline) {
                    Start-Sleep -Milliseconds 500
                    [System.Windows.Forms.Application]::DoEvents()
                    $new = @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue | Where-Object { $beforePids -notcontains $_.Id })
                    if ($new.Count -gt 0) { $newProcess = $true; break }
                }
                if ($newProcess) { Write-Log '  -> cliente iniciado.' }
                else { Write-Log '  -> no detecté el proceso; revisa las ventanas de Roblox.' }

                # Deja lista la instancia para la siguiente cuenta. Solo hace
                # falta cuando quedan más cuentas por abrir en este lote.
                if ($index -lt $prepared.Count) {
                    $released = Wait-SingletonRelease -TimeoutSeconds 10
                    if ($released -gt 0) { Write-Log ('Bloqueo de instancia liberado ({0} handle(s)).' -f $released) }
                }

                $item.Account.LastUsed = (Get-Date).ToString('o')
                $launched++
            }
            catch {
                $errors += ('{0}: {1}' -f $item.Account.Username, $_.Exception.Message)
                Write-Log ('Error con {0}: {1}' -f $item.Account.Username, $_.Exception.Message)
            }
        }

        Save-Store
        Refresh-AccountList
        Write-Log ('Listo: {0} cuenta(s) abierta(s).' -f $launched)

        if ($errors.Count -gt 0) {
            $detail = ("Se abrieron {0} de {1} cuentas.`r`n`r`nNo se pudieron abrir:`r`n{2}" -f $launched, $prepared.Count, ($errors -join "`r`n"))
            Show-Message -Text $detail -Title 'Algunas cuentas no se abrieron' -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
    }
    catch {
        Write-Log ('Error al abrir las cuentas marcadas: ' + $_.Exception.Message)
        Show-Message -Text $_.Exception.Message -Title 'No se pudieron abrir las cuentas' -Icon ([System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
    }
    finally {
        Set-UiBusy $false
        Update-Status
    }
}

function Open-SelectedAccount {
    if ($script:busy) { return }
    $selected = Get-SelectedAccount
    if ($selected) { Open-RobloxAccount -Account $selected }
}

function Open-CheckedAccounts {
    if ($script:busy) { return }
    $checked = @(Get-CheckedAccounts)
    if ($checked.Count -eq 0) {
        Write-Log 'Marca al menos una cuenta con su casilla para abrirla.'
        return
    }
    Open-RobloxAccounts -AccountsToOpen $checked
}

$script:btnOpenAccount.Add_Click({ Open-SelectedAccount })
$script:btnOpenChecked.Add_Click({ Open-CheckedAccounts })
$script:listAccounts.Add_DoubleClick({ Open-SelectedAccount })
$script:listAccounts.Add_SelectedIndexChanged({ Update-AccountButtons })
$script:listAccounts.Add_ItemChecked({
    Update-AccountButtons
    Update-Status
})
$script:listAccounts.Add_KeyDown({
    param($sender, $eventArgs)
    if ($eventArgs.KeyCode -eq [System.Windows.Forms.Keys]::Enter) { Open-SelectedAccount }
})

$script:chkCloseOthers.Add_CheckedChanged({
    $script:CloseOthers = [bool]$script:chkCloseOthers.Checked
    Save-Store
})

$script:btnMultiOpen.Add_Click({
    if ($script:busy) { return }
    Set-UiBusy $true
    try {
        $total = [int]$script:numClients.Value
        $place = $script:txtPlace.Text.Trim()
        $exe = Get-RobloxExe

        if (-not $place -and -not $exe) {
            Write-Log 'No encuentro RobloxPlayerBeta.exe. Abre Roblox una vez para que se instale.'
            return
        }

        $target = $null
        if ($place) {
            $placeId = Get-PlaceIdFromText $place
            if ($placeId) {
                $target = 'roblox://experiences/start?placeId=' + $placeId
            }
            elseif ($place -match '^roblox(-player)?:') {
                $target = $place
            }
            elseif ($place -match '^https?://') {
                $target = $place
            }
            else {
                Write-Log ('Enlace no reconocido, se ignorará: ' + $place)
            }
        }

        Write-Log ('Abriendo {0} cliente(s)...' -f $total)
        if ($exe) { Write-Log ('Cliente: ' + $exe) }

        for ($i = 1; $i -le $total; $i++) {
            if ($script:chkMutex.Checked) {
                $closed = Close-SingletonMutex
                if ($closed -gt 0) { Write-Log ('  -> bloqueo liberado ({0}).' -f $closed) }
            }

            $before = Get-RobloxCount
            try {
                if ($target) { Start-Process -FilePath $target | Out-Null }
                else { Start-Process -FilePath $exe -ArgumentList '--app' | Out-Null }
            }
            catch {
                Write-Log '  -> no se pudo lanzar con el enlace, abriendo la app de Roblox.'
                try { Start-Process -FilePath $exe -ArgumentList '--app' | Out-Null }
                catch {
                    Write-Log ('  -> error: ' + $_.Exception.Message)
                    continue
                }
            }

            $deadline = (Get-Date).AddSeconds(10)
            while ((Get-Date) -lt $deadline) {
                Start-Sleep -Milliseconds 400
                [System.Windows.Forms.Application]::DoEvents()
                if ((Get-RobloxCount) -gt $before) {
                    Start-Sleep -Milliseconds 1000
                    if ($script:chkMutex.Checked) {
                        $released = Wait-SingletonRelease -TimeoutSeconds 10
                        if ($released -gt 0) { Write-Log ('  -> bloqueo liberado ({0}).' -f $released) }
                    }
                    break
                }
            }

            Write-Log ('  -> instancia {0} lanzada.' -f $i)
            Update-Status
        }

        Write-Log 'Listo. Inicia sesión en cada ventana con la cuenta que quieras.'
    }
    catch {
        Write-Log ('Error: ' + $_.Exception.Message)
    }
    finally {
        Set-UiBusy $false
        Update-Status
    }
})

$script:btnKillMutex.Add_Click({
    if ($script:busy) { return }
    try {
        $closed = Close-SingletonMutex
        if ($closed -gt 0) { Write-Log ('Bloqueo cerrado ({0} handle(s)).' -f $closed) }
        else { Write-Log 'No había ningún bloqueo activo.' }
    }
    catch {
        Write-Log ('Error al cerrar el bloqueo: ' + $_.Exception.Message)
    }
    Update-Status
})

$script:btnExit.Add_Click({ $script:form.Close() })

$script:timer = New-Object System.Windows.Forms.Timer
$script:timer.Interval = 2000
$script:timer.Add_Tick({ Update-Status })
$script:timer.Start()

$script:form.Add_FormClosed({
    if ($script:timer) {
        $script:timer.Stop()
        $script:timer.Dispose()
    }
})

# --------------------------------------------------------------- arranque

Initialize-Store
$script:chkCloseOthers.Checked = [bool]$script:CloseOthers
Refresh-AccountList

$exe = Get-RobloxExe
if ($exe) { Write-Log ('Roblox detectado: ' + $exe) }
else { Write-Log 'Aviso: no encontré RobloxPlayerBeta.exe todavía.' }

if (@($script:Accounts).Count -eq 0) {
    Write-Log 'No hay cuentas guardadas. Pulsa "Añadir cuenta" para guardar la primera.'
}
else {
    Write-Log ('Cuentas guardadas: {0}.' -f @($script:Accounts).Count)
}
Write-Log 'Marca las casillas para abrir varias cuentas; doble clic abre una sola.'

[void]$script:form.ShowDialog()



