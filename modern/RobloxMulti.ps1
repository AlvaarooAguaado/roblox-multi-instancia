#requires -version 5.1
<#
    Roblox Multi-Instancia 2.1.1
    ----------------------------
    Abre varios clientes de Roblox a la vez y guarda cuentas para abrirlas
    con un clic, sin escribir la contraseña en cada ventana.

    La interfaz es una app web local (HTML/CSS/JS) que se abre en una ventana
    de Edge en modo app y habla con este servidor de PowerShell en 127.0.0.1.
    Las cookies se guardan cifradas con DPAPI y nunca llegan al navegador.

    Uso: doble clic en RobloxMulti.vbs (sin ventana de consola)
         o ejecutar: powershell -ExecutionPolicy Bypass -File RobloxMulti.ps1 -Console

    Variables de entorno útiles para pruebas:
      ROBLOXMULTI_STORE       ruta alternativa de accounts.json
      ROBLOXMULTI_PORT        puerto fijo
      ROBLOXMULTI_TOKEN       token fijo de la API
      ROBLOXMULTI_NO_BROWSER  1 = no abrir la ventana
      ROBLOXMULTI_DRY_RUN     1 = no lanzar nada de verdad

    Usa solo cuentas propias. Guardar cookies y abrir varias cuentas puede ir
    contra los términos de Roblox; úsalo bajo tu responsabilidad.
#>

param(
    [switch]$Console,
    [string]$WorkerJob = ''
)

$ErrorActionPreference = 'Stop'
$script:ConsoleMode = [bool]$Console
$script:ScriptPath = $PSCommandPath
$script:Root = Split-Path -Parent $PSCommandPath
$script:UiDir = Join-Path $script:Root 'ui'

. (Join-Path $script:Root 'engine.ps1')

if ($WorkerJob) {
    Invoke-WorkerJob -JobPath $WorkerJob
    exit 0
}

# --------------------------------------------------------------- utilidades

$script:NoBrowser = ($env:ROBLOXMULTI_NO_BROWSER -eq '1')
$script:UiLog = New-Object System.Collections.ArrayList
$script:LogSeq = 0
$script:Shutdown = $false
$script:ExplicitQuit = $false
$script:CloseAt = $null
$script:HadHeartbeat = $false
$script:LastHeartbeat = Get-Date
$script:StartedAt = Get-Date
$script:RobloxExe = $null

function Add-UiLog {
    param(
        [string]$Message,
        [ValidateSet('info', 'success', 'warn', 'error')][string]$Level = 'info'
    )
    $script:LogSeq++
    [void]$script:UiLog.Add([ordered]@{
        seq     = $script:LogSeq
        ts      = (Get-Date).ToString('HH:mm:ss')
        level   = $Level
        message = [string]$Message
    })
    while ($script:UiLog.Count -gt 400) { $script:UiLog.RemoveAt(0) }
    if ($script:ConsoleMode) {
        Write-Host ('[{0}] {1}' -f (Get-Date).ToString('HH:mm:ss'), $Message)
    }
}

function Show-Fatal {
    param([string]$Message)
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($Message, 'Roblox Multi-Instancia', 'OK', 'Error') | Out-Null
    }
    catch { }
    Write-Error $Message
    exit 1
}

function New-RandomToken {
    if ($env:ROBLOXMULTI_TOKEN) { return [string]$env:ROBLOXMULTI_TOKEN }
    $bytes = New-Object byte[] 32
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    return ([Convert]::ToBase64String($bytes)).TrimEnd('=').Replace('+', '-').Replace('/', '_')
}

# --------------------------------------------------------------- servidor

$script:Token = New-RandomToken
$script:BrowserProc = $null
$script:BrowserPid = 0

$fixedPort = 0
if ($env:ROBLOXMULTI_PORT) {
    $parsed = 0
    if ([int]::TryParse([string]$env:ROBLOXMULTI_PORT, [ref]$parsed) -and $parsed -ge 1024 -and $parsed -le 65535) {
        $fixedPort = $parsed
    }
}

$listener = $null
$port = 0
if ($fixedPort -gt 0) {
    $candidate = New-Object System.Net.HttpListener
    $candidate.Prefixes.Add(('http://127.0.0.1:{0}/' -f $fixedPort))
    try {
        $candidate.Start()
        $listener = $candidate
        $port = $fixedPort
    }
    catch {
        try { $candidate.Close() } catch { }
        Show-Fatal ('No se pudo usar el puerto {0}: {1}' -f $fixedPort, $_.Exception.Message)
    }
}
else {
    for ($attempt = 0; $attempt -lt 30 -and -not $listener; $attempt++) {
        $candidatePort = Get-Random -Minimum 49152 -Maximum 62000
        $candidate = New-Object System.Net.HttpListener
        $candidate.Prefixes.Add(('http://127.0.0.1:{0}/' -f $candidatePort))
        try {
            $candidate.Start()
            $listener = $candidate
            $port = $candidatePort
        }
        catch {
            try { $candidate.Close() } catch { }
        }
    }
}

if (-not $listener) { Show-Fatal 'No se pudo iniciar el servidor local en 127.0.0.1.' }

$script:Port = $port
$script:BaseUrl = ('http://127.0.0.1:{0}' -f $port)
$script:AppUrl = ('{0}/?token={1}' -f $script:BaseUrl, [Uri]::EscapeDataString($script:Token))

# ---------------------------------------------------------- trabajos worker

$script:WorkerProc = $null
$script:WorkerJobPath = ''
$script:WorkerProgressPath = ''
$script:WorkerLinesSeen = 0
$script:Busy = $false
$script:Operation = ''

function Read-WorkerProgress {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $reader = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
            $raw = $reader.ReadToEnd()
        }
        finally {
            $stream.Dispose()
        }
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return ($raw | ConvertFrom-Json -ErrorAction Stop)
    }
    catch {
        return $null
    }
}

function Merge-WorkerLines {
    param($Data)
    if (-not $Data -or $null -eq $Data.lines) { return }
    $lines = @($Data.lines)
    while ($script:WorkerLinesSeen -lt $lines.Count) {
        $line = $lines[$script:WorkerLinesSeen]
        $level = 'info'
        if ($line.level) { $level = [string]$line.level }
        if (@('info', 'success', 'warn', 'error') -notcontains $level) { $level = 'info' }
        $script:LogSeq++
        [void]$script:UiLog.Add([ordered]@{
            seq     = $script:LogSeq
            ts      = [string]$line.ts
            level   = $level
            message = [string]$line.message
        })
        $script:WorkerLinesSeen++
    }
    while ($script:UiLog.Count -gt 400) { $script:UiLog.RemoveAt(0) }
}

function Complete-BackgroundJob {
    param($Data, [string]$FallbackError = '')

    $status = 'error'
    if ($Data -and $Data.status) { $status = [string]$Data.status }

    if ($Data -and $Data.lastUsed) {
        $changed = $false
        foreach ($prop in $Data.lastUsed.PSObject.Properties) {
            $account = Find-AccountById -Id $prop.Name
            if ($account) {
                $account.LastUsed = [string]$prop.Value
                $changed = $true
            }
        }
        if ($changed) { Save-Store }
    }

    if ($status -eq 'done') {
        Add-UiLog 'Trabajo finalizado.' 'success'
    }
    else {
        if ($FallbackError) { Add-UiLog $FallbackError 'error' }
        elseif ($Data -and $Data.lines) { Add-UiLog 'El trabajo terminó con errores.' 'error' }
        else { Add-UiLog 'El trabajo no pudo completarse.' 'error' }
    }

    $script:Busy = $false
    $script:Operation = ''
    $script:WorkerLinesSeen = 0

    if ($script:WorkerProc -and $script:WorkerProc.HasExited) {
        try { $script:WorkerProc.Dispose() } catch { }
        $script:WorkerProc = $null
        try { Remove-Item -LiteralPath $script:WorkerJobPath -Force -ErrorAction SilentlyContinue } catch { }
        try { Remove-Item -LiteralPath $script:WorkerProgressPath -Force -ErrorAction SilentlyContinue } catch { }
        $script:WorkerJobPath = ''
        $script:WorkerProgressPath = ''
    }
}

function Update-BackgroundJob {
    if (-not $script:Busy -or -not $script:WorkerProgressPath) { return }

    $data = Read-WorkerProgress -Path $script:WorkerProgressPath
    if ($data) {
        Merge-WorkerLines -Data $data
        if ($data.status -eq 'done' -or $data.status -eq 'error') {
            Complete-BackgroundJob -Data $data
            return
        }
    }

    if ($script:WorkerProc -and $script:WorkerProc.HasExited) {
        Start-Sleep -Milliseconds 150
        $final = Read-WorkerProgress -Path $script:WorkerProgressPath
        if ($final) { Merge-WorkerLines -Data $final }
        if ($final -and ($final.status -eq 'done' -or $final.status -eq 'error')) {
            Complete-BackgroundJob -Data $final
        }
        else {
            Complete-BackgroundJob -Data $final -FallbackError 'El proceso de apertura terminó inesperadamente. Prueba otra vez.'
        }
    }
}

function Start-BackgroundJob {
    param(
        [hashtable]$Payload,
        [string]$Operation
    )

    if ($script:Busy) { throw 'Ya hay una apertura en curso. Espera a que termine.' }

    $jobsDir = Join-Path $script:StoreDir 'jobs'
    if (-not (Test-Path -LiteralPath $jobsDir)) {
        New-Item -ItemType Directory -Path $jobsDir -Force | Out-Null
    }

    $jobId = [guid]::NewGuid().ToString('N')
    $jobPath = Join-Path $jobsDir ('job-{0}.json' -f $jobId)
    $progressPath = Join-Path $jobsDir ('progress-{0}.json' -f $jobId)

    $Payload['id'] = $jobId
    $Payload['progressPath'] = $progressPath
    $json = $Payload | ConvertTo-Json -Depth 6 -Compress
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($jobPath, $json, $utf8)

    $powerShellExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $powerShellExe)) { $powerShellExe = 'powershell.exe' }
    $argLine = '-NoProfile -ExecutionPolicy Bypass -File "{0}" -WorkerJob "{1}"' -f $script:ScriptPath, $jobPath

    try {
        $proc = Start-Process -FilePath $powerShellExe -ArgumentList $argLine -WindowStyle Hidden -PassThru
    }
    catch {
        try { Remove-Item -LiteralPath $jobPath -Force -ErrorAction SilentlyContinue } catch { }
        throw ('No se pudo iniciar el proceso de apertura: ' + $_.Exception.Message)
    }

    $script:WorkerProc = $proc
    $script:WorkerJobPath = $jobPath
    $script:WorkerProgressPath = $progressPath
    $script:WorkerLinesSeen = 0
    $script:Busy = $true
    $script:Operation = $Operation
    $script:HadHeartbeat = $true
    Add-UiLog $Operation
}

# ----------------------------------------------------------- HTTP helpers

$script:Csp = "default-src 'self'; img-src 'self' data: https://*.roblox.com https://*.rbxcdn.com; style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; font-src 'self'; object-src 'none'; base-uri 'none'; form-action 'self'; frame-ancestors 'none'"

function Set-SecurityHeaders {
    param($Response)
    $Response.Headers['Cache-Control'] = 'no-store, no-cache, must-revalidate'
    $Response.Headers['Pragma'] = 'no-cache'
    $Response.Headers['X-Content-Type-Options'] = 'nosniff'
    $Response.Headers['Referrer-Policy'] = 'no-referrer'
    $Response.Headers['X-Frame-Options'] = 'DENY'
    $Response.Headers['Content-Security-Policy'] = $script:Csp
}

function Send-Bytes {
    param(
        $Context,
        [byte[]]$Bytes,
        [string]$ContentType = 'application/octet-stream',
        [int]$Status = 200
    )
    $response = $Context.Response
    $response.StatusCode = $Status
    $response.ContentType = $ContentType
    Set-SecurityHeaders -Response $response
    $response.ContentLength64 = $Bytes.Length
    try {
        $response.OutputStream.Write($Bytes, 0, $Bytes.Length)
        $response.OutputStream.Close()
    }
    catch { }
}

function Send-Json {
    param(
        $Context,
        $Data,
        [int]$Status = 200
    )
    $json = $Data | ConvertTo-Json -Depth 10 -Compress
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    Send-Bytes -Context $Context -Bytes $bytes -ContentType 'application/json; charset=utf-8' -Status $Status
}

function Send-NoContent {
    param($Context)
    $response = $Context.Response
    $response.StatusCode = 204
    Set-SecurityHeaders -Response $response
    try { $response.OutputStream.Close() } catch { }
}

function Read-JsonBody {
    param($Context)
    $reader = New-Object System.IO.StreamReader($Context.Request.InputStream, [System.Text.Encoding]::UTF8)
    try { $raw = $reader.ReadToEnd() } finally { $reader.Dispose() }
    if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
    try {
        return ($raw | ConvertFrom-Json -ErrorAction Stop)
    }
    catch {
        throw 'Los datos enviados no tienen un formato válido.'
    }
}

function Test-JsonProperty {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $false }
    return (@($Object.PSObject.Properties.Name) -contains $Name)
}

function Get-PublicAccount {
    param($Account)
    return [ordered]@{
        id          = [string]$Account.Id
        username    = [string]$Account.Username
        displayName = [string]$Account.DisplayName
        userId      = [long]$Account.UserId
        place       = [string]$Account.Place
        added       = [string]$Account.Added
        lastUsed    = [string]$Account.LastUsed
    }
}

function Get-StatePayload {
    $currentPort = $script:Port
    $count = 0
    try { $count = Get-RobloxCount } catch { $count = 0 }
    $accounts = @()
    foreach ($account in @($script:Accounts)) {
        $accounts += Get-PublicAccount -Account $account
    }
    return [ordered]@{
        app      = [ordered]@{
            name      = $script:AppName
            version   = $script:AppVersion
            dryRun    = [bool]$script:DryRun
            hasRoblox = [bool]$script:RobloxExe
            robloxExe = [string]$script:RobloxExe
        }
        runtime  = [ordered]@{
            busy        = [bool]$script:Busy
            operation   = [string]$script:Operation
            robloxCount = [int]$count
            port        = [int]$currentPort
            storeDir    = [string]$script:StoreDir
        }
        settings = [ordered]@{
            closeOthers = [bool]$script:CloseOthers
        }
        accounts = $accounts
        logs     = @($script:UiLog)
    }
}

function Test-ApiToken {
    param($Context)
    $provided = [string]$Context.Request.Headers['X-RM-Token']
    if ($provided -eq $script:Token) { return $true }
    if ($Context.Request.Url.AbsolutePath -eq '/api/close') {
        $queryToken = [string]$Context.Request.QueryString['token']
        if ($queryToken -eq $script:Token) { return $true }
    }
    return $false
}

function Send-ApiError {
    param($Context, [string]$Message, [int]$Status = 400, [string]$Code = '')
    $payload = [ordered]@{ error = $Message }
    if ($Code) { $payload['code'] = $Code }
    Send-Json -Context $Context -Data $payload -Status $Status
}

# ------------------------------------------------------------- API actions

function Invoke-AccountCreate {
    param($Context, $Body)

    $cookie = Normalize-Cookie ([string]$Body.cookie)
    $alias = ''
    if (Test-JsonProperty $Body 'alias') { $alias = ([string]$Body.alias).Trim() }
    $placeText = ''
    if (Test-JsonProperty $Body 'place') { $placeText = ([string]$Body.place).Trim() }
    $force = $false
    if (Test-JsonProperty $Body 'force') { $force = [bool]$Body.force }

    if (-not $cookie) {
        Send-ApiError -Context $Context -Message 'Pega la cookie .ROBLOSECURITY de la cuenta.' -Code 'cookie_required'
        return
    }

    $placeId = ''
    if ($placeText) {
        $placeId = Get-PlaceIdFromText $placeText
        if (-not $placeId) {
            Send-ApiError -Context $Context -Message 'No reconozco esa experiencia. Escribe el ID (por ejemplo 1818) o el enlace del juego.' -Code 'place_invalid'
            return
        }
    }

    $user = $null
    $validationError = ''
    try {
        $user = Get-RobloxUserInfo -Cookie $cookie
    }
    catch {
        $validationError = $_.Exception.Message
        if (-not $force) {
            $payload = [ordered]@{
                error    = $validationError
                code     = 'cookie_invalid'
                canForce = $true
            }
            Send-Json -Context $Context -Data $payload -Status 422
            return
        }
    }

    $username = ''
    $displayName = ''
    $userId = 0
    if ($user) {
        $username = [string]$user.Name
        $userId = [long]$user.Id
        if ($alias) { $displayName = $alias }
        elseif ($user.DisplayName) { $displayName = [string]$user.DisplayName }
        else { $displayName = $username }
    }
    else {
        $username = if ($alias) { $alias } else { 'Cuenta' }
        $displayName = $username
    }
    if (-not $username) { $username = 'Cuenta' }
    if (-not $displayName) { $displayName = $username }

    $existing = $null
    if ($userId -gt 0) {
        $existing = $script:Accounts | Where-Object { [long]$_.UserId -eq $userId } | Select-Object -First 1
    }
    if (-not $existing) {
        $existing = $script:Accounts | Where-Object { $_.Username -ieq $username } | Select-Object -First 1
    }

    $cookieProtected = Protect-Cookie $cookie
    if ($existing) {
        $existing.Username = $username
        $existing.DisplayName = $displayName
        $existing.UserId = $userId
        $existing.CookieProtected = $cookieProtected
        $existing.Place = $placeId
        Add-UiLog ('Cuenta actualizada: ' + $username) 'success'
        $account = $existing
    }
    else {
        $account = [pscustomobject]@{
            Id              = [guid]::NewGuid().ToString('N')
            Username        = $username
            DisplayName     = $displayName
            UserId          = $userId
            CookieProtected = $cookieProtected
            Place           = $placeId
            Added           = (Get-Date).ToString('o')
            LastUsed        = ''
        }
        $script:Accounts += $account
        Add-UiLog ('Cuenta añadida: ' + $username) 'success'
    }

    if ($validationError) { Add-UiLog ('La cookie de {0} no se pudo validar: {1}' -f $username, $validationError) 'warn' }
    Save-Store
    Send-Json -Context $Context -Data ([ordered]@{ ok = $true; account = (Get-PublicAccount -Account $account) })
}

function Invoke-AccountUpdate {
    param($Context, [string]$Id, $Body)

    $account = Find-AccountById -Id $Id
    if (-not $account) {
        Send-ApiError -Context $Context -Message 'Esa cuenta ya no existe.' -Status 404 -Code 'not_found'
        return
    }

    $alias = [string]$account.DisplayName
    if (Test-JsonProperty $Body 'alias') { $alias = ([string]$Body.alias).Trim() }
    $force = $false
    if (Test-JsonProperty $Body 'force') { $force = [bool]$Body.force }
    $placeText = [string]$account.Place
    if (Test-JsonProperty $Body 'place') { $placeText = ([string]$Body.place).Trim() }

    $placeId = ''
    if ($placeText) {
        $placeId = Get-PlaceIdFromText $placeText
        if (-not $placeId) {
            Send-ApiError -Context $Context -Message 'No reconozco esa experiencia. Escribe el ID o el enlace del juego.' -Code 'place_invalid'
            return
        }
    }

    $newCookie = ''
    if (Test-JsonProperty $Body 'cookie') { $newCookie = Normalize-Cookie ([string]$Body.cookie) }

    $validationError = ''
    if ($newCookie) {
        $user = $null
        try {
            $user = Get-RobloxUserInfo -Cookie $newCookie
        }
        catch {
            $validationError = $_.Exception.Message
            if (-not $force) {
                $payload = [ordered]@{
                    error    = $validationError
                    code     = 'cookie_invalid'
                    canForce = $true
                }
                Send-Json -Context $Context -Data $payload -Status 422
                return
            }
        }

        $account.CookieProtected = Protect-Cookie $newCookie
        if ($user) {
            $account.Username = [string]$user.Name
            $account.UserId = [long]$user.Id
            if (-not (Test-JsonProperty $Body 'alias')) {
                if ($user.DisplayName) { $alias = [string]$user.DisplayName }
                else { $alias = [string]$user.Name }
            }
        }
    }

    if (-not $alias) { $alias = [string]$account.Username }
    $account.DisplayName = $alias
    $account.Place = $placeId

    if ($validationError) { Add-UiLog ('La cookie de {0} no se pudo validar: {1}' -f $account.Username, $validationError) 'warn' }
    Add-UiLog ('Cuenta actualizada: ' + $account.Username) 'success'
    Save-Store
    Send-Json -Context $Context -Data ([ordered]@{ ok = $true; account = (Get-PublicAccount -Account $account) })
}

function Invoke-AccountDelete {
    param($Context, [string]$Id)
    $account = Find-AccountById -Id $Id
    if (-not $account) {
        Send-ApiError -Context $Context -Message 'Esa cuenta ya no existe.' -Status 404 -Code 'not_found'
        return
    }
    $name = [string]$account.Username
    $script:Accounts = @($script:Accounts | Where-Object { [string]$_.Id -ne [string]$Id })
    Save-Store
    Add-UiLog ('Cuenta eliminada: ' + $name) 'warn'
    Send-Json -Context $Context -Data ([ordered]@{ ok = $true })
}

function Invoke-OpenAccounts {
    param($Context, $Body, [string]$SingleId = '')

    $ids = @()
    if ($SingleId) {
        $ids = @($SingleId)
    }
    elseif (Test-JsonProperty $Body 'ids') {
        $ids = @($Body.ids | ForEach-Object { [string]$_ })
    }

    if ($ids.Count -eq 0) {
        Send-ApiError -Context $Context -Message 'Selecciona al menos una cuenta.' -Code 'ids_required'
        return
    }

    $names = @()
    foreach ($id in $ids) {
        $account = Find-AccountById -Id $id
        if (-not $account) {
            Send-ApiError -Context $Context -Message 'Una de las cuentas seleccionadas ya no existe.' -Status 404
            return
        }
        $names += [string]$account.Username
    }

    $closeOthers = $script:CloseOthers
    if (Test-JsonProperty $Body 'closeOthers') { $closeOthers = [bool]$Body.closeOthers }

    $label = if ($names.Count -eq 1) { 'Abriendo la cuenta ' + $names[0] + '...' } else { 'Abriendo ' + $names.Count + ' cuentas...' }
    try {
        Start-BackgroundJob -Payload @{
            mode        = 'accounts'
            ids         = $ids
            closeOthers = $closeOthers
        } -Operation $label
    }
    catch {
        Send-ApiError -Context $Context -Message $_.Exception.Message -Status 409 -Code 'busy'
        return
    }

    Send-Json -Context $Context -Data ([ordered]@{ ok = $true; message = $label })
}

function Invoke-OpenMulti {
    param($Context, $Body)

    $count = 2
    if (Test-JsonProperty $Body 'count') {
        try { $count = [int]$Body.count } catch { $count = 2 }
    }
    if ($count -lt 1) { $count = 1 }
    if ($count -gt 10) { $count = 10 }

    $placeText = ''
    if (Test-JsonProperty $Body 'place') { $placeText = ([string]$Body.place).Trim() }
    $target = ''
    if ($placeText) {
        $placeId = Get-PlaceIdFromText $placeText
        if ($placeId) {
            $target = 'roblox://experiences/start?placeId=' + $placeId
        }
        elseif ($placeText -match '^roblox(-player)?:') {
            $target = $placeText
        }
        elseif ($placeText -match '^https?://') {
            $target = $placeText
        }
        else {
            Send-ApiError -Context $Context -Message 'Ese enlace no parece una experiencia de Roblox.' -Code 'place_invalid'
            return
        }
    }

    $release = $true
    if (Test-JsonProperty $Body 'closeMutex') { $release = [bool]$Body.closeMutex }

    if (-not $target -and -not $script:RobloxExe -and -not $script:DryRun) {
        Send-ApiError -Context $Context -Message 'No encuentro RobloxPlayerBeta.exe. Abre Roblox una vez para que se instale.' -Code 'roblox_missing'
        return
    }

    try {
        Start-BackgroundJob -Payload @{
            mode        = 'multi'
            count       = $count
            placeTarget = $target
            closeMutex  = $release
        } -Operation ('Abriendo ' + $count + ' cliente(s)...')
    }
    catch {
        Send-ApiError -Context $Context -Message $_.Exception.Message -Status 409 -Code 'busy'
        return
    }

    Send-Json -Context $Context -Data ([ordered]@{ ok = $true })
}

function Invoke-SetSettings {
    param($Context, $Body)
    if (Test-JsonProperty $Body 'closeOthers') {
        $script:CloseOthers = [bool]$Body.closeOthers
        Save-Store
        Add-UiLog ('Ajuste guardado: cerrar otros clientes = {0}' -f $script:CloseOthers)
    }
    Send-Json -Context $Context -Data ([ordered]@{ ok = $true; settings = [ordered]@{ closeOthers = [bool]$script:CloseOthers } })
}

function Invoke-MutexRelease {
    param($Context)
    try {
        $closed = Close-SingletonMutex
        if ($closed -gt 0) { Add-UiLog ('Bloqueo de instancia liberado ({0} handle(s)).' -f $closed) 'success' }
        else { Add-UiLog 'No había ningún bloqueo activo.' }
        Send-Json -Context $Context -Data ([ordered]@{ ok = $true; closed = [int]$closed })
    }
    catch {
        Send-ApiError -Context $Context -Message ('No se pudo liberar el bloqueo: ' + $_.Exception.Message) -Status 500
    }
}

function Invoke-ClearLogs {
    param($Context)
    $script:UiLog.Clear()
    Add-UiLog 'Registro vaciado.'
    Send-Json -Context $Context -Data ([ordered]@{ ok = $true })
}

function Invoke-DataFolder {
    param($Context)
    try {
        if (-not (Test-Path -LiteralPath $script:StoreDir)) {
            New-Item -ItemType Directory -Path $script:StoreDir -Force | Out-Null
        }
        Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $script:StoreDir) | Out-Null
        Send-Json -Context $Context -Data ([ordered]@{ ok = $true })
    }
    catch {
        Send-ApiError -Context $Context -Message ('No se pudo abrir la carpeta: ' + $_.Exception.Message) -Status 500
    }
}

function Invoke-Quit {
    param($Context)
    Send-Json -Context $Context -Data ([ordered]@{ ok = $true })
    $script:ExplicitQuit = $true
    $script:Shutdown = $true
}

# -------------------------------------------------------------- dispatch

function Invoke-ApiRequest {
    param($Context)
    $path = $Context.Request.Url.AbsolutePath
    $method = $Context.Request.HttpMethod

    $script:HadHeartbeat = $true
    $script:LastHeartbeat = Get-Date
    $script:CloseAt = $null

    if (-not (Test-ApiToken -Context $Context)) {
        Send-ApiError -Context $Context -Message 'Sesión no válida. Abre la app desde el acceso directo.' -Status 401 -Code 'unauthorized'
        return
    }

    if ($method -eq 'GET' -and $path -eq '/api/state') {
        Send-Json -Context $Context -Data (Get-StatePayload)
        return
    }

    if ($method -eq 'POST' -and $path -eq '/api/close') {
        Send-NoContent -Context $Context
        $script:CloseAt = (Get-Date).AddSeconds(7)
        return
    }

    $body = $null
    if ($method -eq 'POST' -or $method -eq 'PUT') {
        $body = Read-JsonBody -Context $Context
    }

    if ($method -eq 'POST' -and $path -eq '/api/accounts') {
        Invoke-AccountCreate -Context $Context -Body $body
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/accounts/open') {
        Invoke-OpenAccounts -Context $Context -Body $body
        return
    }
    if ($method -eq 'POST' -and $path -match '^/api/accounts/([^/]+)/open$') {
        Invoke-OpenAccounts -Context $Context -Body $body -SingleId $Matches[1]
        return
    }
    if ($method -eq 'PUT' -and $path -match '^/api/accounts/([^/]+)$') {
        Invoke-AccountUpdate -Context $Context -Id $Matches[1] -Body $body
        return
    }
    if ($method -eq 'DELETE' -and $path -match '^/api/accounts/([^/]+)$') {
        Invoke-AccountDelete -Context $Context -Id $Matches[1]
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/multi') {
        Invoke-OpenMulti -Context $Context -Body $body
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/mutex') {
        Invoke-MutexRelease -Context $Context
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/settings') {
        Invoke-SetSettings -Context $Context -Body $body
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/logs/clear') {
        Invoke-ClearLogs -Context $Context
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/data-folder') {
        Invoke-DataFolder -Context $Context
        return
    }
    if ($method -eq 'POST' -and $path -eq '/api/quit') {
        Invoke-Quit -Context $Context
        return
    }

    Send-ApiError -Context $Context -Message 'Ruta no encontrada.' -Status 404 -Code 'not_found'
}

function Invoke-StaticRequest {
    param($Context)
    if ($Context.Request.HttpMethod -ne 'GET') {
        Send-Bytes -Context $Context -Bytes ([System.Text.Encoding]::UTF8.GetBytes('Método no permitido')) -ContentType 'text/plain; charset=utf-8' -Status 405
        return
    }

    $path = $Context.Request.Url.AbsolutePath
    if ($path -eq '/' -or $path -eq '/index.html') {
        $file = Join-Path $script:UiDir 'index.html'
        $type = 'text/html; charset=utf-8'
    }
    elseif ($path -eq '/styles.css') {
        $file = Join-Path $script:UiDir 'styles.css'
        $type = 'text/css; charset=utf-8'
    }
    elseif ($path -eq '/app.js') {
        $file = Join-Path $script:UiDir 'app.js'
        $type = 'application/javascript; charset=utf-8'
    }
    elseif ($path -eq '/favicon.svg') {
        $file = Join-Path $script:UiDir 'favicon.svg'
        $type = 'image/svg+xml'
    }
    else {
        Send-Bytes -Context $Context -Bytes ([System.Text.Encoding]::UTF8.GetBytes('No encontrado')) -ContentType 'text/plain; charset=utf-8' -Status 404
        return
    }

    if (-not (Test-Path -LiteralPath $file)) {
        Send-Bytes -Context $Context -Bytes ([System.Text.Encoding]::UTF8.GetBytes('Falta el archivo de la interfaz: ' + $file)) -ContentType 'text/plain; charset=utf-8' -Status 500
        return
    }

    try {
        $bytes = [System.IO.File]::ReadAllBytes($file)
        Send-Bytes -Context $Context -Bytes $bytes -ContentType $type
    }
    catch {
        Send-Bytes -Context $Context -Bytes ([System.Text.Encoding]::UTF8.GetBytes('No se pudo leer la interfaz.')) -ContentType 'text/plain; charset=utf-8' -Status 500
    }
}

function Invoke-Request {
    param($Context)
    try {
        $path = $Context.Request.Url.AbsolutePath
        if ($path -like '/api/*') {
            Invoke-ApiRequest -Context $Context
        }
        else {
            Invoke-StaticRequest -Context $Context
        }
    }
    catch {
        Add-UiLog ('Error interno: ' + $_.Exception.Message) 'error'
        try {
            Send-ApiError -Context $Context -Message ('Error interno: ' + $_.Exception.Message) -Status 500
        }
        catch { }
    }
    finally {
        try { $Context.Response.Close() } catch { }
    }
}

# ---------------------------------------------------------- ventana / app

function Start-AppWindow {
    if ($script:NoBrowser) {
        Add-UiLog ('Interfaz disponible en {0}' -f $script:AppUrl)
        return
    }

    $candidates = @(
        (Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\Edge\Application\msedge.exe'),
        (Join-Path $env:ProgramFiles 'Google\Chrome\Application\chrome.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'Google\Chrome\Application\chrome.exe')
    )

    $browser = $null
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate)) {
            $browser = $candidate
            break
        }
    }

    if (-not $browser) {
        try {
            Start-Process -FilePath $script:AppUrl | Out-Null
            Add-UiLog 'Abriendo la interfaz en el navegador predeterminado...'
        }
        catch {
            Add-UiLog ('No se pudo abrir el navegador. Abre esta dirección a mano: {0}' -f $script:AppUrl) 'warn'
        }
        return
    }

    $profileDir = Join-Path $script:StoreDir 'browser-profile'
    $argLine = '--app="{0}" --user-data-dir="{1}" --no-first-run --no-default-browser-check --disable-background-mode --window-size=1280,860' -f $script:AppUrl, $profileDir

    try {
        $proc = Start-Process -FilePath $browser -ArgumentList $argLine -PassThru
        $script:BrowserProc = $proc
        $script:BrowserPid = $proc.Id
        $name = [System.IO.Path]::GetFileNameWithoutExtension($browser)
        Add-UiLog ('Interfaz abierta en {0} (modo app).' -f $name) 'success'
    }
    catch {
        try {
            Start-Process -FilePath $script:AppUrl | Out-Null
            Add-UiLog 'No se pudo abrir en modo app; usando el navegador predeterminado.' 'warn'
        }
        catch {
            Add-UiLog ('Abre esta dirección en el navegador: {0}' -f $script:AppUrl) 'warn'
        }
    }
}

function Stop-AppWindow {
    if ($script:BrowserPid -gt 0) {
        try {
            $proc = Get-Process -Id $script:BrowserPid -ErrorAction SilentlyContinue
            if ($proc) { Stop-Process -Id $script:BrowserPid -Force -ErrorAction SilentlyContinue }
        }
        catch { }
    }
}

function Stop-WorkerNow {
    if ($script:WorkerProc -and -not $script:WorkerProc.HasExited) {
        try { Stop-Process -Id $script:WorkerProc.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    try { if ($script:WorkerProc) { $script:WorkerProc.Dispose() } } catch { }
    $script:WorkerProc = $null
    try { if ($script:WorkerJobPath) { Remove-Item -LiteralPath $script:WorkerJobPath -Force -ErrorAction SilentlyContinue } } catch { }
    try { if ($script:WorkerProgressPath) { Remove-Item -LiteralPath $script:WorkerProgressPath -Force -ErrorAction SilentlyContinue } } catch { }
    $script:WorkerJobPath = ''
    $script:WorkerProgressPath = ''
    $script:Busy = $false
    $script:Operation = ''
}

function Remove-OldJobs {
    $jobsDir = Join-Path $script:StoreDir 'jobs'
    if (-not (Test-Path -LiteralPath $jobsDir)) { return }
    try {
        $limit = (Get-Date).AddDays(-2)
        Get-ChildItem -LiteralPath $jobsDir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -lt $limit } |
            Remove-Item -Force -ErrorAction SilentlyContinue
    }
    catch { }
}

# ---------------------------------------------------------------- arranque

if (-not (Test-Path -LiteralPath (Join-Path $script:UiDir 'index.html'))) {
    Show-Fatal 'No encuentro la carpeta "ui". Descomprime el proyecto completo y vuelve a intentarlo.'
}

Initialize-Store
$script:RobloxExe = Get-RobloxExe
Remove-OldJobs

Add-UiLog ('Servidor local listo en {0}' -f $script:BaseUrl)
if ($script:DryRun) { Add-UiLog 'Modo de prueba activo: no se abrirán clientes reales.' 'warn' }

if ($script:RobloxExe) {
    Add-UiLog ('Roblox detectado: {0}' -f $script:RobloxExe) 'success'
}
else {
    Add-UiLog 'Aviso: todavía no encuentro RobloxPlayerBeta.exe. Abre Roblox una vez para instalarlo.' 'warn'
}

$accountTotal = @($script:Accounts).Count
if ($accountTotal -eq 0) {
    Add-UiLog 'No hay cuentas guardadas. Añade la primera con el botón "Añadir cuenta".'
}
else {
    Add-UiLog ('Cuentas guardadas: {0}.' -f $accountTotal) 'success'
}

Start-AppWindow

$script:LastExeCheck = Get-Date
$task = $listener.GetContextAsync()
$exitCode = 0

try {
    while (-not $script:Shutdown) {
        $ready = $false
        try {
            $ready = $task.Wait(250)
        }
        catch {
            $ready = $false
        }

        if ($ready) {
            $context = $null
            try { $context = $task.Result } catch { $context = $null }
            if ($context) {
                Invoke-Request -Context $context
            }
            if (-not $script:Shutdown) {
                $task = $listener.GetContextAsync()
            }
        }

        Update-BackgroundJob

        if (-not $script:RobloxExe -and ((Get-Date) - $script:LastExeCheck).TotalSeconds -gt 20) {
            $script:LastExeCheck = Get-Date
            $script:RobloxExe = Get-RobloxExe
            if ($script:RobloxExe) { Add-UiLog ('Roblox detectado: {0}' -f $script:RobloxExe) 'success' }
        }

        if ($script:HadHeartbeat) {
            if ($script:CloseAt -and (Get-Date) -gt $script:CloseAt) {
                Add-UiLog 'La ventana de la app se cerró. Deteniendo el servidor...'
                break
            }
            if (((Get-Date) - $script:LastHeartbeat).TotalSeconds -gt 300) {
                Add-UiLog 'La interfaz lleva 5 minutos sin responder. Deteniendo el servidor...' 'warn'
                break
            }
        }
        elseif (((Get-Date) - $script:StartedAt).TotalSeconds -gt 180) {
            Add-UiLog 'La interfaz no llegó a abrirse. Deteniendo el servidor...' 'warn'
            break
        }
    }
}
catch {
    Add-UiLog ('Error del servidor: ' + $_.Exception.Message) 'error'
    $exitCode = 1
}
finally {
    if ($script:Busy) { Stop-WorkerNow }
    try { $listener.Stop() } catch { }
    try { $listener.Close() } catch { }
    if ($script:ExplicitQuit) { Stop-AppWindow }
    Remove-OldJobs
    if ($script:ConsoleMode) { Write-Host 'Servidor detenido.' }
}

exit $exitCode

