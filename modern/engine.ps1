#requires -version 5.1
<#
    Motor de Roblox Multi-Instancia 2.1.1
    -------------------------------------
    Aquí viven la tienda cifrada, las llamadas a Roblox, el lanzador de
    clientes y los trabajos en segundo plano. La interfaz web nunca recibe
    las cookies: solo habla con RobloxMulti.ps1 en 127.0.0.1.
#>

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Security
Add-Type -AssemblyName System.Net.Http

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    [Net.ServicePointManager]::Expect100Continue = $false
}
catch { }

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

# ---------------------------------------------------------------- constantes

$script:AppName = 'Roblox Multi-Instancia'
$script:AppVersion = '2.1.1'
$script:DryRun = ($env:ROBLOXMULTI_DRY_RUN -eq '1')

if ($env:ROBLOXMULTI_STORE) {
    $script:StorePath = [System.IO.Path]::GetFullPath([string]$env:ROBLOXMULTI_STORE)
    $script:StoreDir = [System.IO.Path]::GetDirectoryName($script:StorePath)
}
else {
    $script:StoreDir = Join-Path ([Environment]::GetFolderPath('ApplicationData')) 'RobloxMulti'
    $script:StorePath = Join-Path $script:StoreDir 'accounts.json'
}

$script:Accounts = @()
$script:CloseOthers = $true
$script:UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'

# ------------------------------------------------------- cuentas guardadas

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
            version     = 2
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
        Write-Warning ('No se pudieron guardar las cuentas: ' + $_.Exception.Message)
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
        Write-Warning ('No se pudieron cargar las cuentas guardadas: ' + $_.Exception.Message)
        try {
            Copy-Item -LiteralPath $script:StorePath -Destination ($script:StorePath + '.bak') -Force
        }
        catch { }
        $script:Accounts = @()
    }
}

function Find-AccountById {
    param([string]$Id)
    return ($script:Accounts | Where-Object { [string]$_.Id -eq [string]$Id } | Select-Object -First 1)
}

# ------------------------------------------------------------- proceso/PC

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
    if ($script:DryRun) { return 0 }
    return [RobloxMulti.MutexKiller]::CloseSingletonHandles(@('RobloxPlayerBeta', 'RobloxPlayerLauncher'))
}

function Close-AllRobloxClients {
    $names = @('RobloxPlayerBeta', 'RobloxPlayerLauncher')
    $processes = @()
    foreach ($name in $names) {
        $processes += @(Get-Process -Name $name -ErrorAction SilentlyContinue)
    }
    if ($processes.Count -eq 0) { return 0 }
    if ($script:DryRun) { return $processes.Count }

    $total = $processes.Count
    foreach ($process in $processes) {
        try { [void]$process.CloseMainWindow() } catch { }
    }

    $deadline = (Get-Date).AddSeconds(4)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 300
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

# --------------------------------------------------------------- API Roblox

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

    if ($script:DryRun) {
        $name = 'CuentaDemo'
        if ($Cookie -match '^dry:([A-Za-z0-9_\.-]+)$') { $name = $Matches[1] }
        $id = [long]([Math]::Abs($name.ToLowerInvariant().GetHashCode()) % 900000000) + 1000
        return [pscustomobject]@{
            Name        = $name
            DisplayName = $name
            Id          = $id
        }
    }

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

    if ($script:DryRun) {
        Start-Sleep -Milliseconds 350
        return 'DRYRUN-AUTH-TICKET'
    }

    $baseHeaders = @{ Referer = 'https://www.roblox.com/'; Origin = 'https://www.roblox.com' }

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
            Referer        = 'https://www.roblox.com/'
            Origin         = 'https://www.roblox.com'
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

# --------------------------------------------------- trabajos en segundo plano

$script:WorkerProgressPath = ''
$script:WorkerLines = New-Object System.Collections.ArrayList
$script:WorkerLastUsed = @{}
$script:WorkerLaunched = 0
$script:WorkerTotal = 0

function Write-WorkerProgress {
    param([string]$Status = 'running')
    if (-not $script:WorkerProgressPath) { return }

    $payload = [ordered]@{
        status    = $Status
        updated   = (Get-Date).ToString('o')
        lines     = @($script:WorkerLines)
        lastUsed  = $script:WorkerLastUsed
        launched  = [int]$script:WorkerLaunched
        total     = [int]$script:WorkerTotal
        dryRun    = [bool]$script:DryRun
    }
    $json = $payload | ConvertTo-Json -Depth 6 -Compress
    $temp = $script:WorkerProgressPath + '.tmp'
    $utf8 = New-Object System.Text.UTF8Encoding($false)

    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        try {
            [System.IO.File]::WriteAllText($temp, $json, $utf8)
            Move-Item -LiteralPath $temp -Destination $script:WorkerProgressPath -Force
            return
        }
        catch {
            Start-Sleep -Milliseconds 60
        }
    }
    try { [System.IO.File]::WriteAllText($script:WorkerProgressPath, $json, $utf8) } catch { }
}

function Add-WorkerLine {
    param(
        [string]$Message,
        [ValidateSet('info', 'success', 'warn', 'error')][string]$Level = 'info'
    )
    [void]$script:WorkerLines.Add([ordered]@{
        ts      = (Get-Date).ToString('HH:mm:ss')
        level   = $Level
        message = [string]$Message
    })
    Write-WorkerProgress -Status 'running'
}

function Test-NewRobloxProcess {
    param(
        [int[]]$Before,
        [int]$TimeoutSeconds = 15
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        $new = @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue | Where-Object { $Before -notcontains $_.Id })
        if ($new.Count -gt 0) { return $true }
    }
    return $false
}

function Wait-SingletonRelease {
    param(
        [int]$TimeoutSeconds = 10,
        [int]$PollMilliseconds = 300,
        [int]$SettleMilliseconds = 700
    )
    # El cliente tarda en crear ROBLOX_singletonMutex/Event. Si se liberan
    # antes de que existan, la siguiente cuenta se queda bloqueada y una de
    # las dos ventanas no llega a abrirse. Esperamos a que aparezcan.
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $released = 0

    while ((Get-Date) -lt $deadline) {
        $closed = Close-SingletonMutex
        if ($closed -gt 0) {
            $released += $closed
            # Algunos clientes crean el mutex y el evento por separado.
            Start-Sleep -Milliseconds $SettleMilliseconds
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

function Invoke-WorkerAccounts {
    param($Job)

    $idList = @($Job.ids | ForEach-Object { [string]$_ })
    $prepared = @()

    foreach ($id in $idList) {
        $account = Find-AccountById -Id $id
        if (-not $account) { throw ('No encuentro la cuenta {0} en la lista.' -f $id) }
        if (-not $account.CookieProtected) { throw ('La cuenta {0} no tiene una cookie guardada.' -f $account.Username) }

        $cookie = ''
        try {
            $cookie = Unprotect-Cookie ([string]$account.CookieProtected)
        }
        catch {
            throw ('No se pudo descifrar la cookie de {0}. Edita esa cuenta y vuelve a pegar la cookie.' -f $account.Username)
        }
        if (-not $cookie) { throw ('La cuenta {0} no tiene una cookie guardada.' -f $account.Username) }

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

    $script:WorkerTotal = $prepared.Count
    $script:WorkerLaunched = 0
    Write-WorkerProgress -Status 'running'

    $closeOthers = [bool]$Job.closeOthers
    if ($closeOthers) {
        Add-WorkerLine 'Cerrando los clientes de Roblox abiertos...'
        $closed = Close-AllRobloxClients
        if ($closed -gt 0) { Add-WorkerLine ('Cerrados {0} proceso(s) de Roblox.' -f $closed) 'success' }
        else { Add-WorkerLine 'No había clientes abiertos.' }
    }

    $errors = @()
    $index = 0
    foreach ($item in $prepared) {
        $index++
        $name = [string]$item.Account.Username
        try {
            Add-WorkerLine ('Obteniendo ticket para {0}...' -f $name)
            $ticket = Get-RobloxAuthTicket -Cookie $item.Cookie

            # Libera los bloqueos de los clientes que ya estuvieran abiertos.
            $handles = Close-SingletonMutex
            if ($handles -gt 0) { Add-WorkerLine ('Bloqueo de instancia liberado ({0} handle(s)).' -f $handles) }

            if ($script:DryRun) {
                Start-Sleep -Milliseconds 500
                Add-WorkerLine ('[Simulación] Cliente lanzado para {0}.' -f $name) 'success'
            }
            else {
                $uri = New-RobloxLaunchUri -Ticket $ticket -PlaceId $item.PlaceId
                $beforePids = @(Get-Process -Name 'RobloxPlayerBeta' -ErrorAction SilentlyContinue | ForEach-Object { $_.Id })
                $startInfo = New-Object System.Diagnostics.ProcessStartInfo
                $startInfo.FileName = $uri
                $startInfo.UseShellExecute = $true
                [void][System.Diagnostics.Process]::Start($startInfo)

                if ($item.PlaceId) {
                    Add-WorkerLine ('Lanzado cliente para {0} en la experiencia {1}.' -f $name, $item.PlaceId)
                }
                else {
                    Add-WorkerLine ('Lanzado cliente para {0} (app de Roblox).' -f $name)
                }

                if (Test-NewRobloxProcess -Before $beforePids -TimeoutSeconds 15) {
                    Add-WorkerLine ('{0} ya está abierta.' -f $name) 'success'
                }
                else {
                    Add-WorkerLine ('No detecté el proceso de {0}; revisa las ventanas de Roblox.' -f $name) 'warn'
                }

                # Deja lista la instancia para la siguiente cuenta. Solo hace
                # falta cuando quedan más cuentas por abrir en este trabajo.
                if ($index -lt $prepared.Count) {
                    $released = Wait-SingletonRelease -TimeoutSeconds 10
                    if ($released -gt 0) {
                        Add-WorkerLine ('Bloqueo de instancia liberado ({0} handle(s)).' -f $released)
                    }
                }
            }

            $usedKey = [string]$item.Account.Id
            $script:WorkerLastUsed[$usedKey] = (Get-Date).ToString('o')
            $script:WorkerLaunched++
            Write-WorkerProgress -Status 'running'
        }
        catch {
            $message = $_.Exception.Message
            $errors += ('{0}: {1}' -f $name, $message)
            Add-WorkerLine ('Error con {0}: {1}' -f $name, $message) 'error'
        }
    }

    if ($errors.Count -gt 0) {
        Add-WorkerLine ('Se abrieron {0} de {1} cuentas. Revisa los errores de arriba.' -f $script:WorkerLaunched, $script:WorkerTotal) 'warn'
    }
    elseif ($script:WorkerTotal -gt 0) {
        Add-WorkerLine ('Listo: {0} cuenta(s) abierta(s).' -f $script:WorkerLaunched) 'success'
    }
    else {
        Add-WorkerLine 'No se seleccionó ninguna cuenta.' 'warn'
    }
}

function Invoke-WorkerMulti {
    param($Job)

    $count = [int]$Job.count
    if ($count -lt 1) { $count = 1 }
    if ($count -gt 10) { $count = 10 }
    $script:WorkerTotal = $count
    $script:WorkerLaunched = 0
    $target = [string]$Job.placeTarget
    $release = [bool]$Job.closeMutex
    $exe = Get-RobloxExe
    Write-WorkerProgress -Status 'running'

    if (-not $target -and -not $exe -and -not $script:DryRun) {
        throw 'No encuentro RobloxPlayerBeta.exe. Abre Roblox una vez para que se instale.'
    }

    Add-WorkerLine ('Abriendo {0} cliente(s)...' -f $count)
    if ($exe) { Add-WorkerLine ('Cliente detectado: {0}' -f $exe) }

    for ($i = 1; $i -le $count; $i++) {
        try {
            if ($release) {
                $handles = Close-SingletonMutex
                if ($handles -gt 0) { Add-WorkerLine ('Bloqueo liberado ({0} handle(s)).' -f $handles) }
            }

            if ($script:DryRun) {
                Start-Sleep -Milliseconds 500
            }
            else {
                $before = Get-RobloxCount
                try {
                    if ($target) { Start-Process -FilePath $target | Out-Null }
                    else { Start-Process -FilePath $exe -ArgumentList '--app' | Out-Null }
                }
                catch {
                    Add-WorkerLine 'No se pudo abrir con el enlace; probando la app de Roblox.' 'warn'
                    if (-not $exe) { throw }
                    Start-Process -FilePath $exe -ArgumentList '--app' | Out-Null
                }

                $deadline = (Get-Date).AddSeconds(10)
                while ((Get-Date) -lt $deadline) {
                    Start-Sleep -Milliseconds 400
                    if ((Get-RobloxCount) -gt $before) {
                        Start-Sleep -Milliseconds 1000
                        if ($release) {
                            $released = Wait-SingletonRelease -TimeoutSeconds 10
                            if ($released -gt 0) { Add-WorkerLine ('Bloqueo liberado ({0} handle(s)).' -f $released) }
                        }
                        break
                    }
                }
            }

            $script:WorkerLaunched++
            Add-WorkerLine ('Instancia {0} de {1} lanzada.' -f $i, $count) 'success'
            Write-WorkerProgress -Status 'running'
        }
        catch {
            Add-WorkerLine ('No se pudo lanzar la instancia {0}: {1}' -f $i, $_.Exception.Message) 'error'
        }
    }

    Add-WorkerLine 'Listo. Inicia sesión en cada ventana con la cuenta que quieras.' 'success'
}

function Invoke-WorkerJob {
    param([string]$JobPath)

    $job = $null
    try {
        $raw = Get-Content -LiteralPath $JobPath -Raw -ErrorAction Stop
        $job = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        return
    }

    $script:WorkerProgressPath = [string]$job.progressPath
    $script:WorkerLines = New-Object System.Collections.ArrayList
    $script:WorkerLastUsed = @{}
    $script:WorkerLaunched = 0
    $script:WorkerTotal = 0

    Initialize-Store
    $status = 'done'

    try {
        Write-WorkerProgress -Status 'running'
        switch ([string]$job.mode) {
            'accounts' { Invoke-WorkerAccounts -Job $job }
            'multi'    { Invoke-WorkerMulti -Job $job }
            default    { throw 'Trabajo desconocido.' }
        }
    }
    catch {
        $status = 'error'
        Add-WorkerLine $_.Exception.Message 'error'
    }
    finally {
        Write-WorkerProgress -Status $status
        try { Remove-Item -LiteralPath $JobPath -Force -ErrorAction SilentlyContinue } catch { }
    }
}

