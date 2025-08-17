<#
.SYNOPSIS
  Quita OneDrive de las carpetas de usuario, mueve tus archivos de vuelta a %USERPROFILE%,
  restaura rutas por defecto y (opcional) desinstala/oculta OneDrive.

.PARAMETER UninstallOneDrive
  Si se pasa, desinstala OneDrive del sistema.

.PARAMETER HideOneDriveInExplorer
  Si se pasa, oculta OneDrive del panel de navegación del Explorador.

.PARAMETER WhatIf
  Modo simulación (muestra lo que haría sin hacerlo).
#>

param(
  [switch]$UninstallOneDrive,
  [switch]$HideOneDriveInExplorer,
  [switch]$WhatIf
)

# --- Helpers ---
function Write-Step($msg) { Write-Host "`n=== $msg ===" -ForegroundColor Cyan }
function Ensure-Admin {
  $isAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole] "Administrator")
  if (-not $isAdmin) {
    Write-Host "Este script debe ejecutarse como Administrador." -ForegroundColor Yellow
    Write-Host "Clic derecho en el .ps1 → 'Ejecutar con PowerShell' (Administrador)."
    exit 1
  }
}

function Set-UserShellFolder {
  param([string]$Name, [string]$Path)
  $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders"
  if ($WhatIf) {
    Write-Host "[WhatIf] Set-ItemProperty $key '$Name' = $Path (REG_EXPAND_SZ)"
  } else {
    New-Item -Path $key -Force | Out-Null
    Set-ItemProperty -Path $key -Name $Name -Value $Path -Type ExpandString
  }
}

function Move-Contents {
  param([string]$From, [string]$To)
  if (-not (Test-Path $From)) { return }
  if (-not (Test-Path $To)) {
    if ($WhatIf) { Write-Host "[WhatIf] New-Item -ItemType Directory -Path '$To'" }
    else { New-Item -ItemType Directory -Path $To | Out-Null }
  }

  # Robocopy para mover manteniendo estructura y atributos
  $args = @("$From", "$To", "/E", "/MOVE", "/R:1", "/W:1", "/NFL", "/NDL", "/NJH", "/NJS", "/NP")
  if ($WhatIf) { Write-Host "[WhatIf] robocopy $($args -join ' ')" }
  else {
    robocopy @args | Out-Null
    # Si el directorio origen quedó vacío, intentá borrarlo
    try {
      if ((Get-ChildItem -LiteralPath $From -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object).Count -eq 0) {
        Remove-Item -LiteralPath $From -Force -Recurse -ErrorAction SilentlyContinue
      }
    } catch {}
  }
}

function Stop-OneDrive {
  Write-Step "Cerrando OneDrive"
  $procs = "OneDrive","OneDriveStandaloneUpdater"
  foreach ($p in $procs) {
    if ($WhatIf) { Write-Host "[WhatIf] Stop-Process -Name $p -Force" }
    else { Get-Process -Name $p -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue }
  }
}

function Disable-OneDriveStartup {
  Write-Step "Deshabilitando inicio automático y tareas programadas de OneDrive"
  $runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"
  if ($WhatIf) { Write-Host "[WhatIf] Remove-ItemProperty $runKey 'OneDrive'" }
  else { Remove-ItemProperty -Path $runKey -Name "OneDrive" -ErrorAction SilentlyContinue }

  # Deshabilitar tareas programadas relacionadas
  $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskName -like "*OneDrive*" -or $_.TaskPath -like "*OneDrive*" }
  foreach ($t in $tasks) {
    if ($WhatIf) { Write-Host "[WhatIf] Disable-ScheduledTask '$($t.TaskName)'" }
    else { Disable-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction SilentlyContinue | Out-Null }
  }
}

function Uninstall-OneDrive {
  Write-Step "Desinstalando OneDrive"
  # Ruta instalador del sistema (64/32)
  $sysPath = Join-Path $env:SystemRoot "SysWOW64\OneDriveSetup.exe"
  $sysPath32 = Join-Path $env:SystemRoot "System32\OneDriveSetup.exe"
  $exe = if (Test-Path $sysPath) { $sysPath } elseif (Test-Path $sysPath32) { $sysPath32 } else { $null }

  if ($exe) {
    if ($WhatIf) { Write-Host "[WhatIf] & `"$exe`" /uninstall" }
    else { & "$exe" /uninstall | Out-Null }
  } else {
    Write-Host "No se encontró OneDriveSetup.exe, intentando con winget..." -ForegroundColor Yellow
    if ($WhatIf) { Write-Host "[WhatIf] winget uninstall Microsoft.OneDrive" }
    else { winget uninstall Microsoft.OneDrive -h --accept-source-agreements --accept-package-agreements 2>$null | Out-Null }
  }
}

function Hide-OneDriveInExplorer {
  Write-Step "Ocultando OneDrive del panel de navegación del Explorador"
  # CLSIDs para OneDrive (usuario actual)
  $clsids = @(
    "HKCU:\Software\Classes\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}", # OneDrive
    "HKCU:\Software\Classes\Wow6432Node\CLSID\{018D5C66-4533-4307-9B53-224DE2ED1FE6}"
  )
  foreach ($c in $clsids) {
    if ($WhatIf) {
      Write-Host "[WhatIf] New-Item $c; Set-ItemProperty $c 'System.IsPinnedToNameSpaceTree' = 0 (DWORD)"
    } else {
      New-Item $c -Force | Out-Null
      New-ItemProperty -Path $c -Name "System.IsPinnedToNameSpaceTree" -Value 0 -PropertyType DWord -Force | Out-Null
    }
  }
}

# --- Inicio ---
Ensure-Admin
$profileRoot = $env:USERPROFILE
$oneDriveRoot = $env:OneDrive
$knownFrom = @{}
if ($oneDriveRoot) {
  $knownFrom["Desktop"]    = Join-Path $oneDriveRoot "Desktop"
  $knownFrom["Documents"]  = Join-Path $oneDriveRoot "Documents"
  $knownFrom["Pictures"]   = Join-Path $oneDriveRoot "Pictures"
  $knownFrom["Music"]      = Join-Path $oneDriveRoot "Music"
  $knownFrom["Videos"]     = Join-Path $oneDriveRoot "Videos"
  $knownFrom["Downloads"]  = Join-Path $profileRoot  "OneDrive\Downloads" # a veces queda ahí
} else {
  Write-Host "Variable de entorno OneDrive no encontrada. Continuaré con restauración de rutas." -ForegroundColor Yellow
}

$knownTo = @{
  "Desktop"   = Join-Path $profileRoot "Desktop"
  "Documents" = Join-Path $profileRoot "Documents"
  "Pictures"  = Join-Path $profileRoot "Pictures"
  "Music"     = Join-Path $profileRoot "Music"
  "Videos"    = Join-Path $profileRoot "Videos"
  "Downloads" = Join-Path $profileRoot "Downloads"
}

Stop-OneDrive

Write-Step "Moviendo contenido desde OneDrive a tus carpetas locales"
foreach ($k in $knownFrom.Keys) {
  Move-Contents -From $knownFrom[$k] -To $knownTo[$k]
}

Write-Step "Restaurando rutas por defecto de carpetas conocidas"
# Claves de User Shell Folders (REG_EXPAND_SZ)
Set-UserShellFolder -Name "Desktop"   -Path "%USERPROFILE%\Desktop"
Set-UserShellFolder -Name "Personal"  -Path "%USERPROFILE%\Documents"
Set-UserShellFolder -Name "My Pictures" -Path "%USERPROFILE%\Pictures"
Set-UserShellFolder -Name "My Music"  -Path "%USERPROFILE%\Music"
Set-UserShellFolder -Name "My Video"  -Path "%USERPROFILE%\Videos"
Set-UserShellFolder -Name "{374DE290-123F-4565-9164-39C4925E467B}" -Path "%USERPROFILE%\Downloads" # Downloads
# Extras útiles
Set-UserShellFolder -Name "Favorites" -Path "%USERPROFILE%\Favorites" -ErrorAction SilentlyContinue
Set-UserShellFolder -Name "Desktop"   -Path "%USERPROFILE%\Desktop"

Disable-OneDriveStartup

if ($UninstallOneDrive) { Uninstall-OneDrive }
if ($HideOneDriveInExplorer) { Hide-OneDriveInExplorer }

Write-Step "Reiniciando Explorer para aplicar cambios"
if ($WhatIf) {
  Write-Host "[WhatIf] Stop-Process explorer; Start-Process explorer.exe"
} else {
  Get-Process explorer -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Process explorer.exe
}

Write-Host "`nListo. Tus carpetas ahora apuntan a %USERPROFILE% y el contenido fue movido." -ForegroundColor Green
if ($UninstallOneDrive) { Write-Host "OneDrive fue desinstalado." -ForegroundColor Green }
if ($HideOneDriveInExplorer) { Write-Host "OneDrive oculto del Explorador." -ForegroundColor Green }
Write-Host "Si algo quedó en OneDrive antiguo, revisá manualmente la carpeta para restos (archivos bloqueados o con errores)." -ForegroundColor Yellow
