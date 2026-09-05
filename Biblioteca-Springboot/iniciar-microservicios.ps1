<#
.SYNOPSIS
    Levanta los microservicios del proyecto Biblioteca en el orden correcto.

.DESCRIPTION
    Compila el proyecto (opcional) y arranca, en orden y esperando el registro
    en Eureka entre cada uno, los siguientes servicios:
        1. Eureka Server   (8761)
        2. ms-usuarios     (9001)
        3. ms-catalogo     (9002)
        4. ms-recursos     (9003)
        5. api-gateway     (9000)
        6. ms-vehiculos    (9004)  <- standalone, sin Eureka/Gateway/JWT

    Cada servicio se lanza en su propia ventana de PowerShell (java -jar sobre
    el jar ya empaquetado) para poder ver sus logs en vivo, tal como al hacer
    "Run" desde VS Code.

    NOTA: se usa "java -jar" en vez de "mvn spring-boot:run" porque este
    último, combinado con Spring DevTools, puede fallar de forma intermitente
    en microservicios que usan mappers de MapStruct (bean no encontrado pese
    a estar bien compilado). Ejecutar el jar empaquetado evita ese problema.

.PARAMETER SkipBuild
    Omite el "mvn clean install -DskipTests" inicial (usar si ya compilaste).

.PARAMETER SkipVehiculos
    No levanta ms-vehiculos (por si solo quieres el stack principal).

.PARAMETER JavaHome
    Ruta al JAVA_HOME a usar. Si se omite, se usa "java" del PATH.

.PARAMETER DbUsername
    Usuario de MySQL a usar (por defecto "root"). Util si tu MySQL local no
    usa root/system como en la config por defecto de los application.yml.

.PARAMETER DbPassword
    Password de MySQL a usar (por defecto "system"). Cada quien tiene una
    contraseña distinta en su propio MySQL local: pasa la tuya aqui en vez
    de editar los application.yml (que estan versionados en git).

.EXAMPLE
    .\iniciar-microservicios.ps1

.EXAMPLE
    .\iniciar-microservicios.ps1 -SkipBuild

.EXAMPLE
    .\iniciar-microservicios.ps1 -DbUsername root -DbPassword miClaveLocal

.EXAMPLE
    .\iniciar-microservicios.ps1 -JavaHome "C:\Program Files\Eclipse Adoptium\jdk-25.0.4.7-hotspot"
#>

[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [switch]$SkipVehiculos,
    [string]$JavaHome,
    [string]$DbUsername,
    [string]$DbPassword
)

$ErrorActionPreference = "Stop"

# Si se pasan credenciales de BD por parametro, se exponen como variables de
# entorno para que las hereden los procesos java hijos (los application.yml
# usan ${DB_USERNAME:root} / ${DB_PASSWORD:system}, o sea que esto pisa el
# valor por defecto sin tener que tocar ningun archivo versionado).
if ($DbUsername) { $env:DB_USERNAME = $DbUsername }
if ($DbPassword) { $env:DB_PASSWORD = $DbPassword }

# ============================================================
# Configuración
# ============================================================

$RootDir = $PSScriptRoot
$LogsDir = Join-Path $RootDir "logs"

if (-not (Test-Path $LogsDir)) {
    New-Item -ItemType Directory -Path $LogsDir | Out-Null
}

$JavaExe = "java"
if ($JavaHome) {
    $candidato = Join-Path $JavaHome "bin\java.exe"
    if (-not (Test-Path $candidato)) {
        throw "No se encontro java.exe en '$candidato'. Revisa el parametro -JavaHome."
    }
    $JavaExe = $candidato
}

# Orden de arranque del stack principal (con Eureka/Gateway/JWT).
# GraceSeconds = segundos extra de espera tras abrirse el puerto, para dar
# tiempo al heartbeat de registro en Eureka (evita condiciones de carrera
# donde el siguiente servicio no encuentra al anterior todavia).
$Servicios = @(
    [PSCustomObject]@{ Nombre = "eureka";      Dir = "eureka";      Puerto = 8761; GraceSeconds = 5  }
    [PSCustomObject]@{ Nombre = "ms-usuarios";  Dir = "ms-usuarios"; Puerto = 9001; GraceSeconds = 8  }
    [PSCustomObject]@{ Nombre = "ms-catalogo";  Dir = "ms-catalogo"; Puerto = 9002; GraceSeconds = 8  }
    [PSCustomObject]@{ Nombre = "ms-recursos";  Dir = "ms-recursos"; Puerto = 9003; GraceSeconds = 8  }
    [PSCustomObject]@{ Nombre = "api-gateway";  Dir = "api-gateway"; Puerto = 9000; GraceSeconds = 3  }
)

$ServicioVehiculos = [PSCustomObject]@{ Nombre = "ms-vehiculos"; Dir = "ms-vehiculos"; Puerto = 9004; GraceSeconds = 0 }

# ============================================================
# Funciones auxiliares
# ============================================================

function Write-Paso($mensaje) {
    Write-Host ""
    Write-Host "==> $mensaje" -ForegroundColor Cyan
}

function Test-Puerto {
    param([int]$Puerto)
    try {
        $resultado = Test-NetConnection -ComputerName "localhost" -Port $Puerto -WarningAction SilentlyContinue
        return $resultado.TcpTestSucceeded
    } catch {
        return $false
    }
}

function Wait-Puerto {
    param(
        [string]$Nombre,
        [int]$Puerto,
        [int]$TimeoutSeconds = 90
    )

    $inicio = Get-Date
    Write-Host "    Esperando a que '$Nombre' abra el puerto $Puerto..." -NoNewline

    while (-not (Test-Puerto -Puerto $Puerto)) {
        if (((Get-Date) - $inicio).TotalSeconds -gt $TimeoutSeconds) {
            Write-Host ""
            throw "Timeout esperando que '$Nombre' levante en el puerto $Puerto (revisa logs\$Nombre.log)."
        }
        Start-Sleep -Seconds 1
        Write-Host "." -NoNewline
    }

    Write-Host " listo." -ForegroundColor Green
}

function Get-JarDelModulo {
    param([string]$DirModulo)

    $targetDir = Join-Path $RootDir "$DirModulo\target"
    if (-not (Test-Path $targetDir)) {
        throw "No existe '$targetDir'. Compila el proyecto primero (quita -SkipBuild o corre 'mvn clean install -DskipTests')."
    }

    $jar = Get-ChildItem -Path $targetDir -Filter "*.jar" -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike "*.original" } |
        Select-Object -First 1

    if (-not $jar) {
        throw "No se encontro un .jar en '$targetDir'. Compila el proyecto primero (quita -SkipBuild)."
    }

    return $jar.FullName
}

function Start-Microservicio {
    param(
        [string]$Nombre,
        [string]$DirModulo,
        [int]$Puerto,
        [int]$GraceSeconds
    )

    Write-Paso "Iniciando $Nombre (puerto $Puerto)"

    if (Test-Puerto -Puerto $Puerto) {
        Write-Host "    El puerto $Puerto ya esta en uso: se asume que '$Nombre' ya esta corriendo. Se omite." -ForegroundColor Yellow
        return
    }

    $jarPath = Get-JarDelModulo -DirModulo $DirModulo
    $logFile = Join-Path $LogsDir "$Nombre.log"

    # Se abre una ventana nueva de PowerShell por servicio para poder ver
    # sus logs en vivo (equivalente a darle "Run" en VS Code a cada uno).
    $comandoInterno = "& '$JavaExe' -jar '$jarPath' 2>&1 | Tee-Object -FilePath '$logFile'"

    Start-Process -FilePath "powershell.exe" `
        -ArgumentList @(
            "-NoExit",
            "-Command",
            $comandoInterno
        ) `
        -WindowStyle Normal `
        -WorkingDirectory (Join-Path $RootDir $DirModulo)

    Wait-Puerto -Nombre $Nombre -Puerto $Puerto

    if ($GraceSeconds -gt 0) {
        Write-Host "    Esperando $GraceSeconds s adicionales (registro en Eureka)..."
        Start-Sleep -Seconds $GraceSeconds
    }
}

# ============================================================
# 1. Build (opcional)
# ============================================================

if (-not $SkipBuild) {
    Write-Paso "Compilando el proyecto (mvn clean install -DskipTests)"
    Push-Location $RootDir
    try {
        & .\mvnw.cmd clean install -DskipTests
        if ($LASTEXITCODE -ne 0) {
            throw "La compilacion fallo (exit code $LASTEXITCODE). Revisa el log de Maven arriba."
        }
    } finally {
        Pop-Location
    }
} else {
    Write-Paso "Se omite la compilacion (-SkipBuild)"
}

# ============================================================
# 2. Stack principal, en orden
# ============================================================

foreach ($svc in $Servicios) {
    Start-Microservicio -Nombre $svc.Nombre -DirModulo $svc.Dir -Puerto $svc.Puerto -GraceSeconds $svc.GraceSeconds
}

# ============================================================
# 3. ms-vehiculos (standalone, independiente del resto)
# ============================================================

if (-not $SkipVehiculos) {
    Start-Microservicio -Nombre $ServicioVehiculos.Nombre -DirModulo $ServicioVehiculos.Dir -Puerto $ServicioVehiculos.Puerto -GraceSeconds $ServicioVehiculos.GraceSeconds
} else {
    Write-Paso "Se omite ms-vehiculos (-SkipVehiculos)"
}

# ============================================================
# Resumen
# ============================================================

Write-Paso "Listo. Servicios disponibles:"
Write-Host "  Eureka Dashboard : http://localhost:8761"
Write-Host "  API Gateway      : http://localhost:9000"
Write-Host "  Swagger usuarios : http://localhost:9001/swagger-ui.html"
Write-Host "  Swagger catalogo : http://localhost:9002/swagger-ui.html"
Write-Host "  Swagger recursos : http://localhost:9003/swagger-ui.html"
if (-not $SkipVehiculos) {
    Write-Host "  Swagger vehiculos: http://localhost:9004/swagger-ui.html"
}
Write-Host ""
Write-Host "Los logs de cada servicio quedan en '$LogsDir' y ademas cada uno tiene su propia ventana abierta."
