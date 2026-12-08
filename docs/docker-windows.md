# Levantar EntradasYa en Windows con Docker

Desde PowerShell puedes levantar los ocho servicios de EntradasYa por separado o con un solo comando. PostgreSQL y Mailpit se levantan también como contenedores. La primera ejecución prepara las seis bases y las aplicaciones aplican sus migraciones al iniciar.

## 1. Preparar Windows

1. Si WSL aún falta, ejecuta `wsl --install` desde PowerShell como administrador y reinicia Windows. Instala Git y Docker Desktop. Usa el motor WSL 2 y selecciona contenedores Linux. [Instalación de WSL](https://learn.microsoft.com/en-us/windows/wsl/install) · [Instalación de Docker Desktop en Windows](https://docs.docker.com/desktop/setup/install/windows-install/)
2. En Docker Desktop 4.34 o posterior, inicia sesión y activa **Settings → Resources → Network → Enable host networking**. Pulsa **Apply & restart**. EntradasYa usa esta opción para mantener las direcciones `127.0.0.1` entre servicios. Esta función de Docker Desktop requiere que Enhanced Container Isolation esté desactivado. [Red host en Docker Desktop](https://docs.docker.com/engine/network/drivers/host/#docker-desktop)
3. Abre PowerShell y comprueba que Docker responde y usa el motor Linux.

```powershell
git --version
wsl --version
docker version
docker info --format '{{.OSType}}'
docker buildx version
```

`docker info` debe devolver `linux`. Los puertos predeterminados son 8088 para Web, 3001 a 3007 para las API, 5432 para PostgreSQL, 1025 para SMTP y 8025 para la bandeja de Mailpit. Libéralos antes de usar este perfil de arranque o usa el desplazamiento de puertos de la sección de diagnóstico.

## 2. Clonar los servicios

Ejecuta las líneas desde una carpeta donde quieras guardar el proyecto. La rama `development` contiene los Dockerfiles optimizados. Si GitHub solicita autenticación, usa tu cuenta con acceso a los repositorios.

```powershell
New-Item -ItemType Directory -Path .\entradas-ya
Set-Location .\entradas-ya

git clone --branch development https://github.com/borysinho/cao-s1-web.git entradasya-web
git clone --branch development https://github.com/borysinho/cao-s2-auth.git entradasya-auth
git clone --branch development https://github.com/borysinho/cao-s3-events.git entradasya-events
git clone --branch development https://github.com/borysinho/cao-s4-orders.git entradasya-orders
git clone --branch development https://github.com/borysinho/cao-s5-payments.git entradasya-payments
git clone --branch development https://github.com/borysinho/cao-s6-tickets.git entradasya-tickets
git clone --branch development https://github.com/borysinho/cao-s7-notifications.git entradasya-notifications
git clone --branch development https://github.com/borysinho/cao-s8-checkin.git entradasya-checkin
```

Desde la raíz `entradas-ya`, copia los cinco archivos de arranque del repositorio web. La lista incluye `.dockerignore` y permite conservar los archivos de entorno generados por un despliegue anterior. Los comandos siguientes también se ejecutan desde esa raíz. [Archivos de arranque](../docker/windows/)

```powershell
$source = '.\entradasya-web\docker\windows'
$destination = '.\docker\windows'
New-Item -ItemType Directory -Force -Path $destination | Out-Null
foreach ($file in '.dockerignore', 'Dockerfile.mailpit', 'Dockerfile.postgres', 'entradasya.ps1', 'init-db.sql') {
    Copy-Item -LiteralPath (Join-Path $source $file) -Destination $destination -Force
}
```

```text
entradas-ya/
├── docker/
│   └── windows/
│       ├── .dockerignore
│       ├── Dockerfile.mailpit
│       ├── Dockerfile.postgres
│       ├── entradasya.ps1
│       └── init-db.sql
├── entradasya-auth/
├── entradasya-events/
└── demás seis repositorios
```

## 3. Levantar todo con un comando

Ejecuta esta línea si quieres arrancar la aplicación completa. Prepara la configuración local, construye las diez imágenes, arranca PostgreSQL y Mailpit y después espera el chequeo de salud de cada servicio. Puedes volver a ejecutarla para aplicar cambios del código. En ese caso reconstruye las imágenes antes de reemplazar los contenedores y conserva los volúmenes.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\docker\windows\entradasya.ps1 -Action Up
```

La opción `-ExecutionPolicy Bypass` se aplica al proceso de PowerShell que ejecuta el script local de esta guía. [Políticas de ejecución de PowerShell](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_execution_policies)

- Abre la aplicación. [EntradasYa en el puerto 8088](http://localhost:8088)
- Consulta el correo de prueba. [Mailpit en el puerto 8025](http://localhost:8025)

## 4. Levantar los contenedores uno por uno

Esta sección ofrece el arranque manual desde un entorno recién preparado. Ejecuta cada bloque en orden. Después de cada `docker run`, consulta `docker ps` y espera el estado `healthy` antes de seguir. Puedes consultar un contenedor concreto con `docker inspect --format '{{.State.Health.Status}}' eya-win-auth`, cambiando el nombre según el servicio.

### Configuración y servicios de apoyo

Genera los archivos de entorno y conserva `docker\windows\.env.settings.json` junto a los volúmenes. El script reutiliza sus contraseñas y tokens al regenerar los archivos de cada contenedor. Mantén esos archivos locales.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\docker\windows\entradasya.ps1 -Action Prepare
$win = '.\docker\windows'
```

**PostgreSQL** usa un volumen administrado por Docker. En el primer arranque con un volumen vacío, inicializa las seis bases y sus roles. [Inicialización en la imagen oficial de PostgreSQL](https://hub.docker.com/_/postgres)

```powershell
docker build -t eya-win-postgres:local -f "$win\Dockerfile.postgres" $win
docker run -d --name eya-win-postgres --network host --env-file "$win\.env.postgres" --mount type=volume,src=eya-win-postgres-data,dst=/var/lib/postgresql/data eya-win-postgres:local
```

**Mailpit** almacena el correo simulado en un volumen y proporciona la bandeja web. La imagen de esta guía lo ejecuta con UID y GID `1000`. [Imagen oficial de Mailpit](https://mailpit.axllent.org/docs/install/docker/)

```powershell
docker build -t eya-win-mailpit:local -f "$win\Dockerfile.mailpit" $win
docker run -d --name eya-win-mailpit --network host --env-file "$win\.env.mailpit" --mount type=volume,src=eya-win-mailpit-data,dst=/data eya-win-mailpit:local
```

### 1. Auth · puerto 3001

Registro e inicio de sesión. Espera a que PostgreSQL esté saludable.

```powershell
docker build -t eya-win-auth:local .\entradasya-auth
docker run -d --name eya-win-auth --network host --env-file "$win\.env.auth" eya-win-auth:local
```

### 2. Events · puerto 3002

Catálogo, cupos y portadas. El volumen conserva las imágenes subidas.

```powershell
docker build -t eya-win-events:local .\entradasya-events
docker run -d --name eya-win-events --network host --env-file "$win\.env.events" --mount type=volume,src=eya-win-event-images,dst=/app/.local/event-images eya-win-events:local
```

### 3. Payments · puerto 3004

Procesa los pagos simulados.

```powershell
docker build -t eya-win-payments:local .\entradasya-payments
docker run -d --name eya-win-payments --network host --env-file "$win\.env.payments" eya-win-payments:local
```

### 4. Tickets · puerto 3005

Genera los PDF con QR y los guarda en un volumen.

```powershell
docker build -t eya-win-tickets:local .\entradasya-tickets
docker run -d --name eya-win-tickets --network host --env-file "$win\.env.tickets" --mount type=volume,src=eya-win-tickets-pdf,dst=/app/.local/tickets-pdf eya-win-tickets:local
```

### 5. Notifications · puerto 3006

Entrega los correos a Mailpit. Espera a que Mailpit esté saludable.

```powershell
docker build -t eya-win-notifications:local .\entradasya-notifications
docker run -d --name eya-win-notifications --network host --env-file "$win\.env.notifications" eya-win-notifications:local
```

### 6. Orders · puerto 3003

Coordina la compra con Events, Payments, Tickets y Notifications.

```powershell
docker build -t eya-win-orders:local .\entradasya-orders
docker run -d --name eya-win-orders --network host --env-file "$win\.env.orders" eya-win-orders:local
```

### 7. Checkin · puerto 3007

Consulta Tickets para validar y registrar un ingreso.

```powershell
docker build -t eya-win-checkin:local .\entradasya-checkin
docker run -d --name eya-win-checkin --network host --env-file "$win\.env.checkin" eya-win-checkin:local
```

### 8. Web · puerto 8088

Sirve la interfaz React y reenvía las rutas públicas a las API a través de Nginx.

```powershell
docker build -t eya-win-web:local .\entradasya-web
docker run -d --name eya-win-web --network host --env-file "$win\.env.web" eya-win-web:local
```

## 5. Verificar y probar la aplicación

Comprueba que los diez contenedores estén saludables. Las dos llamadas HTTP validan la Web y el proxy hacia Events.

```powershell
docker ps --filter 'name=eya-win-'
Invoke-RestMethod http://localhost:8088/health
Invoke-RestMethod http://localhost:8088/api/events
```

Con una base nueva, la cartelera empieza vacía. Crea las cuentas ficticias de organizador y portero con el siguiente comando, que se puede repetir.

```powershell
docker exec eya-win-auth /nodejs/bin/node scripts/service.ts seed
```

- Entra como `organizador@example.test` con `demo-entradasya`. Crea un evento, agrega un sector con precio y cupos y publícalo. Puedes usar `http://localhost:8088/concierto.webp` como portada.
- Registra un cliente, inicia sesión y compra una entrada. En el pago simulado, `1234` aprueba la compra y `0000` la rechaza. Descarga el PDF y revisa el mensaje en Mailpit.
- Entra como `portero@example.test` con `demo-entradasya`. Valida el código de la entrada dos veces para comprobar el control de doble ingreso.

## 6. Eliminar contenedores e imágenes con un comando

Elimina los diez contenedores y las diez imágenes con nombres `eya-win-*` definidos en esta guía. Se conservan las bases, los correos, las imágenes subidas y los PDF en sus cuatro volúmenes, además de los archivos locales de configuración. Si una imagen todavía está en uso por otro contenedor, Docker informa el conflicto.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\docker\windows\entradasya.ps1 -Action Down
```

## 7. Diagnóstico rápido

- Si una API termina o queda `unhealthy`, consulta sus registros. Cambia `eya-win-auth` por el contenedor que falla.
- Si el puerto 8088 o las API no responden desde Windows, revisa la opción **Enable host networking** y que los puertos estén libres.
- Si otro programa usa alguno de los puertos, `-PortOffset 10000` en la acción `Up` suma 10000 a todos los puertos y configura las conexiones entre servicios. Las direcciones en ese caso son `http://localhost:18088` y `http://localhost:18025`. Vuelve a usar el mismo desplazamiento cuando reconstruyas la aplicación.

```powershell
docker ps -a --filter 'name=eya-win-'
docker logs --tail 50 eya-win-auth
docker logs --tail 50 eya-win-postgres
docker logs --tail 50 eya-win-web
```

## 8. Verificar CI al publicar cambios desde Windows

GitHub Actions ejecuta los controles en Ubuntu cuando haces un `push` a `development` o `main`, abres un pull request hacia esas ramas o lanzas **Run workflow**. El arranque local de esta guía requiere Git y Docker Desktop. GitHub Actions ejecuta los escáneres en sus propios contenedores.

En cada uno de los ocho repositorios, abre **Settings → Secrets and variables → Actions** y crea `DOCKER_SCOUT_HUB_USER` con tu usuario de Docker Hub y `DOCKER_SCOUT_HUB_TOKEN` con un token de acceso personal de Docker Hub. Docker Scout usa esos secretos en los `push` y en las ejecuciones manuales. Si falta alguno, falla el control de la imagen. En pull requests, Trivy cubre el análisis de vulnerabilidades. [Instalación y autenticación de Docker Scout](https://docs.docker.com/scout/install/)

En **Actions → CI y artefacto**, abre la ejecución del commit. Abre el paso de cada escáner para ver el reporte en su propio log. **Summary** muestra los conteos y **Artifacts** conserva los reportes completos durante 14 días, incluso si un escaneo detiene el flujo.

| Control | Qué detiene el flujo |
| --- | --- |
| Gitleaks, Semgrep y Zizmor | Hallazgos o errores de análisis. Gitleaks muestra la regla, el archivo, las líneas y el commit, con los valores omitidos. |
| Hadolint y Docker Build Checks | Hallazgos de Hadolint de nivel informativo o superior y avisos de Docker Build Checks. |
| Conftest | Usuario sin UID numérico distinto de cero o ausencia de un `HEALTHCHECK` activo. |
| Trivy y Docker Scout | Vulnerabilidades altas o críticas según cada escáner, o errores en la ejecución. Trivy también publica el SBOM CycloneDX completo. |

**Verificar** ejecuta Gitleaks, Semgrep, Zizmor, Hadolint y Docker Build Checks antes de instalar dependencias y correr las pruebas. **Empaquetar** empieza cuando **Verificar** termina correctamente. Construye la imagen y ejecuta Conftest, Trivy y Docker Scout según el evento antes de generar y publicar el artefacto de la aplicación. Si un control falla, se omiten los pasos posteriores y se guardan los reportes disponibles.
