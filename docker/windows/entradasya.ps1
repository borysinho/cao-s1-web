param(
    [Parameter(Mandatory)]
    [ValidateSet('Prepare', 'Up', 'Down')]
    [string]$Action,

    [ValidateRange(0, 50000)]
    [int]$PortOffset = 0
)

$ErrorActionPreference = 'Stop'
$projectDir = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$services = @('postgres', 'mailpit', 'auth', 'events', 'payments', 'tickets', 'notifications', 'orders', 'checkin', 'web')
$shutdown = @('web', 'checkin', 'orders', 'notifications', 'tickets', 'payments', 'events', 'auth', 'mailpit', 'postgres')
$databaseServices = @('auth', 'events', 'orders', 'payments', 'tickets', 'checkin')
$mounts = @{
    postgres = 'type=volume,src=eya-win-postgres-data,dst=/var/lib/postgresql/data'
    mailpit = 'type=volume,src=eya-win-mailpit-data,dst=/data'
    events = 'type=volume,src=eya-win-event-images,dst=/app/.local/event-images'
    tickets = 'type=volume,src=eya-win-tickets-pdf,dst=/app/.local/tickets-pdf'
}
$ports = @{
    postgres = 5432 + $PortOffset
    mailpit = 8025 + $PortOffset
    smtp = 1025 + $PortOffset
    auth = 3001 + $PortOffset
    events = 3002 + $PortOffset
    orders = 3003 + $PortOffset
    payments = 3004 + $PortOffset
    tickets = 3005 + $PortOffset
    notifications = 3006 + $PortOffset
    checkin = 3007 + $PortOffset
    web = 8088 + $PortOffset
}

function Invoke-Docker {
    param([string[]]$Arguments)

    & docker @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Docker devolvió $LASTEXITCODE al ejecutar: docker $($Arguments -join ' ')"
    }
}

function Write-ContainerEnv {
    param([string]$Name, [System.Collections.IDictionary]$Values)

    $lines = foreach ($key in $Values.Keys) { "$key=$($Values[$key])" }
    Set-Content -LiteralPath (Join-Path $PSScriptRoot ".env.$Name") -Value $lines -Encoding ascii
}

function Initialize-ContainerEnv {
    $settingsPath = Join-Path $PSScriptRoot '.env.settings.json'
    $databaseKeys = foreach ($name in $databaseServices) { "$($name.ToUpperInvariant())_DB_PASSWORD" }
    $keys = @('POSTGRES_PASSWORD', 'JWT_SECRET', 'EVENTS_ORDERS_TOKEN', 'PAYMENTS_ORDERS_TOKEN',
        'TICKETS_ORDERS_TOKEN', 'NOTIFICATIONS_ORDERS_TOKEN', 'TICKETS_CHECKIN_TOKEN') + $databaseKeys

    if (-not (Test-Path -LiteralPath $settingsPath)) {
        if (Test-Path -LiteralPath (Join-Path $PSScriptRoot '.env.postgres')) {
            throw 'Falta .env.settings.json. Recupera ese archivo para conservar el acceso a PostgreSQL.'
        }

        $settings = [ordered]@{}
        foreach ($key in $keys) { $settings[$key] = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N') }
        $settings | ConvertTo-Json | Set-Content -LiteralPath $settingsPath -Encoding ascii
    }

    $secrets = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
    foreach ($key in $keys) {
        if ($secrets.$key -cnotmatch '^[a-f0-9]{64}$') {
            throw "Valor incorrecto o ausente para $key en .env.settings.json."
        }
    }

    $postgres = [ordered]@{ PGPORT = $ports.postgres; POSTGRES_PASSWORD = $secrets.POSTGRES_PASSWORD }
    foreach ($key in $databaseKeys) { $postgres[$key] = $secrets.$key }
    Write-ContainerEnv postgres $postgres

    Write-ContainerEnv mailpit @{
        MP_UI_BIND_ADDR = "127.0.0.1:$($ports.mailpit)"
        MP_SMTP_BIND_ADDR = "127.0.0.1:$($ports.smtp)"
        MP_DATABASE = '/data/mailpit.db'
        MP_DISABLE_VERSION_CHECK = 'true'
    }

    $backendSettings = @{
        auth = @{ JWT_SECRET = $secrets.JWT_SECRET }
        events = @{
            JWT_SECRET = $secrets.JWT_SECRET
            EVENTS_ORDERS_TOKEN = $secrets.EVENTS_ORDERS_TOKEN
            EVENTS_IMAGES_DIR = '/app/.local/event-images'
        }
        payments = @{ PAYMENTS_ORDERS_TOKEN = $secrets.PAYMENTS_ORDERS_TOKEN }
        tickets = @{
            JWT_SECRET = $secrets.JWT_SECRET
            TICKETS_ORDERS_TOKEN = $secrets.TICKETS_ORDERS_TOKEN
            TICKETS_CHECKIN_TOKEN = $secrets.TICKETS_CHECKIN_TOKEN
            TICKETS_PDF_DIR = '/app/.local/tickets-pdf'
        }
        notifications = @{
            NOTIFICATIONS_ORDERS_TOKEN = $secrets.NOTIFICATIONS_ORDERS_TOKEN
            SMTP_HOST = '127.0.0.1'
            SMTP_PORT = $ports.smtp
            SMTP_FROM = 'entradasya@example.test'
            SMTP_TIMEOUT_MS = '2000'
            WEB_BASE_URL = "http://localhost:$($ports.web)"
        }
        orders = @{
            JWT_SECRET = $secrets.JWT_SECRET
            EVENTS_URL = "http://127.0.0.1:$($ports.events)"
            PAYMENTS_URL = "http://127.0.0.1:$($ports.payments)"
            TICKETS_URL = "http://127.0.0.1:$($ports.tickets)"
            NOTIFICATIONS_URL = "http://127.0.0.1:$($ports.notifications)"
            EVENTS_ORDERS_TOKEN = $secrets.EVENTS_ORDERS_TOKEN
            PAYMENTS_ORDERS_TOKEN = $secrets.PAYMENTS_ORDERS_TOKEN
            TICKETS_ORDERS_TOKEN = $secrets.TICKETS_ORDERS_TOKEN
            NOTIFICATIONS_ORDERS_TOKEN = $secrets.NOTIFICATIONS_ORDERS_TOKEN
            HTTP_TIMEOUT_MS = '3000'
        }
        checkin = @{
            JWT_SECRET = $secrets.JWT_SECRET
            TICKETS_URL = "http://127.0.0.1:$($ports.tickets)"
            TICKETS_CHECKIN_TOKEN = $secrets.TICKETS_CHECKIN_TOKEN
            HTTP_TIMEOUT_MS = '3000'
        }
    }

    foreach ($name in $backendSettings.Keys) {
        $values = $backendSettings[$name]
        $values.HOST = '127.0.0.1'
        $values.PORT = $ports[$name]
        $values.LOG_LEVEL = 'info'
        if ($name -in $databaseServices) {
            $key = "$($name.ToUpperInvariant())_DB_PASSWORD"
            $values.DATABASE_URL = "postgresql://$($name)_app:$($secrets.$key)@127.0.0.1:$($ports.postgres)/$($name)_db"
        }
        Write-ContainerEnv $name $values
    }

    Write-ContainerEnv web @{
        WEB_PORT = $ports.web
        AUTH_PORT = $ports.auth
        EVENTS_PORT = $ports.events
        ORDERS_PORT = $ports.orders
        TICKETS_PORT = $ports.tickets
        CHECKIN_PORT = $ports.checkin
    }
}

function Wait-ContainerHealth {
    param([string]$Name)

    $container = "eya-win-$Name"
    $format = '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}}'
    for ($attempt = 0; $attempt -lt 90; $attempt++) {
        $state = Invoke-Docker @('container', 'inspect', '--format', $format, $container)
        if ($state -eq 'running healthy') {
            Write-Host "$container está saludable."
            return
        }
        if ($state -match '^(exited|dead)|unhealthy$') { break }
        Start-Sleep -Seconds 1
    }
    & docker logs --tail 30 $container
    throw "$container no pasó su comprobación de salud."
}

function Remove-ProjectContainers {
    $existing = Invoke-Docker @('container', 'ls', '-a', '--format', '{{.Names}}')
    $names = @($shutdown | ForEach-Object { "eya-win-$_" } | Where-Object { $_ -in $existing })
    if ($names.Count -gt 0) {
        Invoke-Docker (@('container', 'rm', '-f') + $names)
    }
}

if ($Action -eq 'Prepare') {
    Initialize-ContainerEnv
    return
}

$os = Invoke-Docker @('info', '--format', '{{.OSType}}')
if ($os -ne 'linux') { throw 'Selecciona el motor de contenedores Linux en Docker Desktop.' }

if ($Action -eq 'Down') {
    Remove-ProjectContainers
    $existing = Invoke-Docker @('image', 'ls', '--format', '{{.Repository}}:{{.Tag}}')
    $images = @($shutdown | ForEach-Object { "eya-win-$($_):local" } | Where-Object { $_ -in $existing })
    if ($images.Count -gt 0) {
        Invoke-Docker (@('image', 'rm') + $images)
    }
    Write-Host 'Se conservaron los volúmenes y los archivos de configuración.'
    return
}

Initialize-ContainerEnv
foreach ($name in $services) {
    $arguments = @('build', '-t', "eya-win-$($name):local")
    if ($name -in @('postgres', 'mailpit')) {
        $arguments += @('-f', (Join-Path $PSScriptRoot "Dockerfile.$name"), $PSScriptRoot)
    } else {
        $arguments += (Join-Path $projectDir "entradasya-$name")
    }
    Invoke-Docker $arguments
}

Remove-ProjectContainers
foreach ($name in $services) {
    $envFile = Join-Path $PSScriptRoot ".env.$name"
    $arguments = @('run', '-d', '--name', "eya-win-$name", '--network', 'host', '--env-file', $envFile)
    if ($mounts.ContainsKey($name)) { $arguments += @('--mount', $mounts[$name]) }
    $arguments += "eya-win-$($name):local"
    Invoke-Docker $arguments
    Wait-ContainerHealth $name
}

Write-Host "EntradasYa en http://localhost:$($ports.web)"
Write-Host "Mailpit en http://localhost:$($ports.mailpit)"
