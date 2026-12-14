# DeployWorkstation.ps1 - Optimized Win10/11 Setup & Clean-up
# Version: 5.6 - PNWC Edition 12.14.2026
# New in 5.0:  Write-Progress console bars, embedded en-US / es-ES localization
# New in 5.1:  Winget auto-bootstrap, install retry logic, WU guard, OEM OneDrive, edition awareness
# New in 5.11: App update mode (-UpdateApps), startup banner
# New in 5.2:  Updated .NET runtimes (8 LTS + 10 LTS); bug fixes in QuickStart.cmd,
#              winget version detection, CI workflow; code quality improvements
# New in 5.3:  Package ID auto-resolution (Resolve-WingetPackageId with per-app
#              fallback IDs + winget search suggestions); fixed .NET Framework ID
#              (Microsoft.DotNet.Framework.4.8 -> Microsoft.DotNet.Framework.Runtime);
#              corrected winget exit-code handling (reboot codes 0x8A150109/10A/10B
#              were misclassified as network errors and retried); reboot-required
#              installs now count as success + end-of-run restart notice;
#              --exact and --disable-interactivity on all winget install/upgrade calls
# New in 5.4:  Reliability pass - outdated winget is actually upgraded (or used in
#              compatibility mode), offline runs no longer misreport "ID not found",
#              "install in progress" / download failures are retried, McAfee MSI
#              uninstalls no longer hang, removal counters only count real removals,
#              exit code 2 on warnings, -NoPause switch, log fallback to ProgramData
# New in 5.5:  Removal + compatibility pass - Store apps are deprovisioned first and
#              then removed for every user (bundles included); sponsored apps such as
#              LinkedIn, Facebook, Instagram, TikTok, Spotify and Candy Crush are
#              removed; Teams package names fixed (MSTeams / MicrosoftTeams);
#              sponsored-app reinstalls blocked for current, existing and new users;
#              winget "multiple packages found" handled per package ID; winget is no
#              longer required for removal and configuration (legacy mode on Windows 10
#              before 1809, 8.1 and 7 SP1); Set-ExecutionPolicy no longer errors under
#              Group Policy; edition detection no longer relies on the localized OS name
# New in 5.6:  Windows 11 release compatibility pass - winget bloatware removal only touches
#              known package IDs (no more substring name matches); Mail and Calendar and
#              Cortana removed on 21H2-23H2 images; legacy Copilot sidebar, Teams Chat icon,
#              Widgets and Recall turned off by policy where the build supports them; winget
#              bootstrap installs its dependencies and provisions App Installer for all
#              users; log and reports show the release (e.g. 23H2), update revision and
#              x64/ARM64

#Requires -Version 5.1
#Requires -RunAsAdministrator

[CmdletBinding()]
param(
    [string]$LogPath,
    [string]$ReportPath,
    [switch]$SkipAppInstall,
    [switch]$SkipBloatwareRemoval,
    [switch]$SkipSystemConfig,
    [switch]$UpdateApps,
    [switch]$NoPause,
    [ValidateScript({
        if ($_ -match '["\p{Cc}]') {
            throw 'StructuredReportDirectory cannot contain double quotes or control characters.'
        }
        $true
    })]
    [string]$StructuredReportDirectory,
    [ValidateScript({
        if ($_ -match '["\p{Cc}]') { throw 'CaseRoot cannot contain double quotes or control characters.' }
        $true
    })]
    [string]$CaseRoot,
    [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$')]
    [string]$CaseId
)

# Recovery-to-deployment boundary: do not provision a PE/RE session.
# This must execute before execution-policy changes, log writes, elevation
# relaunches, package operations, or system configuration.
if (Test-Path -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\MiniNT' -ErrorAction Stop) {
    Write-Error 'DeployWorkstation requires a booted full Windows installation, not WinPE/WinRE.' -ErrorAction Continue
    exit 1
}

if ([bool]$CaseRoot -ne [bool]$CaseId) {
    throw 'CaseRoot and CaseId must be supplied together.'
}

# ================================
# Configuration & Setup
# ================================

$script:Version        = '5.6'
$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'Continue'          # Must be Continue for Write-Progress to render
# Group Policy execution policies override the Process scope and make this throw a red
# error; the launchers already pass -ExecutionPolicy Bypass, so the failure is harmless
try { Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass -Force -ErrorAction Stop } catch { }
$script:StartTime      = Get-Date

# $PSScriptRoot is read-only in PS5.1 - use a separate variable for fallback safety
$scriptRoot = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }

if (-not $LogPath)    { $LogPath    = Join-Path $scriptRoot 'DeployWorkstation.log'  }
if (-not $ReportPath) { $ReportPath = Join-Path $scriptRoot 'DeployWorkstation.html' }

# --------------------------------
# Restart in Windows PowerShell 5.1 if running under PS Core
# --------------------------------
if ($PSVersionTable.PSEdition -eq 'Core') {
    Write-Warning 'PowerShell Core detected. Restarting in Windows PowerShell 5.1...'
    # Wrap path values in escaped quotes so spaces in paths survive Start-Process argument joining
    $params = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"",
                '-LogPath', "`"$LogPath`"", '-ReportPath', "`"$ReportPath`"")
    if ($SkipAppInstall)       { $params += '-SkipAppInstall' }
    if ($SkipBloatwareRemoval) { $params += '-SkipBloatwareRemoval' }
    if ($SkipSystemConfig)     { $params += '-SkipSystemConfig' }
    if ($UpdateApps)           { $params += '-UpdateApps' }
    if ($NoPause)              { $params += '-NoPause' }
    if ($StructuredReportDirectory) {
        # Resolve relative paths before the elevated process starts. An absolute
        # filesystem path also cannot be misread as a bare PowerShell switch.
        $reportDirectoryProvider = $null
        $reportDirectoryDrive = $null
        $reportDirectoryArgument = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $StructuredReportDirectory, [ref]$reportDirectoryProvider, [ref]$reportDirectoryDrive)
        if ($reportDirectoryProvider.Name -ne 'FileSystem') {
            throw 'StructuredReportDirectory must use the FileSystem provider.'
        }
        # Windows command-line quoting treats backslashes before a closing
        # quote specially, so double a trailing run to preserve it literally.
        $reportDirectoryArgument = $reportDirectoryArgument -replace '(\\+)$', '$1$1'
        $params += @('-StructuredReportDirectory', "`"$reportDirectoryArgument`"")
    }
    if ($CaseRoot) {
        $caseProvider = $null
        $caseDrive = $null
        $caseRootArgument = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
            $CaseRoot, [ref]$caseProvider, [ref]$caseDrive)
        if ($caseProvider.Name -ne 'FileSystem') { throw 'CaseRoot must use the FileSystem provider.' }
        $caseRootArgument = $caseRootArgument -replace '(\\+)$', '$1$1'
        $params += @('-CaseRoot', "`"$caseRootArgument`"", '-CaseId', $CaseId)
    }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $params -Verb RunAs
    exit
}

# --------------------------------
# Log location - fall back to ProgramData when the script folder is read-only
# (e.g. a write-protected USB stick or a read-only network share)
# --------------------------------
try {
    $logDir = Split-Path $LogPath -Parent
    if ($logDir -and -not (Test-Path $logDir)) {
        New-Item -Path $logDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
    }
    [System.IO.File]::AppendAllText($LogPath, '')
}
catch {
    $fallbackDir = Join-Path $env:ProgramData 'DeployWorkstation'
    New-Item -Path $fallbackDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
    Write-Warning "Cannot write log to '$LogPath' ($($_.Exception.Message)). Using '$fallbackDir' instead."
    $LogPath = Join-Path $fallbackDir (Split-Path $LogPath -Leaf)
}

# -- Startup Banner -----------------------------------------------------------
# Pure-ASCII art - no UTF-8 box-drawing chars. Safe on PS 5.1 regardless of
# console codepage (some hosts decode as cp1252, producing mojibake with box-drawing).
try { $host.UI.RawUI.WindowTitle = "DeployWorkstation v$($script:Version)" } catch {}
Clear-Host
Write-Host ""
Write-Host "  ######   ##  ##   ##    ##   ######" -ForegroundColor Cyan
Write-Host "  ##  ##   ### ##   ##    ##   ##    " -ForegroundColor Cyan
Write-Host "  ######   ######   ## ## ##   ##    " -ForegroundColor Cyan
Write-Host "  ##       ## ###   ########   ##    " -ForegroundColor Cyan
Write-Host "  ##       ##  ##   ##    ##   ######" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Pacific Northwest Computers" -ForegroundColor White
Write-Host "  Windows Workstation Deployment Toolkit" -ForegroundColor DarkGray
Write-Host ""
Write-Host ("=" * 70) -ForegroundColor DarkCyan
Write-Host "   DeployWorkstation v$($script:Version) -- Automated Win10/11 Setup & Hardening    " -ForegroundColor Cyan
Write-Host "   Pacific Northwest Computers  |  pnwcomputers@pm.me                 " -ForegroundColor Gray
Write-Host "   Bloatware Removal  /  App Install  /  System Configuration         " -ForegroundColor DarkGray
Write-Host ("=" * 70) -ForegroundColor DarkCyan
Write-Host ""
Write-Host "  Started  : $(Get-Date -Format 'dddd MMMM dd yyyy  HH:mm:ss')" -ForegroundColor Gray
Write-Host "  Computer : $env:COMPUTERNAME" -ForegroundColor Gray
Write-Host "  Log      : $LogPath" -ForegroundColor Gray
Write-Host ""

# ================================
# Localization
# ================================
# Auto-detected from Get-Culture, falls back to en-US.
# To add a new language: copy the en-US block, change the key, translate the values.
# Progress bars, log messages, summary labels, and HTML report headings are all localized.

$script:Strings = @{

    'en-US' = @{
        # Startup
        Started           = 'DeployWorkstation v5.6 Started'
        WingetRequired    = "Winget is required. Install 'App Installer' from the Microsoft Store."
        WingetFound       = 'Winget found'
        WingetMissing     = 'Winget not found on PATH.'
        ManagingSources   = 'Managing winget sources'
        ProgSources       = 'Managing Winget Sources'
        RemovingMsstore   = 'Removing msstore source (performance)'
        RefreshingSources = 'Refreshing winget source index'
        SourcesFailed     = 'Could not manage winget sources'

        # Phase names (console + progress bar)
        PhaseBloatware    = 'BLOATWARE REMOVAL'
        PhaseApps         = 'APP INSTALLATION'
        PhaseConfig       = 'SYSTEM CONFIGURATION'
        PhaseReporting    = 'GENERATING REPORT'
        StructuredReportSaved = 'Structured report saved'
        StructuredReportFailed = 'Could not save structured report'

        # Skip messages
        SkipBloatware     = 'Bloatware removal skipped (-SkipBloatwareRemoval).'
        SkipApps          = 'App installation skipped (-SkipAppInstall).'
        SkipConfig        = 'System configuration skipped (-SkipSystemConfig).'

        # Progress bar activity labels
        ProgOverall       = 'Deploying Workstation'
        ProgBloatware     = 'Removing Bloatware'
        ProgAppx          = 'Removing Appx Packages'
        ProgCaps          = 'Removing Windows Capabilities'
        ProgMcAfee        = 'Checking for McAfee'
        ProgApps          = 'Installing Applications'
        ProgConfig        = 'Configuring System'

        # Item-level actions / outcomes
        Checking          = 'Checking'
        NotFound          = 'Not found'
        Removing          = 'Removing'
        Removed           = 'Removed'
        RemoveExitCode    = 'Removal exit code'
        RemoveError       = 'Error removing'
        AppxRemoving      = 'Removing Appx'
        AppxProvRemoving  = 'Removing provisioned'
        NotInstalled      = 'Not installed'
        Installing        = 'Installing'
        InstallOK         = 'OK'
        AlreadyInstalled  = 'Already installed'
        InstallFail       = 'Failed'
        InstallError      = 'Error installing'
        CapRemoving       = 'Removing capability'
        CapError          = 'Error with capability'
        McAfeeNone        = 'No McAfee products found.'
        McAfeeFound       = 'Found'
        McAfeeNoStr       = 'No uninstall string'
        McAfeeUninstall   = 'Uninstalling'
        McAfeeRemoved     = 'Removed'
        McAfeeFailed      = 'Failed to uninstall'
        RegistryOK        = 'Registry OK'
        RegistryFail      = 'Registry FAIL'
        SysConfigDone     = 'System configuration complete.'

        # Summary labels
        SumTitle          = 'DEPLOYMENT SUMMARY'
        SumAppsOK         = 'Apps installed / skipped'
        SumAppsFail       = 'Apps failed'
        SumAppx           = 'Appx packages removed'
        SumCaps           = 'Capabilities removed'
        SumConfigOK       = 'Config keys applied'
        SumConfigFail     = 'Config keys failed'
        SumMcAfee         = 'McAfee products removed'

        # Completion
        Completed         = 'DeployWorkstation.ps1 Completed'
        SetupComplete     = 'Setup complete!'
        SetupFailed       = 'Setup failed - see log'
        PressEnter        = 'Press Enter to exit...'
        ReportSaved       = 'HTML report saved'
        ReportFail        = 'Failed to write HTML report'
        CriticalError     = 'CRITICAL ERROR'

        # Winget bootstrap
        WingetOld         = 'Winget outdated, updating'
        WingetBootstrap   = 'Installing App Installer (winget)'
        WingetBootOK      = 'App Installer installed successfully'
        WingetDeps        = 'Installing App Installer dependency'
        WingetDepsFail    = 'Could not download the App Installer dependencies'
        WingetProvisioned = 'App Installer provisioned for all users'
        WingetProvisionFail = 'Could not provision App Installer for all users'
        WingetBootFail    = 'Failed to install App Installer'
        WingetReRegister  = 'Attempting package re-registration'
        WingetDownload    = 'Downloading App Installer from Microsoft'

        # Reliability
        InstallRetrying   = 'Transient error, retrying'
        RebootToFinish    = 'Installed - restart required to finish'
        NotInstalledSkip  = 'Not installed on this machine, skipping'
        IdNotFound        = 'Package ID not found in winget source'
        IdChanged         = 'Package ID changed, using'
        IdCandidates      = 'Possible replacement IDs for'
        IdUnverified      = 'Could not verify package ID (winget source unreachable?) - attempting anyway'
        SumReboot         = '*** One or more installs require a RESTART to finish ***'
        SumAppsSkipped    = 'Apps skipped (not installed)'
        WingetCompat      = 'Could not upgrade winget - continuing in compatibility mode with'
        WingetRepair      = 'Attempting winget repair via Microsoft.WinGet.Client'
        AppxProtected     = 'Protected system package, cannot be removed'
        UninstallTimeout  = 'Uninstaller did not finish in time and was stopped'
        McAfeeHint        = 'If McAfee remains, use the McAfee Consumer Product Removal tool (MCPR)'
        CapWuUnavail      = 'Skipped - Windows Update not accessible on this system'
        HomeEditionNote   = 'Policy key written but has no effect on Windows Home edition'
        OneDriveOem       = 'OneDrive OEM binary removal'
        OneDriveOemFound  = 'Found OEM OneDrive binary'
        OneDriveOemDone   = 'OEM OneDrive uninstall completed'
        OneDriveOemNone   = 'No OEM OneDrive setup binary found'

        # Removal / compatibility (5.5)
        LegacyMode        = 'Legacy mode: winget needs Windows 10 1809 (build 17763) or later. App install/update is skipped; removal and configuration still run.'
        WingetUnavailable = 'Continuing without winget: app install/update is skipped; removal and configuration still run.'
        WingetSkipped     = 'Skipped - winget not available on this system'
        NotSupportedOs    = 'Not supported on this Windows version'
        WingetLeftAlone   = 'Left alone (not on the removal list)'
        WingetListUnreadable = 'winget found a match but could not read its package ID, so winget removed nothing'
        WingetIdAmbiguous = 'Not removed: this package ID does not point to exactly one matching app'
        AppxCurrentUser   = 'Removed for the current user only (this Windows version cannot remove for all users)'
        AppxNotPresent    = 'Not installed'
        PreventTitle      = 'Block sponsored app reinstalls'
        ProgPrevent       = 'Blocking Sponsored App Reinstalls'
        PreventHiveOK     = 'Sponsored app installs and suggestions turned off'
        PreventHiveFail   = 'Could not update user profile'
        PreventDefault    = 'Default profile (new users)'
        PolicyEntOnly     = 'Policy written, but Windows only honours it on Enterprise and Education'
        OneDriveNewUsers  = 'OneDrive auto-setup removed for new users'

        # HTML report additions
        HtmlEdition       = 'Edition'
        HtmlBuild         = 'Build'
        HtmlArch          = 'Architecture'

        # Progress - winget init & report steps
        ProgWingetCheck   = 'Checking Winget'
        ProgSourcesList   = 'Listing sources'
        ProgSourcesUpdate = 'Updating sources'
        ProgReportCollect = 'Collecting system info'
        ProgReportBuild   = 'Building report'
        ProgReportWrite   = 'Writing report file'

        # Update mode
        PhaseUpdate       = 'APP UPDATE'
        ProgUpdate        = 'Updating Applications'
        Updating          = 'Updating'
        UpdateOK          = 'Updated'
        AlreadyUpToDate   = 'Already up to date'
        UpdateFail        = 'Update failed'
        UpdateError       = 'Error updating'
        SumAppsUpdated    = 'Apps updated'
        SumAppsUpdateFail = 'App updates failed'

        # HTML report headings
        HtmlTitle         = 'DeployWorkstation Report'
        HtmlGenerated     = 'Generated'
        HtmlSysInfo       = 'System Information'
        HtmlSummary       = 'Summary'
        HtmlResults       = 'Detailed Results'
        HtmlEventLog      = 'Full Event Log (last 200 entries)'
        HtmlHostname      = 'Hostname'
        HtmlOS            = 'Operating System'
        HtmlCPU           = 'CPU'
        HtmlRAM           = 'RAM'
        HtmlUptime        = 'System Uptime'
        HtmlRunTime       = 'Script Run Time'
        HtmlVersion       = 'Script Version'
        HtmlTechnician    = 'Technician'
        HtmlItem          = 'Item'
        HtmlStatus        = 'Status'
        HtmlDetail        = 'Detail'
        HtmlTimestamp     = 'Timestamp'
        HtmlLevel         = 'Level'
        HtmlMessage       = 'Message'
        HtmlAppsOK        = 'Apps Installed / OK'
        HtmlAppsFail      = 'Apps Failed'
        HtmlAppxRemoved   = 'Appx Removed'
        HtmlCapsRemoved   = 'Capabilities Removed'
        HtmlConfigOK      = 'Config Keys Set'
        HtmlConfigFail    = 'Config Keys Failed'
        HtmlMcAfee        = 'McAfee Removed'
        HtmlAppsUpdated   = 'Apps Updated / OK'
        HtmlAppsUpdFail   = 'App Updates Failed'
        HtmlAppsSkipped   = 'Apps Skipped'
        HtmlHrs           = 'hrs'
    }

    'es-ES' = @{
        # Startup
        Started           = 'DeployWorkstation v5.6 Iniciado'
        WingetRequired    = "Se requiere Winget. Instale 'App Installer' desde Microsoft Store."
        WingetFound       = 'Winget encontrado'
        WingetMissing     = 'Winget no encontrado en el PATH.'
        ManagingSources   = 'Administrando fuentes de winget'
        ProgSources       = 'Administrando Fuentes de Winget'
        RemovingMsstore   = 'Eliminando fuente msstore (rendimiento)'
        RefreshingSources = 'Actualizando indice de fuentes winget'
        SourcesFailed     = 'No se pudieron administrar las fuentes de winget'

        # Phase names
        PhaseBloatware    = 'ELIMINACION DE SOFTWARE NO DESEADO'
        PhaseApps         = 'INSTALACION DE APLICACIONES'
        PhaseConfig       = 'CONFIGURACION DEL SISTEMA'
        PhaseReporting    = 'GENERANDO INFORME'
        StructuredReportSaved = 'Informe estructurado guardado'
        StructuredReportFailed = 'No se pudo guardar el informe estructurado'

        # Skip messages
        SkipBloatware     = 'Eliminacion de software omitida (-SkipBloatwareRemoval).'
        SkipApps          = 'Instalacion de aplicaciones omitida (-SkipAppInstall).'
        SkipConfig        = 'Configuracion del sistema omitida (-SkipSystemConfig).'

        # Progress bar activity labels
        ProgOverall       = 'Configurando Estacion de Trabajo'
        ProgBloatware     = 'Eliminando Software No Deseado'
        ProgAppx          = 'Eliminando Paquetes Appx'
        ProgCaps          = 'Eliminando Capacidades de Windows'
        ProgMcAfee        = 'Verificando McAfee'
        ProgApps          = 'Instalando Aplicaciones'
        ProgConfig        = 'Configurando Sistema'

        # Item-level actions / outcomes
        Checking          = 'Verificando'
        NotFound          = 'No encontrado'
        Removing          = 'Eliminando'
        Removed           = 'Eliminado'
        RemoveExitCode    = 'Codigo de salida de eliminacion'
        RemoveError       = 'Error al eliminar'
        AppxRemoving      = 'Eliminando Appx'
        AppxProvRemoving  = 'Eliminando paquete aprovisionado'
        NotInstalled      = 'No instalado'
        Installing        = 'Instalando'
        InstallOK         = 'OK'
        AlreadyInstalled  = 'Ya instalado'
        InstallFail       = 'Fallo'
        InstallError      = 'Error al instalar'
        CapRemoving       = 'Eliminando capacidad'
        CapError          = 'Error con capacidad'
        McAfeeNone        = 'No se encontraron productos McAfee.'
        McAfeeFound       = 'Encontrado'
        McAfeeNoStr       = 'Sin cadena de desinstalacion'
        McAfeeUninstall   = 'Desinstalando'
        McAfeeRemoved     = 'Eliminado'
        McAfeeFailed      = 'Error al desinstalar'
        RegistryOK        = 'Registro OK'
        RegistryFail      = 'Fallo de registro'
        SysConfigDone     = 'Configuracion del sistema completada.'

        # Summary labels
        SumTitle          = 'RESUMEN DE DESPLIEGUE'
        SumAppsOK         = 'Aplicaciones instaladas / omitidas'
        SumAppsFail       = 'Aplicaciones fallidas'
        SumAppx           = 'Paquetes Appx eliminados'
        SumCaps           = 'Capacidades eliminadas'
        SumConfigOK       = 'Claves de configuracion aplicadas'
        SumConfigFail     = 'Claves de configuracion fallidas'
        SumMcAfee         = 'Productos McAfee eliminados'

        # Completion
        Completed         = 'DeployWorkstation.ps1 Completado'
        SetupComplete     = 'Configuracion completada!'
        SetupFailed       = 'Configuracion fallida - ver registro'
        PressEnter        = 'Presione Enter para salir...'
        ReportSaved       = 'Informe HTML guardado'
        ReportFail        = 'Error al escribir el informe HTML'
        CriticalError     = 'ERROR CRITICO'

        # Winget bootstrap
        WingetOld         = 'Winget desactualizado, actualizando'
        WingetBootstrap   = 'Instalando App Installer (winget)'
        WingetBootOK      = 'App Installer instalado exitosamente'
        WingetDeps        = 'Instalando dependencia de App Installer'
        WingetDepsFail    = 'No se pudieron descargar las dependencias de App Installer'
        WingetProvisioned = 'App Installer aprovisionado para todos los usuarios'
        WingetProvisionFail = 'No se pudo aprovisionar App Installer para todos los usuarios'
        WingetBootFail    = 'Error al instalar App Installer'
        WingetReRegister  = 'Intentando re-registro del paquete'
        WingetDownload    = 'Descargando App Installer de Microsoft'

        # Reliability
        InstallRetrying   = 'Error transitorio, reintentando'
        RebootToFinish    = 'Instalado - se requiere reinicio para finalizar'
        NotInstalledSkip  = 'No instalado en este equipo, omitiendo'
        IdNotFound        = 'ID de paquete no encontrado en la fuente winget'
        IdChanged         = 'ID de paquete cambiado, usando'
        IdCandidates      = 'Posibles IDs de reemplazo para'
        IdUnverified      = 'No se pudo verificar el ID del paquete (fuente winget inaccesible?) - intentando de todos modos'
        SumReboot         = '*** Una o mas instalaciones requieren REINICIO para finalizar ***'
        SumAppsSkipped    = 'Aplicaciones omitidas (no instaladas)'
        WingetCompat      = 'No se pudo actualizar winget - continuando en modo de compatibilidad con'
        WingetRepair      = 'Intentando reparar winget mediante Microsoft.WinGet.Client'
        AppxProtected     = 'Paquete de sistema protegido, no se puede eliminar'
        UninstallTimeout  = 'El desinstalador no termino a tiempo y fue detenido'
        McAfeeHint        = 'Si McAfee permanece, use la herramienta McAfee Consumer Product Removal (MCPR)'
        CapWuUnavail      = 'Omitido - Windows Update no accesible en este sistema'
        HomeEditionNote   = 'Clave de politica escrita pero sin efecto en Windows Home'
        OneDriveOem       = 'Eliminacion de OneDrive OEM'
        OneDriveOemFound  = 'Binario OEM de OneDrive encontrado'
        OneDriveOemDone   = 'Desinstalacion de OneDrive OEM completada'
        OneDriveOemNone   = 'No se encontro binario de configuracion de OneDrive OEM'

        # Eliminacion / compatibilidad (5.5)
        LegacyMode        = 'Modo heredado: winget requiere Windows 10 1809 (compilacion 17763) o posterior. Se omite la instalacion/actualizacion de aplicaciones; la eliminacion y la configuracion continuan.'
        WingetUnavailable = 'Continuando sin winget: se omite la instalacion/actualizacion de aplicaciones; la eliminacion y la configuracion continuan.'
        WingetSkipped     = 'Omitido - winget no disponible en este sistema'
        NotSupportedOs    = 'No compatible con esta version de Windows'
        WingetLeftAlone   = 'Sin cambios (no esta en la lista de eliminacion)'
        WingetListUnreadable = 'winget encontro una coincidencia pero no pudo leer el ID del paquete, asi que winget no elimino nada'
        WingetIdAmbiguous = 'No eliminado: este ID de paquete no corresponde a una sola aplicacion'
        AppxCurrentUser   = 'Eliminado solo para el usuario actual (esta version de Windows no permite eliminar para todos)'
        AppxNotPresent    = 'No instalado'
        PreventTitle      = 'Bloquear reinstalacion de aplicaciones patrocinadas'
        ProgPrevent       = 'Bloqueando Aplicaciones Patrocinadas'
        PreventHiveOK     = 'Instalaciones y sugerencias de aplicaciones patrocinadas desactivadas'
        PreventHiveFail   = 'No se pudo actualizar el perfil de usuario'
        PreventDefault    = 'Perfil predeterminado (usuarios nuevos)'
        PolicyEntOnly     = 'Directiva escrita, pero Windows solo la aplica en Enterprise y Education'
        OneDriveNewUsers  = 'Configuracion automatica de OneDrive eliminada para usuarios nuevos'

        # HTML report additions
        HtmlEdition       = 'Edicion'
        HtmlBuild         = 'Version de Compilacion'
        HtmlArch          = 'Arquitectura'

        # Progress - winget init & report steps
        ProgWingetCheck   = 'Verificando Winget'
        ProgSourcesList   = 'Listando fuentes'
        ProgSourcesUpdate = 'Actualizando fuentes'
        ProgReportCollect = 'Recopilando informacion del sistema'
        ProgReportBuild   = 'Construyendo informe'
        ProgReportWrite   = 'Escribiendo archivo de informe'

        # Update mode
        PhaseUpdate       = 'ACTUALIZACION DE APLICACIONES'
        ProgUpdate        = 'Actualizando Aplicaciones'
        Updating          = 'Actualizando'
        UpdateOK          = 'Actualizado'
        AlreadyUpToDate   = 'Ya esta actualizado'
        UpdateFail        = 'Error en actualizacion'
        UpdateError       = 'Error al actualizar'
        SumAppsUpdated    = 'Aplicaciones actualizadas'
        SumAppsUpdateFail = 'Actualizaciones fallidas'

        # HTML report headings
        HtmlTitle         = 'Informe de DeployWorkstation'
        HtmlGenerated     = 'Generado'
        HtmlSysInfo       = 'Informacion del Sistema'
        HtmlSummary       = 'Resumen'
        HtmlResults       = 'Resultados Detallados'
        HtmlEventLog      = 'Registro de Eventos (ultimas 200 entradas)'
        HtmlHostname      = 'Nombre de Host'
        HtmlOS            = 'Sistema Operativo'
        HtmlCPU           = 'Procesador'
        HtmlRAM           = 'Memoria RAM'
        HtmlUptime        = 'Tiempo de Actividad'
        HtmlRunTime       = 'Tiempo de Ejecucion'
        HtmlVersion       = 'Version del Script'
        HtmlTechnician    = 'Tecnico'
        HtmlItem          = 'Elemento'
        HtmlStatus        = 'Estado'
        HtmlDetail        = 'Detalle'
        HtmlTimestamp     = 'Marca de Tiempo'
        HtmlLevel         = 'Nivel'
        HtmlMessage       = 'Mensaje'
        HtmlAppsOK        = 'Aplicaciones Instaladas / OK'
        HtmlAppsFail      = 'Aplicaciones Fallidas'
        HtmlAppxRemoved   = 'Appx Eliminados'
        HtmlCapsRemoved   = 'Capacidades Eliminadas'
        HtmlConfigOK      = 'Claves de Config. Aplicadas'
        HtmlConfigFail    = 'Claves de Config. Fallidas'
        HtmlMcAfee        = 'McAfee Eliminados'
        HtmlAppsUpdated   = 'Aplicaciones Actualizadas / OK'
        HtmlAppsUpdFail   = 'Actualizaciones Fallidas'
        HtmlAppsSkipped   = 'Aplicaciones Omitidas'
        HtmlHrs           = 'hrs'
    }
}

# Resolve active language - exact match first, then primary tag, then en-US fallback
$culture      = (Get-Culture).Name          # e.g. 'es-ES', 'en-US'
$primaryTag   = $culture.Split('-')[0]      # e.g. 'es', 'en'
$resolvedLang = if ($script:Strings.ContainsKey($culture)) {
                    $culture
                } else {
                    $tagMatch = $script:Strings.Keys |
                                Where-Object { $_ -match "^$primaryTag-" } |
                                Select-Object -First 1
                    if ($tagMatch) { $tagMatch } else { 'en-US' }
                }
$script:Lang  = $script:Strings[$resolvedLang]

# T() - short translate helper used throughout the script
function T {
    param([string]$Key)
    if ($script:Lang.ContainsKey($Key)) { return $script:Lang[$Key] }
    return $Key   # fall back to the key name itself if missing
}

# ConvertTo-HtmlSafe - encodes special chars so exception messages / paths
# don't break the HTML report structure
function ConvertTo-HtmlSafe {
    param([string]$Text)
    if (-not $Text) { return '' }
    $Text -replace '&','&amp;' -replace '<','&lt;' -replace '>','&gt;' -replace '"','&quot;'
}

# ================================
# Logging
# ================================

$script:EventLog = [System.Collections.Generic.List[hashtable]]::new()

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO','WARN','ERROR','SUCCESS','SECTION')]
        [string]$Level = 'INFO'
    )
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $logEntry  = "[$timestamp] [$Level] $Message"

    $color = switch ($Level) {
        'WARN'    { 'Yellow' }
        'ERROR'   { 'Red'    }
        'SUCCESS' { 'Green'  }
        'SECTION' { 'Cyan'   }
        default   { 'Gray'   }
    }
    Write-Host $logEntry -ForegroundColor $color
    # Never let a log-file hiccup (USB pulled, AV lock) interrupt the deployment
    Add-Content -Path $LogPath -Value $logEntry -Encoding UTF8 -ErrorAction SilentlyContinue
    $script:EventLog.Add(@{ Timestamp = $timestamp; Level = $Level; Message = $Message })
}

# ================================
# Progress Bar Helpers
# ================================
# Two-tier layout:
#   ID 0 - overall deployment (phases, shown as % complete)
#   ID 1 - current phase items (child bar, shown as current item name)

function Set-OverallProgress {
    param(
        [string]$Status,
        [int]   $Percent
    )
    Write-Progress -Id 0 -Activity (T 'ProgOverall') -Status $Status -PercentComplete $Percent
}

function Set-PhaseProgress {
    param(
        [string]$Activity,
        [string]$Status,
        [int]   $Current,
        [int]   $Total
    )
    $pct = if ($Total -gt 0) { [int](($Current / $Total) * 100) } else { 0 }
    Write-Progress -Id 1 -ParentId 0 -Activity $Activity -Status $Status -PercentComplete $pct
}

function Clear-PhaseProgress {
    Write-Progress -Id 1 -Activity ' ' -Completed
}

# ================================
# Summary Counters & Results
# ================================

$script:Summary = @{
    AppsInstalled       = 0
    AppsFailed          = 0
    AppsSkipped         = 0
    AppsUpdated         = 0
    AppsUpdateFailed    = 0
    RebootNeeded        = $false
    AppxRemoved         = 0
    CapabilitiesRemoved = 0
    McAfeeRemoved       = 0
    HardeningApplied    = 0
    HardeningFailed     = 0
}

$script:Results = [System.Collections.Generic.List[hashtable]]::new()

# Update mode replaces the install phase, so summaries show update counters instead
$script:UpdateMode = [bool]($UpdateApps -and -not $SkipAppInstall)

# Applications managed by DeployWorkstation - used by both Install-StandardApps and Update-InstalledApps
#   Id        : primary winget package ID (verified against the winget source at run time)
#   Name      : display name (also used as the winget search term if all IDs fail to resolve)
#   Fallbacks : optional list of alternate IDs tried in order when the primary ID
#               no longer exists in the winget source (IDs get renamed/retired over time)
$script:ManagedApps = @(
    # ---- Security & Maintenance ----
    @{ Id = 'Malwarebytes.Malwarebytes';          Name = 'Malwarebytes'                  },
    @{ Id = 'BleachBit.BleachBit';                Name = 'BleachBit'                     },

    # ---- Browsers & Productivity ----
    @{ Id = 'Google.Chrome';                      Name = 'Google Chrome'
       Fallbacks = @('Google.Chrome.EXE')                                                },
    @{ Id = 'Adobe.Acrobat.Reader.64-bit';        Name = 'Adobe Acrobat Reader (64-bit)' },
    @{ Id = '7zip.7zip';                          Name = '7-Zip'                         },
    @{ Id = 'VideoLAN.VLC';                       Name = 'VLC Media Player'              },

    # ---- .NET Runtimes ----
    # NOTE: 'Microsoft.DotNet.Framework.4.8' was never a valid winget ID (it always
    # returns 0x8A150014 NO_APPLICATIONS_FOUND). The runtime package is
    # 'Microsoft.DotNet.Framework.Runtime' (currently 4.8.1). .NET Fx 4.8 also ships
    # in-box on Win10 1903+ and all Win11, so on modern builds this resolves to a no-op.
    @{ Id = 'Microsoft.DotNet.Framework.Runtime';  Name = '.NET Framework Runtime'
       Fallbacks = @('Microsoft.DotNet.Framework.DeveloperPack_4')                       },
    @{ Id = 'Microsoft.DotNet.DesktopRuntime.8';   Name = '.NET 8 Desktop Runtime'
       Fallbacks = @('Microsoft.DotNet.DesktopRuntime.8.x64')                            },
    @{ Id = 'Microsoft.DotNet.DesktopRuntime.10';  Name = '.NET 10 Desktop Runtime'
       Fallbacks = @('Microsoft.DotNet.DesktopRuntime.10.x64')                           },

    # ---- Visual C++ Redistributables ----
    @{ Id = 'Microsoft.VCRedist.2015+.x64';       Name = 'VC++ 2015-2022 Redist (x64)'  },
    @{ Id = 'Microsoft.VCRedist.2015+.x86';       Name = 'VC++ 2015-2022 Redist (x86)'  }
)

function Add-Result {
    param(
        [string]$Section,
        [string]$Item,
        [ValidateSet('OK','SKIPPED','WARN','FAILED')]
        [string]$Status,
        [string]$Detail = ''
    )
    $script:Results.Add(@{
        Section = $Section
        Item    = $Item
        Status  = $Status
        Detail  = $Detail
    })
}

# Cache OS info once - used for edition-aware behavior throughout the script
$script:OsInfo  = Get-CimInstance Win32_OperatingSystem
$script:OsBuild = [int]$script:OsInfo.BuildNumber

# The build number alone does not say which release (21H2/22H2 and 23H2/24H2/25H2 share builds
# through enablement packages) or which cumulative update a machine is on, so record the release
# name, the update revision (UBR) and the architecture as well.
$script:OsDisplayVersion = ''
$script:OsUbr            = 0
try {
    $cv = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -ErrorAction Stop
    # DisplayVersion arrived with Windows 10 20H2; earlier builds only have ReleaseId (1909, 2004...)
    $script:OsDisplayVersion = if ($cv.DisplayVersion) { [string]$cv.DisplayVersion } elseif ($cv.ReleaseId) { [string]$cv.ReleaseId } else { '' }
    if ($null -ne $cv.UBR) { $script:OsUbr = [int]$cv.UBR }
} catch { }

function Get-OsArchitecture {
    # Win32_Processor reports the real CPU even when this PowerShell runs under x64 emulation on an
    # ARM64 PC (PROCESSOR_ARCHITECTURE then says AMD64). Architecture 12 = ARM64, 9 = x64, 0 = x86.
    try {
        $arch = [int](Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1).Architecture
        if ($arch -eq 12) { return 'arm64' }
    } catch { }
    if ([Environment]::Is64BitOperatingSystem) { return 'x64' }
    return 'x86'
}
$script:OsArch      = Get-OsArchitecture
$script:OsBuildFull = if ($script:OsUbr -gt 0) { "$($script:OsBuild).$($script:OsUbr)" } else { "$($script:OsBuild)" }

# EditionID is not localized (the Caption is: 'Famille', 'Hogar', 'Startseite'...), so prefer it.
# Home editions report Core / CoreN / CoreSingleLanguage (Windows 7: HomeBasic / HomePremium).
$script:EditionId = ''
try {
    $script:EditionId = [string](Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name EditionID -ErrorAction Stop).EditionID
} catch { }
$script:IsHome = if ($script:EditionId) { $script:EditionId -like 'Core*' -or $script:EditionId -like 'Home*' }
                 else                   { $script:OsInfo.Caption -match '\bHome\b' }
# Editions that honour the consumer-experience policies (Policy CSP Experience: Enterprise,
# Education and IoT Enterprise - not Pro, Pro Education or Home)
$script:IsEnterpriseClass = $script:EditionId -match '^(Enterprise|Education|IoTEnterprise)'

# winget is only supported on Windows 10 1809 (build 17763) and later. Older systems run in
# legacy mode: bloatware removal and configuration still run, app install/update is skipped.
$script:WingetMinBuild  = 17763
$script:LegacyOs        = $script:OsBuild -lt $script:WingetMinBuild
$script:WingetAvailable = $false

Write-Log "===== $(T 'Started') =====" -Level 'SECTION'
Write-Log "PowerShell  : $($PSVersionTable.PSVersion)"
Write-Log "OS          : $($script:OsInfo.Caption) (Build $script:OsBuildFull)"
Write-Log "Release     : $(if ($script:OsDisplayVersion) { $script:OsDisplayVersion } else { 'unknown' })"
Write-Log "Architecture: $script:OsArch"
Write-Log "Edition     : $(if ($script:EditionId) { $script:EditionId } else { 'unknown' })"
Write-Log "Hostname    : $env:COMPUTERNAME"
Write-Log "Language    : $resolvedLang"
Write-Log "Log file    : $LogPath"
Write-Log "HTML report : $ReportPath"

# ================================
# Helper Functions
# ================================

function Set-RegistryValue {
    param(
        [string]$Path,
        [string]$Name,
        [int]   $Value,
        [string]$Section
    )
    if (-not $Section) { $Section = T 'PhaseConfig' }
    try {
        if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
        Set-ItemProperty -Path $Path -Name $Name -Value $Value -Type DWord -Force -ErrorAction Stop
        Write-Log "$(T 'RegistryOK'): $Path\$Name = $Value" -Level 'SUCCESS'
        Add-Result -Section $Section -Item $Name -Status 'OK' -Detail "$Path = $Value"
        $script:Summary.HardeningApplied++
    }
    catch {
        Write-Log "$(T 'RegistryFail'): $Path\$Name - $($_.Exception.Message)" -Level 'WARN'
        Add-Result -Section $Section -Item $Name -Status 'WARN' -Detail $_.Exception.Message
        $script:Summary.HardeningFailed++
    }
}

# ================================
# Winget Management
# ================================

# Minimum winget version for the flags this script relies on
# (--disable-interactivity and --include-unknown arrived in winget 1.4)
$script:WingetMinVersion = [Version]'1.4.0'

# $false only when bootstrap could not bring winget up to $WingetMinVersion -
# the newer flags are then left off so an old winget still works
$script:WingetModern = $true

function Get-WingetVersionString {
    $out = winget --version 2>$null
    ((@($out) | Where-Object { "$_" -match '\d+\.\d+' } | Select-Object -Last 1) -replace '[^\d\.]', '').Trim('.')
}

function Test-WingetVersionOk {
    param([string]$VersionString)
    try   { return ([Version]$VersionString -ge $script:WingetMinVersion) }
    catch { return $true }   # unparsable version string - assume current
}

function Add-WingetFromPackage {
    # The `winget` command is a per-user alias. When the script runs under a different admin
    # account than the one that first signed in (or before App Installer has registered for
    # this user) the alias is missing although App Installer is installed. In that case run
    # winget.exe straight from the App Installer package folder.
    if (Get-Command winget -ErrorAction SilentlyContinue) { return $true }
    if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) { return $false }
    try {
        $pkg = Get-AppxPackage -AllUsers -Name 'Microsoft.DesktopAppInstaller' -ErrorAction Stop |
               Where-Object { $_.InstallLocation -and (Test-Path (Join-Path $_.InstallLocation 'winget.exe')) } |
               Sort-Object { [Version]$_.Version } -Descending |
               Select-Object -First 1
        if ($pkg) {
            $exe = Join-Path $pkg.InstallLocation 'winget.exe'
            Set-Alias -Name winget -Value $exe -Scope Script
            Write-Log "$(T 'WingetFound'): $exe"
            return $true
        }
    }
    catch {
        Write-Log "App Installer package lookup failed: $($_.Exception.Message)" -Level 'WARN'
    }
    return $false
}

function Test-WingetReady {
    # The App Installer alias folder can be missing from PATH in an elevated session
    $aliasDir = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    if (-not (Get-Command winget -ErrorAction SilentlyContinue) -and
        (Test-Path $aliasDir) -and ($env:Path -notlike "*$aliasDir*")) {
        $env:Path = "$env:Path;$aliasDir"
    }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { $null = Add-WingetFromPackage }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) { return $false }

    $ver = Get-WingetVersionString
    if (Test-WingetVersionOk -VersionString $ver) {
        Write-Log "$(T 'WingetFound'): v$ver"
        return $true
    }
    return $false
}

function Get-WingetCompatArgs {
    param([ValidateSet('install','upgrade','uninstall')][string]$Verb)
    if (-not $script:WingetModern) { return @() }
    if ($Verb -eq 'upgrade') { return @('--include-unknown', '--disable-interactivity') }
    return @('--disable-interactivity')
}

function Save-WebFile {
    param([string]$Uri, [string]$Path)
    # Prefer BITS (handles resume on slow/interrupted connections); fall back to WebClient, since
    # BITS can refuse to run in some non-interactive sessions
    if (Get-Command Start-BitsTransfer -ErrorAction SilentlyContinue) {
        try {
            Start-BitsTransfer -Source $Uri -Destination $Path -ErrorAction Stop
            return
        }
        catch { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue }
    }
    (New-Object System.Net.WebClient).DownloadFile($Uri, $Path)
}

function Install-WingetIfNeeded {
    Set-PhaseProgress -Activity (T 'ProgWingetCheck') -Status (T 'Checking') -Current 1 -Total 4

    # --- Check existing winget (per-user alias, else the App Installer package folder) ---
    $null = Add-WingetFromPackage
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $rawVer = Get-WingetVersionString
        if (Test-WingetVersionOk -VersionString $rawVer) {
            Write-Log "$(T 'WingetFound'): v$rawVer"
            Clear-PhaseProgress
            return $true
        }
        Write-Log "$(T 'WingetOld'): v$rawVer (minimum $($script:WingetMinVersion))" -Level 'WARN'
    } else {
        Write-Log (T 'WingetMissing') -Level 'WARN'
    }

    Write-Log "$(T 'WingetBootstrap')..." -Level 'SECTION'

    # Older Win10 builds default to TLS 1.0/1.1, which Microsoft download endpoints reject
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch {}

    # --- Bootstrap Step 1: re-register existing package (works on most OEM builds) ---
    Set-PhaseProgress -Activity (T 'ProgWingetCheck') -Status (T 'WingetReRegister') -Current 2 -Total 4
    try {
        Write-Log (T 'WingetReRegister')
        Add-AppxPackage -RegisterByFamilyName -MainPackage 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe' -ErrorAction Stop
        Start-Sleep -Seconds 3
        # Re-registering only restores the version already on disk, so verify it is new enough
        if (Test-WingetReady) {
            Write-Log (T 'WingetBootOK') -Level 'SUCCESS'
            Clear-PhaseProgress
            return $true
        }
        Write-Log 'Re-registration did not produce a winget at the minimum version' -Level 'WARN'
    }
    catch {
        Write-Log "Re-registration failed: $($_.Exception.Message)" -Level 'WARN'
    }

    # --- Bootstrap Step 2: App Installer from the winget release, with its dependencies ---
    # Fresh 21H2/22H2 and LTSC images can lack the VCLibs / Windows App Runtime frameworks App Installer
    # needs, and Add-AppxPackage then fails. Each winget release publishes them beside the bundle in
    # DesktopAppInstaller_Dependencies.zip (x64\, arm64\ and x86\ folders), plus a license file that
    # Add-AppxProvisionedPackage uses to provision App Installer for every user on the machine.
    Set-PhaseProgress -Activity (T 'ProgWingetCheck') -Status (T 'WingetDownload') -Current 3 -Total 4
    $releaseBase = 'https://github.com/microsoft/winget-cli/releases/latest/download'
    $workDir     = Join-Path $env:TEMP ('DW_winget_' + [guid]::NewGuid().ToString('N'))
    try {
        Write-Log (T 'WingetDownload')
        New-Item -Path $workDir -ItemType Directory -Force -ErrorAction Stop | Out-Null
        $bundle = Join-Path $workDir 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle'
        Save-WebFile -Uri "$releaseBase/Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle" -Path $bundle

        # Dependencies for this machine's architecture
        $depPaths = @()
        try {
            $depsZip = Join-Path $workDir 'DesktopAppInstaller_Dependencies.zip'
            Save-WebFile -Uri "$releaseBase/DesktopAppInstaller_Dependencies.zip" -Path $depsZip
            Expand-Archive -LiteralPath $depsZip -DestinationPath (Join-Path $workDir 'deps') -Force -ErrorAction Stop
            $depPaths = @(Get-ChildItem -Path (Join-Path $workDir "deps\$script:OsArch") -Filter '*.appx' -File -ErrorAction Stop |
                          ForEach-Object { $_.FullName })
        }
        catch {
            Write-Log "$(T 'WingetDepsFail'): $($_.Exception.Message)" -Level 'WARN'
        }
        foreach ($dep in $depPaths) {
            Write-Log "$(T 'WingetDeps'): $(Split-Path $dep -Leaf)"
            # An equal or newer framework that is already installed is fine - carry on
            try   { Add-AppxPackage -Path $dep -ErrorAction Stop }
            catch { Write-Log "  $(Split-Path $dep -Leaf): $($_.Exception.Message)" }
        }

        Add-AppxPackage -Path $bundle -ForceApplicationShutdown -ErrorAction Stop

        # Provision for all users, so accounts that sign in later get winget too. The license file
        # name changes with each release (<hash>_License1.xml), so it is looked up in the release.
        if (Get-Command Add-AppxProvisionedPackage -ErrorAction SilentlyContinue) {
            $license = $null
            try {
                $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/microsoft/winget-cli/releases/latest' -UseBasicParsing -ErrorAction Stop
                $asset   = @($release.assets | Where-Object { $_.name -like '*_License1.xml' }) | Select-Object -First 1
                if ($asset -and "$($asset.browser_download_url)" -like 'https://github.com/microsoft/winget-cli/releases/download/*') {
                    $license = Join-Path $workDir 'License1.xml'
                    Save-WebFile -Uri $asset.browser_download_url -Path $license
                }
            }
            catch { $license = $null }
            $provParams = @{ Online = $true; PackagePath = $bundle; ErrorAction = 'Stop' }
            if ($depPaths.Count -gt 0) { $provParams.DependencyPackagePath = $depPaths }
            if ($license) { $provParams.LicensePath = $license } else { $provParams.SkipLicense = $true }
            try {
                Add-AppxProvisionedPackage @provParams | Out-Null
                Write-Log (T 'WingetProvisioned') -Level 'SUCCESS'
            }
            catch {
                Write-Log "$(T 'WingetProvisionFail'): $($_.Exception.Message)" -Level 'WARN'
            }
        }

        Start-Sleep -Seconds 3
        if (Test-WingetReady) {
            Write-Log (T 'WingetBootOK') -Level 'SUCCESS'
            Clear-PhaseProgress
            return $true
        }
        Write-Log 'App Installer bundle installed, but winget is still below the minimum version' -Level 'WARN'
    }
    catch {
        Write-Log "$(T 'WingetBootFail'): $($_.Exception.Message)" -Level 'WARN'
    }
    finally {
        Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
    }

    # --- Bootstrap Step 3: Microsoft's repair cmdlet from PSGallery (installs the dependencies itself;
    #     the fallback when GitHub is blocked or Step 2 fails) ---
    Set-PhaseProgress -Activity (T 'ProgWingetCheck') -Status (T 'WingetRepair') -Current 4 -Total 4
    try {
        Write-Log (T 'WingetRepair')
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -ErrorAction Stop | Out-Null
        if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client)) {
            Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Force -ErrorAction Stop
        }
        Import-Module Microsoft.WinGet.Client -ErrorAction Stop
        $repairParams = @{ ErrorAction = 'Stop' }
        if ((Get-Command Repair-WinGetPackageManager -ErrorAction Stop).Parameters.ContainsKey('AllUsers')) {
            $repairParams.AllUsers = $true
        }
        Repair-WinGetPackageManager @repairParams | Out-Null
        Start-Sleep -Seconds 3
        if (Test-WingetReady) {
            Write-Log (T 'WingetBootOK') -Level 'SUCCESS'
            Clear-PhaseProgress
            return $true
        }
    }
    catch {
        Write-Log "$(T 'WingetBootFail'): $($_.Exception.Message)" -Level 'WARN'
    }

    Clear-PhaseProgress

    # An older winget is still far better than aborting the whole run
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        $script:WingetModern = $false
        Write-Log "$(T 'WingetCompat') v$(Get-WingetVersionString)" -Level 'WARN'
        return $true
    }

    Write-Log (T 'WingetBootFail') -Level 'ERROR'
    return $false
}

function Initialize-WingetSources {
    Write-Log (T 'ManagingSources')
    try {
        Set-PhaseProgress -Activity (T 'ProgSources') -Status (T 'ProgSourcesList') -Current 1 -Total 2
        $sources = winget source list 2>$null

        if ($sources -match 'msstore') {
            # msstore present - extend to 3 steps
            Set-PhaseProgress -Activity (T 'ProgSources') -Status (T 'RemovingMsstore') -Current 2 -Total 3
            Write-Log (T 'RemovingMsstore')
            winget source remove --name msstore 2>$null | Out-Null
            Set-PhaseProgress -Activity (T 'ProgSources') -Status (T 'ProgSourcesUpdate') -Current 3 -Total 3
        } else {
            Set-PhaseProgress -Activity (T 'ProgSources') -Status (T 'ProgSourcesUpdate') -Current 2 -Total 2
        }

        Write-Log (T 'RefreshingSources')
        winget source update --name winget 2>$null | Out-Null
    }
    catch {
        Write-Log "$(T 'SourcesFailed'): $($_.Exception.Message)" -Level 'WARN'
    }
    finally {
        Clear-PhaseProgress
    }
}

# ================================
# Winget Exit Codes & Package ID Resolution
# ================================

# Codes that mean "package is effectively present" - count as success
$script:WingetOkCodes = @(
    -1978335189,  # 0x8A15002B UPDATE_NOT_APPLICABLE (already installed / no applicable upgrade)
    -1978334963,  # 0x8A15010D INSTALL_ALREADY_INSTALLED (another version already installed)
    -1978334962   # 0x8A15010E INSTALL_DOWNGRADE (a HIGHER version is already installed)
)

# Success, but Windows needs a restart to finish - count as success + flag reboot
$script:WingetRebootOkCodes = @(
    -1978334967,  # 0x8A150109 INSTALL_REBOOT_REQUIRED_TO_FINISH
    -1978334965   # 0x8A15010B INSTALL_REBOOT_INITIATED
)

# Genuinely transient - worth retrying after a delay
# (NOTE: 0x8A150109/0x8A15010A are REBOOT codes, not network codes - pre-5.3
#  versions retried them as "network errors", masking the real condition)
$script:WingetTransientCodes = @(
    -1978334969,  # 0x8A150107 INSTALL_NO_NETWORK
    -1978334974,  # 0x8A150102 INSTALL_IN_PROGRESS (another installer is running - common right after OOBE)
    -1978335224,  # 0x8A150008 DOWNLOAD_FAILED
    -1978335215,  # 0x8A150011 INSTALLER_HASH_MISMATCH (often a stale manifest/CDN race - refresh + retry once)
    -2147012894,  # 0x80072EE2 WinHTTP timeout
    -2147012887,  # 0x80072EE9 connection reset by peer
    -2147012873,  # 0x80072EF7 DNS name not resolved
    -2147012867,  # 0x80072EFD connection refused
    -2147012889   # 0x80072EE7 InternetOpenUrl failed / WinHTTP unknown error
)

# Package ID missing from source - triggers ID re-resolution, never a retry
$script:WingetNotFoundCode = -1978335212   # 0x8A150014 NO_APPLICATIONS_FOUND

# Another install holds the Windows Installer lock - wait longer than a network blip before retrying
$script:WingetInstallInProgressCode = -1978334974   # 0x8A150102

function Format-WingetExitCode {
    param([int]$ExitCode)
    '0x{0:X8}' -f ($ExitCode -band 0xFFFFFFFFL)
}

function Get-WingetFailReason {
    param([int]$ExitCode)
    switch ($ExitCode) {
        -1978335224 { 'Installer download failed (all retries exhausted)'                 }  # 0x8A150008
        -1978335215 { 'Installer hash mismatch - manifest may be stale; check proxy/AV'  }  # 0x8A150011
        -1978335212 { 'Package not found in winget source (ID may have changed)'          }  # 0x8A150014
        -1978335211 { 'Multiple installed packages match this name'                       }  # 0x8A150015
        -1978334975 { 'Application is running - close it and retry'                       }  # 0x8A150101
        -1978334974 { 'Another installation is in progress (all retries exhausted)'       }  # 0x8A150102
        -1978334961 { 'Installer blocked by security policy'                              }  # 0x8A15010F
        -1978334960 { 'A dependency failed to install'                                    }  # 0x8A150110
        -1978334959 { 'Application is in use - close it and retry'                        }  # 0x8A150111
        -1978334966 { 'Windows must be restarted before this app can install'             }  # 0x8A15010A
        -1978334971 { 'Disk full'                                                         }  # 0x8A150105
        -1978334969 { 'Network failure -no connectivity (all retries exhausted)'         }  # 0x8A150107
        -1978334955 { 'Installer returned a custom error - see winget log'                }  # 0x8A150115
        -2147012894 { 'Network failure -timed out (all retries exhausted)'               }  # 0x80072EE2
        -2147012887 { 'Network failure -connection reset (all retries exhausted)'        }  # 0x80072EE9
        -2147012873 { 'Network failure -DNS not resolved (all retries exhausted)'        }  # 0x80072EF7
        -2147012867 { 'Network failure -connection refused (all retries exhausted)'      }  # 0x80072EFD
        -2147012889 { 'Network failure -WinHTTP error (all retries exhausted)'           }  # 0x80072EE7
        default     { "Exit code $ExitCode ($(Format-WingetExitCode $ExitCode))"         }
    }
}

# Cache so install + update runs don't re-resolve the same app twice
$script:ResolvedIds = @{}

function Get-WingetIdStatus {
    # Returns the `winget show` exit code: 0 = exists, $script:WingetNotFoundCode = missing,
    # anything else = could not check (offline, source error, ...)
    param([string]$Id)
    $null = winget show --id $Id --exact --source winget --accept-source-agreements 2>&1
    return [int]$LASTEXITCODE
}

function Test-WingetIdExists {
    param([string]$Id)
    return ((Get-WingetIdStatus -Id $Id) -eq 0)
}

function Resolve-WingetPackageId {
    <#
        Returns a usable winget package ID for an app entry, or $null.
        Order: cached result -> primary Id -> each Fallback Id -> winget search by Name.
        A search hit is auto-selected only when it is unambiguous (exactly one
        candidate ID); otherwise candidates are logged for manual list maintenance.
    #>
    param([hashtable]$App)

    if ($script:ResolvedIds.ContainsKey($App.Id)) { return $script:ResolvedIds[$App.Id] }

    # 1) Primary ID
    $primaryCode = Get-WingetIdStatus -Id $App.Id
    if ($primaryCode -eq 0) {
        $script:ResolvedIds[$App.Id] = $App.Id
        return $App.Id
    }
    if ($primaryCode -eq $script:WingetNotFoundCode) {
        Write-Log "$(T 'IdNotFound'): $($App.Id)" -Level 'WARN'
    }

    # 2) Known fallback IDs
    foreach ($alt in @($App.Fallbacks)) {
        if (-not $alt) { continue }
        if (Test-WingetIdExists -Id $alt) {
            Write-Log "$(T 'IdChanged'): $($App.Id) -> $alt" -Level 'WARN'
            $script:ResolvedIds[$App.Id] = $alt
            return $alt
        }
    }

    # 3) Last resort: search the winget source by display name and parse candidate IDs.
    #    winget's table output is locale/width dependent, so instead of column slicing
    #    we harvest tokens that look like package IDs (publisher.product[.suffix]).
    try {
        $searchOut = winget search "$($App.Name)" --source winget --accept-source-agreements 2>&1
        $candidates = @(
            $searchOut |
                ForEach-Object { [regex]::Matches("$_", '(?<=\s|^)([A-Za-z0-9+][\w+.-]*\.[\w+.-]*[A-Za-z0-9+])(?=\s|$)') } |
                ForEach-Object { $_.Groups[1].Value } |
                Where-Object { $_ -notmatch '^\d+(\.\d+)+$' } |     # drop bare version numbers
                Select-Object -Unique
        )
    } catch { $candidates = @() }

    if ($candidates.Count -eq 1) {
        # Unambiguous - verify and adopt it
        if (Test-WingetIdExists -Id $candidates[0]) {
            Write-Log "$(T 'IdChanged'): $($App.Id) -> $($candidates[0]) (via winget search)" -Level 'WARN'
            $script:ResolvedIds[$App.Id] = $candidates[0]
            return $candidates[0]
        }
    } elseif ($candidates.Count -gt 1) {
        Write-Log "$(T 'IdCandidates') '$($App.Name)': $($candidates -join ', ')" -Level 'WARN'
    }

    # The primary ID was never confirmed missing - `winget show` itself failed (offline, source
    # error). Hand back the primary ID uncached so the install reports the real error and gets
    # the transient-error retries, instead of a misleading "ID not found".
    if ($primaryCode -ne $script:WingetNotFoundCode) {
        Write-Log "$(T 'IdUnverified'): $($App.Id) [$(Format-WingetExitCode $primaryCode)]" -Level 'WARN'
        return $App.Id
    }

    $script:ResolvedIds[$App.Id] = $null
    return $null
}

function Invoke-WingetWithRetry {
    <#
        Runs winget with the given arguments, retrying transient failures.
        Returns @{ ExitCode; Output }. Codes in -StopCodes end the loop immediately.
    #>
    param(
        [string[]]$Arguments,
        [string]  $AppName,
        [int[]]   $StopCodes     = @(),
        [int]     $MaxRetries    = 2,
        [int]     $RetryDelaySec = 10
    )

    $attempt = 0
    do {
        $attempt++
        $output   = & winget @Arguments 2>&1
        $exitCode = [int]$LASTEXITCODE

        if ($exitCode -eq 0 -or
            $exitCode -in $StopCodes -or
            $exitCode -in $script:WingetOkCodes -or
            $exitCode -in $script:WingetRebootOkCodes) { break }

        if ($attempt -le $MaxRetries -and $exitCode -in $script:WingetTransientCodes) {
            Write-Log "$(T 'InstallRetrying') ($attempt/$MaxRetries): $AppName [exit $exitCode]" -Level 'WARN'
            # Hash mismatches are often a stale local manifest cache - refresh before retrying
            if ($exitCode -eq -1978335215) { winget source update --name winget 2>$null | Out-Null }
            $delay = if ($exitCode -eq $script:WingetInstallInProgressCode) { $RetryDelaySec * 3 } else { $RetryDelaySec }
            Start-Sleep -Seconds $delay
        } else {
            break
        }
    } while ($true)

    return @{ ExitCode = $exitCode; Output = $output }
}

function Write-WingetDiagnostics {
    # Log the last clean lines of winget output - strip progress-bar/spinner noise
    param($Output)
    $diagLines = (@($Output) | Where-Object { "$_".Trim() }) | Select-Object -Last 8
    foreach ($line in $diagLines) {
        $clean = ("$line" -replace '[^ -~]', '').Trim()
        if ($clean.Length -lt 8)          { continue }  # spinner chars: \|/-
        if ($clean -match '^[\|/\-]+$')  { continue }  # pure spinner frame
        if ($clean -match '^\s*\d+\s*MB') { continue }  # "141 MB / 143 MB" lines
        Write-Log "  $clean" -Level 'WARN'
    }
}

# ================================
# Bloatware Removal
# ================================

# Store (Appx) packages removed for every user and deprovisioned, so new users don't get them.
# Wildcards match the package Name (e.g. FACEBOOK.FACEBOOK, 7EE7776C.LinkedInforWindows).
# On Windows 11 many sponsored "apps" are only Start-menu pins that download on first click;
# those are not installed packages, so they show as "Not installed" here and are handled by
# Disable-SponsoredApps (new users) instead. Edit this list to keep an app.
$script:AppxRemovalPatterns = @(
    # ---- Microsoft apps (removed since earlier versions) ----
    '*Microsoft.OutlookForWindows*',
    '*Clipchamp*',
    '*MicrosoftFamily*',
    '*OneDrive*',
    '*Xbox*',
    '*Microsoft.GamingApp*',                     # Xbox app on Windows 11
    '*Skype*',
    '*MixedReality*',
    '*RemoteDesktop*',
    '*QuickAssist*',
    '*Microsoft.Copilot*',
    '*MSTeams*',                                 # new Teams (work or school)
    '*MicrosoftTeams*',                          # Windows 11 built-in Teams chat
    # ---- Microsoft consumer apps (the set Microsoft preselects in its own
    #      "Remove default Microsoft Store packages" policy, plus Windows 10 extras) ----
    '*Microsoft.BingNews*',
    '*Microsoft.BingWeather*',
    '*Microsoft.GetHelp*',
    '*Microsoft.Getstarted*',
    '*Microsoft.MicrosoftOfficeHub*',
    '*Microsoft.MicrosoftSolitaireCollection*',
    '*Microsoft.WindowsFeedbackHub*',
    '*Microsoft.People*',
    '*Microsoft.WindowsMaps*',
    '*Microsoft.Messaging*',
    '*Microsoft.OneConnect*',
    '*Microsoft.3DBuilder*',
    '*Microsoft.Microsoft3DViewer*',
    '*Microsoft.Print3D*',
    # ---- Retired inbox apps still preinstalled on older Windows 11 images (21H2-23H2) ----
    '*microsoft.windowscommunicationsapps*',     # Mail and Calendar: support ended Dec 31 2024 and it no longer syncs
    '*Microsoft.549981C3F5F10*',                 # Cortana: standalone app deprecated in 2023, not preinstalled on 24H2+
    # ---- Sponsored and third-party apps pushed by Windows or OEMs ----
    '*LinkedIn*',
    '*Facebook*',                                # Facebook, Messenger
    '*Instagram*',
    '*WhatsApp*',
    '*Twitter*',
    '*TikTok*',
    '*Spotify*',
    '*Disney*',
    '*Netflix*',
    '*Hulu*',
    '*PrimeVideo*',
    '*Amazon.com.Amazon*',
    '*king.com.*',                               # Candy Crush, Bubble Witch and other King games
    '*CandyCrush*',
    '*Shazam*',
    '*Duolingo*',
    '*PandoraMedia*',
    '*Flipboard*',
    '*Viber*',
    '*AdobePhotoshopExpress*',
    '*McAfee*',                                  # Store edition of McAfee (the desktop one is handled separately)
    '*DropboxOEM*'
)

# Apps removed through winget (this also reaches desktop installs such as OneDrive, Teams and the
# Remote Desktop client that the Appx pass cannot see). Name is only used to find candidates with
# `winget list --name`, which matches any part of a name; a package is removed only when its winget
# ID also matches one of Ids, and always by that exact ID. This keeps classic Outlook (Microsoft
# 365 Apps), Remote Desktop Manager, GitHub Copilot and the like out of reach.
$script:WingetRemovalApps = @(
    @{ Name = 'Copilot';              Ids = @('*Microsoft.Copilot*') },
    @{ Name = 'Outlook';              Ids = @('*Microsoft.OutlookForWindows*') },               # new Outlook only
    @{ Name = 'Quick Assist';         Ids = @('*QuickAssist*') },
    @{ Name = 'Remote Desktop';       Ids = @('*Microsoft.RemoteDesktop*') },                   # Store app and MSRDC client
    @{ Name = 'Mixed Reality Portal'; Ids = @('*Microsoft.MixedReality.Portal*') },
    @{ Name = 'Clipchamp';            Ids = @('*Clipchamp*') },
    @{ Name = 'Xbox';                 Ids = @('*Microsoft.Xbox*', '*Microsoft.GamingApp*') },
    @{ Name = 'Microsoft Family';     Ids = @('*MicrosoftFamily*') },
    @{ Name = 'Skype';                Ids = @('*Microsoft.Skype*') },
    @{ Name = 'LinkedIn';             Ids = @('*LinkedIn*') },
    @{ Name = 'OneDrive';             Ids = @('Microsoft.OneDrive', '*Microsoft.OneDrive_*', '*OneDriveSetup.exe*') },
    @{ Name = 'Teams';                Ids = @('Microsoft.Teams*', '*MSTeams*', '*MicrosoftTeams*') }
)

function Get-WingetListRows {
    <#
        Splits a `winget list` table into @{ Name; Id } rows. Column positions come from the
        header row because names contain spaces. Works with localized headers ("Id"/"ID").
        Rows whose ID is not a printable-ASCII token (e.g. cut short with an ellipsis) are dropped.
    #>
    param([object[]]$Lines)

    # winget draws a progress spinner with carriage returns; keep only the text after the last one
    $clean = @($Lines | ForEach-Object { ("$_" -split "`r")[-1] } | Where-Object { $_.Trim() })
    if ($clean.Count -eq 0) { return @() }

    $hdrIdx = -1
    for ($i = 0; $i -lt $clean.Count; $i++) {
        if ($clean[$i] -match '^\s*-{3,}\s*$') { $hdrIdx = $i - 1; break }
    }
    if ($hdrIdx -lt 0) {
        for ($i = 0; $i -lt $clean.Count; $i++) {
            if ($clean[$i] -match '(?i)\sId\s') { $hdrIdx = $i; break }
        }
    }
    if ($hdrIdx -lt 0) { return @() }

    $hdr = $clean[$hdrIdx]
    $m   = [regex]::Match($hdr, '(?i)(?<=\s)Id(?=\s|$)')
    if (-not $m.Success) { return @() }
    $idStart = $m.Index
    $rest    = [regex]::Match($hdr.Substring($idStart + 2), '\S')
    $idEnd   = if ($rest.Success) { $idStart + 2 + $rest.Index } else { [int]::MaxValue }

    $rows = foreach ($row in @($clean | Select-Object -Skip ($hdrIdx + 1))) {
        if ($row -match '^\s*-{3,}\s*$' -or $row.Length -le $idStart) { continue }
        $cell = $row.Substring($idStart, [Math]::Min($idEnd, $row.Length) - $idStart).Trim()
        $id   = @($cell -split '\s+')[0]
        # Skip blanks and anything that is not a printable-ASCII token (a misaligned row)
        if ($id -and $id -notmatch '[^\x21-\x7E]') {
            @{ Name = $row.Substring(0, $idStart).Trim(); Id = $id }
        }
    }
    return @($rows)
}

function Get-WingetListIds {
    # Unique, non-empty IDs from `winget list` output (see Get-WingetListRows)
    param([object[]]$Lines)
    return @(Get-WingetListRows -Lines $Lines | ForEach-Object { $_.Id } | Select-Object -Unique)
}

function Remove-WingetApps {
    <#
        $Apps: @{ Name = <text winget list --name searches for>; Ids = <wildcards the winget ID must match> }
        Nothing is ever uninstalled by name. Each candidate is removed by its exact ID, and only
        after a second `winget list --id <id> --exact` shows that the ID belongs to exactly one
        installed package whose name still contains Name (winget has reported Microsoft Edge
        under the Microsoft.Teams ID, and an uninstall by that ID could remove the wrong app).
    #>
    param([hashtable[]]$Apps)
    Write-Log "--- $(T 'ProgBloatware') ---" -Level 'SECTION'

    # Winget exit codes that mean "nothing to uninstall" - treat as SKIPPED, not WARN
    # (0x8A15010A is "restart required before install", NOT "not found" - handled below)
    $notFoundCodes = @(
        -1978335212,  # 0x8A150014  NO_APPLICATIONS_FOUND - nothing installed matches
        -1978335189   # 0x8A15002B  UPDATE_NOT_APPLICABLE - package not applicable / already gone
    )
    # @() matters: a lone string splatted with @ is passed one character per argument
    $compatArgs   = @(Get-WingetCompatArgs -Verb 'uninstall')

    # Read winget output as UTF-8 so truncated names ("...") don't shift the table columns
    $prevEncoding = $null
    try { $prevEncoding = [Console]::OutputEncoding; [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

    $total   = $Apps.Count
    $current = 0

    try {
        foreach ($app in $Apps) {
            $current++
            $search     = [string]$app.Name
            $idPatterns = @($app.Ids)
            Set-PhaseProgress -Activity (T 'ProgBloatware') `
                              -Status   "$(T 'Checking'): $search" `
                              -Current  $current -Total $total

            Write-Log "$(T 'Checking'): $search"
            try {
                $listOut  = winget list --name "$search" --accept-source-agreements 2>$null
                $listCode = [int]$LASTEXITCODE
                $found    = $listOut | Where-Object { $_ -and $_ -notmatch 'Name\s+Id\s+Version' -and "$_".Trim() }

                # winget prints "No installed package found..." (a non-empty line) when nothing
                # matches, so the exit code is the reliable signal; the text check stays as a backstop
                if ($listCode -eq $script:WingetNotFoundCode -or -not $found) {
                    Write-Log "$(T 'NotFound'): $search"
                    Add-Result -Section (T 'PhaseBloatware') -Item $search -Status 'SKIPPED' -Detail (T 'NotInstalled')
                    continue
                }

                $ids = @(Get-WingetListIds -Lines $listOut)
                if ($ids.Count -eq 0) {
                    # Something matched, but no ID could be read (an ID cut short in a narrow console, or an
                    # unexpected layout). Never guess by name; Store editions are still removed by the Appx pass.
                    Write-Log "$(T 'WingetListUnreadable'): $search"
                    Add-Result -Section (T 'PhaseBloatware') -Item $search -Status 'SKIPPED' -Detail (T 'WingetListUnreadable')
                    continue
                }

                $targets = @($ids | Where-Object {
                    $id = $_
                    @($idPatterns | Where-Object { $id -like $_ }).Count -gt 0
                })
                $others = @($ids | Where-Object { $targets -notcontains $_ })
                if ($others.Count -gt 0) {
                    Write-Log "$(T 'WingetLeftAlone') ($search): $($others -join ', ')"
                }
                if ($targets.Count -eq 0) {
                    Write-Log "$(T 'NotFound'): $search"
                    Add-Result -Section (T 'PhaseBloatware') -Item $search -Status 'SKIPPED' -Detail (T 'NotInstalled')
                    continue
                }

                Set-PhaseProgress -Activity (T 'ProgBloatware') `
                                  -Status   "$(T 'Removing'): $search" `
                                  -Current  $current -Total $total

                $outcomes = @()
                foreach ($id in $targets) {
                    $idOut  = winget list --id "$id" --exact --accept-source-agreements 2>$null
                    $idRows = @(Get-WingetListRows -Lines $idOut)
                    $sameName = @($idRows | Where-Object { $_.Name.IndexOf($search, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
                    if ($idRows.Count -ne 1 -or $sameName.Count -ne 1) {
                        $outcomes += @{ Name = $id; Code = $null }
                        continue
                    }
                    winget uninstall --id "$id" --exact --silent --force --accept-source-agreements @compatArgs 2>&1 | Out-Null
                    $outcomes += @{ Name = $id; Code = [int]$LASTEXITCODE }
                }

                foreach ($o in $outcomes) {
                    $item = "$search ($($o.Name))"
                    if ($null -eq $o.Code) {
                        Write-Log "$(T 'WingetIdAmbiguous'): $item" -Level 'WARN'
                        Add-Result -Section (T 'PhaseBloatware') -Item $item -Status 'WARN' -Detail (T 'WingetIdAmbiguous')
                    } elseif ($o.Code -eq 0) {
                        Write-Log "$(T 'Removed'): $item" -Level 'SUCCESS'
                        Add-Result -Section (T 'PhaseBloatware') -Item $item -Status 'OK' -Detail (T 'Removed')
                    } elseif ($o.Code -in $script:WingetRebootOkCodes) {
                        Write-Log "$(T 'Removed'): $item - $(T 'RebootToFinish')" -Level 'SUCCESS'
                        Add-Result -Section (T 'PhaseBloatware') -Item $item -Status 'OK' -Detail (T 'RebootToFinish')
                        $script:Summary.RebootNeeded = $true
                    } elseif ($o.Code -in $notFoundCodes) {
                        Write-Log "$(T 'NotFound'): $item"
                        Add-Result -Section (T 'PhaseBloatware') -Item $item -Status 'SKIPPED' -Detail (T 'NotInstalled')
                    } else {
                        if ($o.Code -eq -1978334966) { $script:Summary.RebootNeeded = $true }  # 0x8A15010A restart first
                        $reason = Get-WingetFailReason -ExitCode $o.Code
                        Write-Log "$(T 'RemoveExitCode') $($o.Code) for: $item - $reason" -Level 'WARN'
                        Add-Result -Section (T 'PhaseBloatware') -Item $item -Status 'WARN' -Detail $reason
                    }
                }
            }
            catch {
                Write-Log "$(T 'RemoveError') $search`: $($_.Exception.Message)" -Level 'ERROR'
                Add-Result -Section (T 'PhaseBloatware') -Item $search -Status 'FAILED' -Detail $_.Exception.Message
            }
        }
    }
    finally {
        if ($prevEncoding) { try { [Console]::OutputEncoding = $prevEncoding } catch { } }
        Clear-PhaseProgress
    }
}

function Test-AppxErrorCode {
    # Appx errors carry the HRESULT in the message text and/or in Exception.HResult
    param($ErrorRecord, [string]$Hex)
    $msg = "$($ErrorRecord.Exception.Message)"
    $hr  = '0x{0:X8}' -f [int]$ErrorRecord.Exception.HResult
    return ($msg -match [regex]::Escape($Hex) -or $hr -eq $Hex)
}

function Remove-AppxPackages {
    Write-Log "--- $(T 'ProgAppx') ---" -Level 'SECTION'

    # Windows 7 has no Store apps and no Appx module
    if (-not (Get-Command Get-AppxPackage -ErrorAction SilentlyContinue)) {
        Write-Log "$(T 'ProgAppx'): $(T 'NotSupportedOs')"
        Add-Result -Section (T 'ProgAppx') -Item 'Appx' -Status 'SKIPPED' -Detail (T 'NotSupportedOs')
        return
    }

    # These parameters arrived in different Windows releases - detect them instead of assuming
    $removeCmd         = Get-Command Remove-AppxPackage
    $canRemoveAllUsers = $removeCmd.Parameters.ContainsKey('AllUsers')
    $canRemoveForUser  = $removeCmd.Parameters.ContainsKey('User')
    $canFilterBundles  = (Get-Command Get-AppxPackage).Parameters.ContainsKey('PackageTypeFilter')
    $provRemoveCmd     = Get-Command Remove-AppxProvisionedPackage -ErrorAction SilentlyContinue
    $provAllUsers      = $provRemoveCmd -and $provRemoveCmd.Parameters.ContainsKey('AllUsers')

    $patterns = $script:AppxRemovalPatterns
    $total    = $patterns.Count
    $current  = 0
    $absent   = [System.Collections.Generic.List[string]]::new()

    # Enumerating provisioned packages takes several seconds - do it once, not per pattern
    $allProvPkgs = @()
    if ($provRemoveCmd -and (Get-Command Get-AppxProvisionedPackage -ErrorAction SilentlyContinue)) {
        $allProvPkgs = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue)
    }

    foreach ($pattern in $patterns) {
        $current++
        $label = $pattern.Replace('*', '')
        Set-PhaseProgress -Activity (T 'ProgAppx') -Status $label -Current $current -Total $total

        try {
            $removed     = 0
            $failed      = 0
            $protected   = 0
            $currentOnly = 0
            $lastError   = ''

            # 1) Deprovision first, so Windows stops installing the app for each new user.
            #    -AllUsers (newer DISM) also removes it from existing profiles.
            foreach ($pkg in @($allProvPkgs | Where-Object { $_.DisplayName -like $pattern })) {
                Write-Log "$(T 'AppxProvRemoving'): $($pkg.DisplayName)"
                $provParams = @{ Online = $true; PackageName = $pkg.PackageName; ErrorAction = 'Stop' }
                if ($provAllUsers) { $provParams.AllUsers = $true }
                try {
                    Remove-AppxProvisionedPackage @provParams | Out-Null
                    $script:Summary.AppxRemoved++
                    $removed++
                }
                catch {
                    Write-Log "$(T 'RemoveError') $($pkg.DisplayName): $($_.Exception.Message)" -Level 'WARN'
                    $lastError = $_.Exception.Message
                    $failed++
                }
            }

            # 2) Remove what is installed for any user. Bundled apps must be removed as the
            #    bundle; removing only their main package fails. Frameworks are left alone.
            $installed = @()
            if ($canFilterBundles) {
                $installed += @(Get-AppxPackage -AllUsers -Name $pattern -PackageTypeFilter Bundle -ErrorAction SilentlyContinue)
            }
            $bundleNames = @($installed | ForEach-Object { $_.Name })
            $installed  += @(Get-AppxPackage -AllUsers -Name $pattern -ErrorAction SilentlyContinue |
                             Where-Object { $bundleNames -notcontains $_.Name -and -not $_.IsFramework })
            $installed   = @($installed | Where-Object { $_ } | Sort-Object PackageFullName -Unique)

            foreach ($pkg in $installed) {
                if ($pkg.NonRemovable) {
                    Write-Log "$(T 'AppxProtected'): $($pkg.Name)"
                    $protected++
                    continue
                }
                Write-Log "$(T 'AppxRemoving'): $($pkg.Name)"
                try {
                    if ($canRemoveAllUsers) {
                        Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop
                    } else {
                        # Windows 8.1 / early Windows 10 can only remove for the signed-in user
                        Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop
                        $currentOnly++
                    }
                    $script:Summary.AppxRemoved++
                    $removed++
                }
                catch {
                    $err = $_
                    if (Test-AppxErrorCode $err '0x80073CFA') {
                        # Component of Windows that cannot be uninstalled - expected, not a fault
                        Write-Log "$(T 'AppxProtected'): $($pkg.Name)"
                        $protected++
                        continue
                    }
                    if (Test-AppxErrorCode $err '0x80073CF1') {
                        # Already gone (removed with its bundle or by deprovisioning)
                        continue
                    }
                    # -AllUsers can fail for a package staged for a profile that never signed in.
                    # Fall back to removing it user by user.
                    $userOk = $false
                    if ($canRemoveAllUsers -and $canRemoveForUser) {
                        foreach ($u in @($pkg.PackageUserInformation)) {
                            $sid = "$($u.UserSecurityId.Sid)"
                            if (-not $sid) { continue }
                            try {
                                Remove-AppxPackage -Package $pkg.PackageFullName -User $sid -ErrorAction Stop
                                $userOk = $true
                            } catch { }
                        }
                    }
                    if ($userOk) {
                        $script:Summary.AppxRemoved++
                        $removed++
                    } else {
                        Write-Log "$(T 'RemoveError') $($pkg.Name): $($err.Exception.Message)" -Level 'WARN'
                        $lastError = $err.Exception.Message
                        $failed++
                    }
                }
            }

            if ($failed -gt 0) {
                $status = if ($removed -gt 0) { 'OK' } else { 'WARN' }
                $detail = "$(T 'Removed') $removed, $(T 'InstallFail') $failed - $lastError"
            } elseif ($removed -gt 0) {
                $status = 'OK'
                $detail = if ($currentOnly -gt 0) { "$(T 'Removed') $removed - $(T 'AppxCurrentUser')" } else { "$(T 'Removed') $removed" }
            } elseif ($protected -gt 0) {
                $status = 'SKIPPED'
                $detail = T 'AppxProtected'
            } else {
                # Collected into one report line - most patterns are absent on any given machine
                $absent.Add($label)
                continue
            }
            Add-Result -Section (T 'ProgAppx') -Item $label -Status $status -Detail $detail
        }
        catch {
            Write-Log "$(T 'RemoveError') $pattern`: $($_.Exception.Message)" -Level 'WARN'
            Add-Result -Section (T 'ProgAppx') -Item $label -Status 'WARN' -Detail $_.Exception.Message
        }
    }

    if ($absent.Count -gt 0) {
        Write-Log "$(T 'AppxNotPresent'): $($absent -join ', ')"
        Add-Result -Section (T 'ProgAppx') -Item (T 'AppxNotPresent') -Status 'SKIPPED' -Detail ($absent -join ', ')
    }

    Clear-PhaseProgress
}

function Remove-WindowsCapabilities {
    Write-Log "--- $(T 'ProgCaps') ---" -Level 'SECTION'

    $capabilitiesToRemove = @(
        'App.Support.QuickAssist~~~~0.0.1.0',
        'App.Xbox.TCUI~~~~0.0.1.0',
        'App.XboxGameOverlay~~~~0.0.1.0',
        'App.XboxSpeechToTextOverlay~~~~0.0.1.0',
        'OpenSSH.Client~~~~0.0.1.0'
    )

    # Windows 8.1 and 7 have no Features on Demand cmdlets
    if (-not (Get-Command Get-WindowsCapability -ErrorAction SilentlyContinue)) {
        Write-Log "$(T 'ProgCaps'): $(T 'NotSupportedOs')"
        foreach ($cap in $capabilitiesToRemove) {
            Add-Result -Section (T 'ProgCaps') -Item $cap -Status 'SKIPPED' -Detail (T 'NotSupportedOs')
        }
        return
    }

    # Get-WindowsCapability requires Windows Update to be accessible.
    # On Home with metered connections, WSUS-redirected builds, or disabled WU it returns
    # $null silently and produces misleading SKIPPED results - guard against that.
    $wuSvc = Get-Service -Name wuauserv -ErrorAction SilentlyContinue
    $wuAccessible = $wuSvc -and $wuSvc.StartType -ne 'Disabled'

    if (-not $wuAccessible) {
        Write-Log (T 'CapWuUnavail') -Level 'WARN'
        foreach ($cap in $capabilitiesToRemove) {
            Add-Result -Section (T 'ProgCaps') -Item $cap -Status 'SKIPPED' -Detail (T 'CapWuUnavail')
        }
        Clear-PhaseProgress
        return
    }

    $total   = $capabilitiesToRemove.Count
    $current = 0

    foreach ($cap in $capabilitiesToRemove) {
        $current++
        Set-PhaseProgress -Activity (T 'ProgCaps') -Status $cap -Current $current -Total $total

        try {
            $state = Get-WindowsCapability -Online -Name $cap -ErrorAction SilentlyContinue
            if ($state -and $state.State -eq 'Installed') {
                Write-Log "$(T 'CapRemoving'): $cap"
                $capResult = Remove-WindowsCapability -Online -Name $cap -ErrorAction Stop
                if ($capResult -and $capResult.RestartNeeded) { $script:Summary.RebootNeeded = $true }
                $script:Summary.CapabilitiesRemoved++
                Add-Result -Section (T 'ProgCaps') -Item $cap -Status 'OK' -Detail (T 'Removed')
            } else {
                Write-Log "$(T 'NotInstalled'): $cap"
                Add-Result -Section (T 'ProgCaps') -Item $cap -Status 'SKIPPED' -Detail (T 'NotInstalled')
            }
        }
        catch {
            Write-Log "$(T 'CapError') $cap`: $($_.Exception.Message)" -Level 'WARN'
            Add-Result -Section (T 'ProgCaps') -Item $cap -Status 'WARN' -Detail $_.Exception.Message
        }
    }

    Clear-PhaseProgress
}

function Get-UninstallCommand {
    <#
        Turns a registry UninstallString / QuietUninstallString into a silent command.
        Returns @{ FilePath; Arguments; IsMsi } or $null.
        MSI entries become `msiexec /X{GUID} /qn /norestart` - the old blanket "/S /quiet"
        made msiexec show a (hidden) usage dialog and wait forever.
    #>
    param(
        [string]$UninstallString,
        [string]$QuietUninstallString
    )

    $useQuiet = [bool]$QuietUninstallString
    $raw      = if ($useQuiet) { $QuietUninstallString.Trim() } elseif ($UninstallString) { $UninstallString.Trim() } else { '' }
    if (-not $raw) { return $null }

    if ($raw -match '^"([^"]+)"\s*(.*)$') {
        $exe = $Matches[1]; $exeArgs = $Matches[2]
    } elseif ($raw -match '^(.+?\.exe)(?:\s+(.*))?$') {
        # Unquoted path that may contain spaces, e.g. C:\Program Files\McAfee\uninst.exe /x
        $exe = $Matches[1]; $exeArgs = "$($Matches[2])"
    } else {
        $parts   = $raw.Split(' ', 2)
        $exe     = $parts[0]
        $exeArgs = if ($parts.Length -gt 1) { $parts[1] } else { '' }
    }
    $exe     = $exe.Trim()
    $exeArgs = $exeArgs.Trim()

    $isMsi = (Split-Path $exe -Leaf) -match '^msiexec(\.exe)?$'
    if ($isMsi) {
        if ($raw -match '\{[0-9A-Fa-f\-]{36}\}') {
            $exeArgs = "/X$($Matches[0]) /qn /norestart"
        } elseif ($exeArgs -notmatch '/q') {
            $exeArgs = "$exeArgs /qn /norestart".Trim()
        }
    } elseif (-not $useQuiet -and $exeArgs -notmatch '/S|/silent|/quiet') {
        $exeArgs = "$exeArgs /S /quiet".Trim()
    }

    return @{ FilePath = $exe; Arguments = $exeArgs; IsMsi = $isMsi }
}

function Wait-ProcessTree {
    <#
        Waits for a process AND any child processes it spawned (matching Start-Process -Wait,
        which many uninstallers rely on because they hand off to a child and exit).
        Returns $true when everything exited, $false on timeout (remaining processes are stopped).
    #>
    param(
        [System.Diagnostics.Process]$Process,
        [int]$TimeoutSec
    )

    $deadline  = (Get-Date).AddSeconds($TimeoutSec)
    # Only processes started after the root count as its children (guards against PID reuse)
    $startTime = try { $Process.StartTime } catch { (Get-Date).AddMinutes(-1) }
    $tree      = [System.Collections.Generic.HashSet[int]]::new()
    [void]$tree.Add($Process.Id)

    $remainingMs = [int][Math]::Max(0, ($deadline - (Get-Date)).TotalMilliseconds)
    $rootExited  = $Process.WaitForExit($remainingMs)

    while ($true) {
        $procs = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
                   Where-Object { $_.CreationDate -ge $startTime })
        do {
            $added = $false
            foreach ($p in $procs) {
                if ($tree.Contains([int]$p.ParentProcessId) -and $tree.Add([int]$p.ProcessId)) { $added = $true }
            }
        } while ($added)

        $alive = @($procs | Where-Object { $tree.Contains([int]$_.ProcessId) -and $_.ProcessId -ne $Process.Id })
        if ($rootExited -and $alive.Count -eq 0) { return $true }

        if ((Get-Date) -ge $deadline) {
            if (-not $rootExited) { try { $Process.Kill() } catch {} }
            foreach ($p in $alive) { Stop-Process -Id $p.ProcessId -Force -ErrorAction SilentlyContinue }
            return $false
        }

        Start-Sleep -Seconds 2
        if (-not $rootExited) { $rootExited = $Process.HasExited }
    }
}

function Remove-McAfeeProducts {
    Write-Log "--- $(T 'ProgMcAfee') ---" -Level 'SECTION'

    $uninstallTimeoutSec = 20 * 60

    Set-PhaseProgress -Activity (T 'ProgMcAfee') -Status (T 'Checking') -Current 1 -Total 2

    $uninstallPaths = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    $mcafeeEntries = foreach ($path in $uninstallPaths) {
        Get-ItemProperty $path -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like '*McAfee*' }
    }

    if (-not $mcafeeEntries) {
        Write-Log (T 'McAfeeNone')
        Add-Result -Section (T 'ProgMcAfee') -Item 'McAfee' -Status 'SKIPPED' -Detail (T 'NotInstalled')
        Clear-PhaseProgress
        return
    }

    $total   = @($mcafeeEntries).Count
    $current = 0

    foreach ($entry in $mcafeeEntries) {
        $current++
        $displayName = $entry.DisplayName

        Set-PhaseProgress -Activity (T 'ProgMcAfee') -Status $displayName -Current $current -Total $total
        Write-Log "$(T 'McAfeeFound'): $displayName"

        $cmd = Get-UninstallCommand -UninstallString $entry.UninstallString -QuietUninstallString $entry.QuietUninstallString
        if (-not $cmd) {
            Write-Log "$(T 'McAfeeNoStr') for $displayName" -Level 'WARN'
            Add-Result -Section (T 'ProgMcAfee') -Item $displayName -Status 'WARN' -Detail (T 'McAfeeNoStr')
            continue
        }

        try {
            Write-Log "$(T 'McAfeeUninstall'): $displayName  [$($cmd.FilePath) $($cmd.Arguments)]"
            $spParams = @{ FilePath = $cmd.FilePath; WindowStyle = 'Hidden'; PassThru = $true; ErrorAction = 'Stop' }
            if ($cmd.Arguments) { $spParams.ArgumentList = $cmd.Arguments }
            $proc = Start-Process @spParams
            $null = $proc.Handle   # PS 5.1: ExitCode is only populated if the handle was opened before exit

            if (-not (Wait-ProcessTree -Process $proc -TimeoutSec $uninstallTimeoutSec)) {
                Write-Log "$(T 'McAfeeFailed') $displayName`: $(T 'UninstallTimeout')" -Level 'ERROR'
                Write-Log (T 'McAfeeHint') -Level 'WARN'
                Add-Result -Section (T 'ProgMcAfee') -Item $displayName -Status 'FAILED' -Detail (T 'UninstallTimeout')
                continue
            }

            $code = $proc.ExitCode
            if ($code -in 0, 3010, 1641) {
                # 3010 / 1641 = success, restart required / initiated
                if ($code -ne 0) { $script:Summary.RebootNeeded = $true }
                Write-Log "$(T 'McAfeeRemoved'): $displayName" -Level 'SUCCESS'
                $script:Summary.McAfeeRemoved++
                Add-Result -Section (T 'ProgMcAfee') -Item $displayName -Status 'OK' -Detail (T 'McAfeeRemoved')
            } elseif ($code -eq 1605) {
                # MSI: product is not installed (stale registry entry)
                Write-Log "$(T 'NotInstalled'): $displayName"
                Add-Result -Section (T 'ProgMcAfee') -Item $displayName -Status 'SKIPPED' -Detail (T 'NotInstalled')
            } else {
                Write-Log "$(T 'McAfeeFailed') $displayName`: exit code $code" -Level 'WARN'
                Write-Log (T 'McAfeeHint') -Level 'WARN'
                Add-Result -Section (T 'ProgMcAfee') -Item $displayName -Status 'WARN' -Detail "exit code $code - $(T 'McAfeeHint')"
            }
        }
        catch {
            Write-Log "$(T 'McAfeeFailed') $displayName`: $($_.Exception.Message)" -Level 'ERROR'
            Add-Result -Section (T 'ProgMcAfee') -Item $displayName -Status 'FAILED' -Detail $_.Exception.Message
        }
    }

    Clear-PhaseProgress
}

# ================================
# Application Installation
# ================================

function Install-StandardApps {
    Write-Log "--- $(T 'ProgApps') ---" -Level 'SECTION'

    $maxRetries    = 2
    $retryDelaySec = 10

    $appsToInstall = $script:ManagedApps

    $total   = $appsToInstall.Count
    $current = 0

    foreach ($app in $appsToInstall) {
        $current++
        Set-PhaseProgress -Activity (T 'ProgApps') `
                          -Status   "$(T 'Installing'): $($app.Name) ($current/$total)" `
                          -Current  $current -Total $total

        Write-Log "$(T 'Installing'): $($app.Name)  [$($app.Id)]"
        try {
            # Verify the package ID still exists; fall back / search if it changed
            $resolvedId = Resolve-WingetPackageId -App $app
            if (-not $resolvedId) {
                Write-Log "$(T 'InstallFail'): $($app.Name) - $(T 'IdNotFound')" -Level 'WARN'
                Add-Result -Section (T 'PhaseApps') -Item $app.Name -Status 'WARN' -Detail (T 'IdNotFound')
                $script:Summary.AppsFailed++
                continue
            }

            $wingetArgs = @('install', '--id', $resolvedId, '--exact', '--source', 'winget',
                            '--accept-package-agreements', '--accept-source-agreements', '--silent') +
                          @(Get-WingetCompatArgs -Verb 'install')
            $run       = Invoke-WingetWithRetry -Arguments $wingetArgs -AppName $app.Name `
                             -MaxRetries $maxRetries -RetryDelaySec $retryDelaySec
            $exitCode  = $run.ExitCode
            $wingetOut = $run.Output

            if ($exitCode -eq 0) {
                Write-Log "$(T 'InstallOK'): $($app.Name)" -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseApps') -Item $app.Name -Status 'OK' -Detail (T 'InstallOK')
                $script:Summary.AppsInstalled++
            } elseif ($exitCode -in $script:WingetRebootOkCodes) {
                # Install succeeded but Windows needs a restart to finish - NOT a failure
                Write-Log "$(T 'InstallOK'): $($app.Name) - $(T 'RebootToFinish')" -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseApps') -Item $app.Name -Status 'OK' -Detail (T 'RebootToFinish')
                $script:Summary.AppsInstalled++
                $script:Summary.RebootNeeded = $true
            } elseif ($exitCode -in $script:WingetOkCodes) {
                Write-Log "$(T 'AlreadyInstalled'): $($app.Name)" -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseApps') -Item $app.Name -Status 'OK' -Detail (T 'AlreadyInstalled')
                $script:Summary.AppsInstalled++
            } else {
                $failReason = Get-WingetFailReason -ExitCode $exitCode
                if ($exitCode -eq -1978334966) { $script:Summary.RebootNeeded = $true }  # reboot-before-install
                Write-Log "$(T 'InstallFail'): $($app.Name) - $failReason" -Level 'WARN'
                Write-WingetDiagnostics -Output $wingetOut
                Add-Result -Section (T 'PhaseApps') -Item $app.Name -Status 'WARN' -Detail $failReason
                $script:Summary.AppsFailed++
            }
        }
        catch {
            Write-Log "$(T 'InstallError') $($app.Name): $($_.Exception.Message)" -Level 'ERROR'
            Add-Result -Section (T 'PhaseApps') -Item $app.Name -Status 'FAILED' -Detail $_.Exception.Message
            $script:Summary.AppsFailed++
        }
    }

    Clear-PhaseProgress
    Write-Log "$(T 'PhaseApps'): $($script:Summary.AppsInstalled)/$total OK, $($script:Summary.AppsFailed) failed."
}

# ================================
# App Update
# ================================

function Update-InstalledApps {
    # 0x8A150014 NO_APPLICATIONS_FOUND from `winget upgrade --id` means the app
    # isn't installed on this machine - a skip, not an error, in update mode
    $notInstalledCode = $script:WingetNotFoundCode

    $maxRetries    = 2
    $retryDelaySec = 10

    $appsToUpdate = $script:ManagedApps
    $total        = $appsToUpdate.Count
    $current      = 0

    foreach ($app in $appsToUpdate) {
        $current++
        Set-PhaseProgress -Activity (T 'ProgUpdate') `
                          -Status   "$(T 'Updating'): $($app.Name) ($current/$total)" `
                          -Current  $current -Total $total

        Write-Log "$(T 'Updating'): $($app.Name)  [$($app.Id)]"
        try {
            $resolvedId = Resolve-WingetPackageId -App $app
            if (-not $resolvedId) {
                Write-Log "$(T 'UpdateFail'): $($app.Name) - $(T 'IdNotFound')" -Level 'WARN'
                Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'WARN' -Detail (T 'IdNotFound')
                $script:Summary.AppsUpdateFailed++
                continue
            }

            # --include-unknown (from Get-WingetCompatArgs): upgrade apps whose installed version
            # winget can't read (common after Windows Update services .NET runtimes out from under winget)
            $wingetArgs = @('upgrade', '--id', $resolvedId, '--exact', '--source', 'winget',
                            '--accept-package-agreements', '--accept-source-agreements', '--silent') +
                          @(Get-WingetCompatArgs -Verb 'upgrade')
            $run       = Invoke-WingetWithRetry -Arguments $wingetArgs -AppName $app.Name `
                             -StopCodes @($notInstalledCode) `
                             -MaxRetries $maxRetries -RetryDelaySec $retryDelaySec
            $exitCode  = $run.ExitCode
            $wingetOut = $run.Output

            if ($exitCode -eq 0) {
                Write-Log "$(T 'UpdateOK'): $($app.Name)" -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'OK' -Detail (T 'UpdateOK')
                $script:Summary.AppsUpdated++
            } elseif ($exitCode -in $script:WingetRebootOkCodes) {
                Write-Log "$(T 'UpdateOK'): $($app.Name) - $(T 'RebootToFinish')" -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'OK' -Detail (T 'RebootToFinish')
                $script:Summary.AppsUpdated++
                $script:Summary.RebootNeeded = $true
            } elseif ($exitCode -eq $notInstalledCode) {
                Write-Log "$(T 'NotInstalledSkip'): $($app.Name)" -Level 'INFO'
                Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'SKIPPED' -Detail (T 'NotInstalledSkip')
                $script:Summary.AppsSkipped++
            } elseif ($exitCode -in $script:WingetOkCodes) {
                Write-Log "$(T 'AlreadyUpToDate'): $($app.Name)" -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'OK' -Detail (T 'AlreadyUpToDate')
                $script:Summary.AppsUpdated++
            } else {
                $failReason = Get-WingetFailReason -ExitCode $exitCode
                if ($exitCode -eq -1978334966) { $script:Summary.RebootNeeded = $true }
                Write-Log "$(T 'UpdateFail'): $($app.Name) - $failReason" -Level 'WARN'
                Write-WingetDiagnostics -Output $wingetOut
                Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'WARN' -Detail $failReason
                $script:Summary.AppsUpdateFailed++
            }
        }
        catch {
            Write-Log "$(T 'UpdateError') $($app.Name): $($_.Exception.Message)" -Level 'ERROR'
            Add-Result -Section (T 'PhaseUpdate') -Item $app.Name -Status 'FAILED' -Detail $_.Exception.Message
            $script:Summary.AppsUpdateFailed++
        }
    }

    Clear-PhaseProgress
    Write-Log "$(T 'PhaseUpdate'): $($script:Summary.AppsUpdated)/$total OK, $($script:Summary.AppsUpdateFailed) failed."
}

# ================================
# System Configuration
# ================================

function Set-SystemConfiguration {
    Write-Log "--- $(T 'ProgConfig') ---" -Level 'SECTION'

    # Flag policy-only keys - on Home edition these write successfully but have no effect.
    # We log a WARN rather than SUCCESS so the report reflects reality.
    # MinBuild: the first build that has the setting; older builds skip it (SKIPPED in the report).
    $configItems = @(
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\DataCollection'; Name = 'AllowTelemetry';         Value = 0; PolicyOnly = $true  },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'; Name = 'Disabled';               Value = 1; PolicyOnly = $false },
        @{ Path = 'HKLM:\SOFTWARE\Microsoft\SQMClient\Windows';               Name = 'CEIPEnable';             Value = 0; PolicyOnly = $false },
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\AdvertisingInfo'; Name = 'DisabledByGroupPolicy'; Value = 1; PolicyOnly = $true  },
        # Teams Chat icon on the taskbar (Windows 11 21H2-23H2). 3 = removed, and users can't turn it
        # back on in Settings. Policy CSP Experience/ConfigureChatIcon - Pro, Enterprise, Education.
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Chat';  Name = 'ChatIcon';               Value = 3; PolicyOnly = $true; MinBuild = 22000 },
        # Widgets board (Policy CSP NewsAndInterests/AllowNewsAndInterests) - Pro, Enterprise, Education
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Dsh';                    Name = 'AllowNewsAndInterests';  Value = 0; PolicyOnly = $true; MinBuild = 22000 },
        # Recall on Copilot+ PCs (Policy CSP WindowsAI/AllowRecallEnablement, 24H2 KB5055627 and later).
        # 0 removes the Recall component and deletes any saved snapshots; it finishes after a restart.
        @{ Path = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsAI';     Name = 'AllowRecallEnablement';  Value = 0; PolicyOnly = $true; MinBuild = 26100 }
    )

    $total   = $configItems.Count
    $current = 0

    foreach ($item in $configItems) {
        $current++
        Set-PhaseProgress -Activity (T 'ProgConfig') -Status $item.Name -Current $current -Total $total
        if ($item.MinBuild -and $script:OsBuild -lt $item.MinBuild) {
            Write-Log "$($item.Name): $(T 'NotSupportedOs')"
            Add-Result -Section (T 'PhaseConfig') -Item $item.Name -Status 'SKIPPED' -Detail (T 'NotSupportedOs')
            continue
        }
        if ($item.PolicyOnly -and $script:IsHome) {
            Write-Log "$(T 'HomeEditionNote'): $($item.Name)" -Level 'WARN'
        }
        Set-RegistryValue -Path $item.Path -Name $item.Name -Value $item.Value
    }

    Clear-PhaseProgress
    Write-Log (T 'SysConfigDone') -Level 'SUCCESS'
}

function Remove-OneDriveOem {
    # On some OEM builds OneDrive is embedded as a setup binary in System32/SysWOW64
    # rather than deployed as an Appx, so winget and Get-AppxPackage both miss it.
    Write-Log "--- $(T 'OneDriveOem') ---" -Level 'SECTION'

    $setupPaths = @(
        # OEM-embedded binaries - these are system-wide and reliable under admin elevation.
        # Per-user OneDrive installs ($env:LOCALAPPDATA) are excluded: under RunAs, LOCALAPPDATA
        # resolves to the admin profile, not the interactive user, making the path unreliable.
        "$env:SystemRoot\SysWOW64\OneDriveSetup.exe",
        "$env:SystemRoot\System32\OneDriveSetup.exe"
    )

    foreach ($path in $setupPaths) {
        if (Test-Path $path) {
            Write-Log "$(T 'OneDriveOemFound'): $path"
            # A running OneDrive.exe makes the uninstaller leave files and Run entries behind
            Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
            try {
                Start-Process -FilePath $path -ArgumentList '/uninstall' -Wait -WindowStyle Hidden -ErrorAction Stop
                Write-Log (T 'OneDriveOemDone') -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseBloatware') -Item 'OneDrive (OEM binary)' -Status 'OK' -Detail $path
            }
            catch {
                Write-Log "OEM OneDrive uninstall failed: $($_.Exception.Message)" -Level 'WARN'
                Add-Result -Section (T 'PhaseBloatware') -Item 'OneDrive (OEM binary)' -Status 'WARN' -Detail $_.Exception.Message
            }
            return   # only process first binary found
        }
    }

    Write-Log (T 'OneDriveOemNone')
}

function Invoke-ForEachUserHive {
    <#
        Runs $Action once for every user registry hive:
          - profiles already loaded in HKEY_USERS (signed-in users, including this admin)
          - profiles that are not signed in (their NTUSER.DAT is loaded temporarily)
          - the Default profile that every new account is copied from
        $Action receives the hive root ('Registry::HKEY_USERS\<name>'), a label and
        $true for the Default profile. Returns one @{ Label; Ok; Error } per hive.
    #>
    param([scriptblock]$Action)

    $results  = [System.Collections.Generic.List[hashtable]]::new()
    $loaded   = @(Get-ChildItem -Path 'Registry::HKEY_USERS' -ErrorAction SilentlyContinue |
                  Where-Object { $_.PSChildName -match '^S-1-5-21-[\d-]+$' } |
                  ForEach-Object { $_.PSChildName })
    $profiles = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList'

    # Hives to visit: @{ Label; Mount (name under HKEY_USERS); File (NTUSER.DAT to load, or $null); IsDefault }
    $targets = [System.Collections.Generic.List[hashtable]]::new()
    foreach ($sid in $loaded) { $targets.Add(@{ Label = $sid; Mount = $sid; File = $null; IsDefault = $false }) }

    foreach ($key in @(Get-ChildItem -Path $profiles -ErrorAction SilentlyContinue)) {
        $sid = $key.PSChildName
        if ($sid -notmatch '^S-1-5-21-[\d-]+$' -or $loaded -contains $sid) { continue }
        $dir = [Environment]::ExpandEnvironmentVariables([string](Get-ItemProperty -Path $key.PSPath -ErrorAction SilentlyContinue).ProfileImagePath)
        $dat = if ($dir) { Join-Path $dir 'NTUSER.DAT' } else { $null }
        if ($dat -and (Test-Path -LiteralPath $dat)) {
            $targets.Add(@{ Label = (Split-Path $dir -Leaf); Mount = "DW_$sid"; File = $dat; IsDefault = $false })
        }
    }

    $defaultDir = [string](Get-ItemProperty -Path $profiles -ErrorAction SilentlyContinue).Default
    $defaultDir = if ($defaultDir) { [Environment]::ExpandEnvironmentVariables($defaultDir) } else { Join-Path $env:SystemDrive 'Users\Default' }
    $defaultDat = Join-Path $defaultDir 'NTUSER.DAT'
    if (Test-Path -LiteralPath $defaultDat) {
        $targets.Add(@{ Label = (T 'PreventDefault'); Mount = 'DW_DefaultUser'; File = $defaultDat; IsDefault = $true })
    }

    foreach ($t in $targets) {
        $mounted = $false
        try {
            if ($t.File) {
                $out = & reg.exe load "HKU\$($t.Mount)" "$($t.File)" 2>&1
                if ($LASTEXITCODE -ne 0) { throw "reg load failed: $(($out | Out-String).Trim())" }
                $mounted = $true
            }
            & $Action "Registry::HKEY_USERS\$($t.Mount)" $t.Label $t.IsDefault
            $results.Add(@{ Label = $t.Label; Ok = $true; Error = '' })
        }
        catch {
            $results.Add(@{ Label = $t.Label; Ok = $false; Error = $_.Exception.Message })
        }
        finally {
            if ($mounted) {
                # Open registry handles block the unload until they are garbage-collected
                for ($try = 1; $try -le 3; $try++) {
                    [GC]::Collect()
                    [GC]::WaitForPendingFinalizers()
                    $null = & reg.exe unload "HKU\$($t.Mount)" 2>&1
                    if ($LASTEXITCODE -eq 0) { break }
                    Start-Sleep -Seconds 1
                }
            }
        }
    }
    return $results
}

function Disable-SponsoredApps {
    # Stops Windows silently (re)installing sponsored apps such as Candy Crush, Spotify or
    # TikTok, and turns off app suggestions in Start, Settings and tips.
    Write-Log "--- $(T 'PreventTitle') ---" -Level 'SECTION'
    $section = T 'PhaseBloatware'

    if ($script:OsBuild -lt 10240) {
        # ContentDeliveryManager and the CloudContent policies are Windows 10+ only
        Write-Log "$(T 'PreventTitle'): $(T 'NotSupportedOs')"
        Add-Result -Section $section -Item (T 'PreventTitle') -Status 'SKIPPED' -Detail (T 'NotSupportedOs')
        return
    }

    Set-PhaseProgress -Activity (T 'ProgPrevent') -Status 'CloudContent' -Current 1 -Total 2

    # Machine policy (Policy CSP "Experience"). Windows only honours these on Enterprise,
    # Education and IoT Enterprise; they are written everywhere so an edition upgrade keeps them.
    $cloud = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\CloudContent'
    if (-not $script:IsEnterpriseClass) { Write-Log "$(T 'PolicyEntOnly'): $cloud" }
    foreach ($name in 'DisableWindowsConsumerFeatures', 'DisableConsumerAccountStateContent', 'DisableCloudOptimizedContent') {
        Set-RegistryValue -Path $cloud -Name $name -Value 1 -Section $section
    }

    Set-PhaseProgress -Activity (T 'ProgPrevent') -Status (T 'PreventDefault') -Current 2 -Total 2

    # Per-user settings - these work on every edition, Home and Pro included.
    # Not documented by Microsoft; these are the values the Settings toggles write.
    $cdmValues = [ordered]@{
        'SilentInstalledAppsEnabled'      = 0   # silent installs of "suggested" apps
        'OemPreInstalledAppsEnabled'      = 0   # OEM-promoted apps
        'PreInstalledAppsEnabled'         = 0   # Microsoft-promoted apps
        'PreInstalledAppsEverEnabled'     = 0
        'SystemPaneSuggestionsEnabled'    = 0   # suggested apps in Start (Windows 10)
        'SoftLandingEnabled'              = 0   # tips and suggestions notifications
        'SubscribedContent-338388Enabled' = 0   # "Show suggestions occasionally in Start"
        'SubscribedContent-338389Enabled' = 0   # "Get tips, tricks and suggestions"
        'SubscribedContent-310093Enabled' = 0   # Windows welcome experience after updates
        'SubscribedContent-353694Enabled' = 0   # suggested content in Settings
        'SubscribedContent-353696Enabled' = 0   # suggested content in Settings
    }

    # Legacy Copilot sidebar (Windows 10 21H2/22H2 and Windows 11 22H2/23H2 builds that have it).
    # Policy CSP WindowsAI/TurnOffWindowsCopilot is user-scope only, so it goes in every profile.
    # Pro, Enterprise and Education honour it; the newer Copilot app is removed as a package instead.
    $copilotPolicy = $script:OsBuild -ge 19044
    if ($copilotPolicy -and $script:IsHome) { Write-Log "$(T 'HomeEditionNote'): TurnOffWindowsCopilot" -Level 'WARN' }

    $action = {
        param($root, $label, $isDefault)
        $cdm = "$root\Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager"
        if (-not (Test-Path -LiteralPath $cdm)) { New-Item -Path $cdm -Force -ErrorAction Stop | Out-Null }
        foreach ($name in $cdmValues.Keys) {
            New-ItemProperty -LiteralPath $cdm -Name $name -Value $cdmValues[$name] -PropertyType DWord -Force -ErrorAction Stop | Out-Null
        }
        # Pending suggestions that Windows has already queued for this profile
        foreach ($sub in 'Subscriptions', 'SuggestedApps') {
            if (Test-Path -LiteralPath "$cdm\$sub") { Remove-Item -LiteralPath "$cdm\$sub" -Recurse -Force -ErrorAction SilentlyContinue }
        }
        # Legacy Copilot sidebar off for this profile
        if ($copilotPolicy) {
            $copilotKey = "$root\Software\Policies\Microsoft\Windows\WindowsCopilot"
            if (-not (Test-Path -LiteralPath $copilotKey)) { New-Item -Path $copilotKey -Force -ErrorAction Stop | Out-Null }
            New-ItemProperty -LiteralPath $copilotKey -Name 'TurnOffWindowsCopilot' -Value 1 -PropertyType DWord -Force -ErrorAction Stop | Out-Null
        }
        # New profiles run OneDriveSetup at first sign-in, reinstalling OneDrive for every new user
        if ($isDefault) {
            $run = "$root\Software\Microsoft\Windows\CurrentVersion\Run"
            if ((Test-Path -LiteralPath $run) -and (Get-ItemProperty -LiteralPath $run -Name 'OneDriveSetup' -ErrorAction SilentlyContinue)) {
                Remove-ItemProperty -LiteralPath $run -Name 'OneDriveSetup' -Force -ErrorAction Stop
                Write-Log (T 'OneDriveNewUsers') -Level 'SUCCESS'
                Add-Result -Section (T 'PhaseBloatware') -Item 'OneDrive (new users)' -Status 'OK' -Detail (T 'OneDriveNewUsers')
            }
        }
    }

    foreach ($r in @(Invoke-ForEachUserHive -Action $action)) {
        if ($r.Ok) {
            Write-Log "$(T 'PreventHiveOK'): $($r.Label)" -Level 'SUCCESS'
            Add-Result -Section $section -Item "$(T 'PreventTitle'): $($r.Label)" -Status 'OK' -Detail (T 'PreventHiveOK')
            $script:Summary.HardeningApplied++
        } else {
            Write-Log "$(T 'PreventHiveFail') $($r.Label): $($r.Error)" -Level 'WARN'
            Add-Result -Section $section -Item "$(T 'PreventTitle'): $($r.Label)" -Status 'WARN' -Detail $r.Error
            $script:Summary.HardeningFailed++
        }
    }

    Clear-PhaseProgress
}

# ================================
# HTML Report Generator
# ================================

function Export-HtmlReport {
    param([string]$OverallStatus)
    Write-Log "$(T 'PhaseReporting')..."

    Set-PhaseProgress -Activity (T 'PhaseReporting') -Status (T 'ProgReportCollect') -Current 1 -Total 3

    $os          = $script:OsInfo
    $cpu         = ConvertTo-HtmlSafe (Get-CimInstance Win32_Processor | Select-Object -First 1).Name
    $osCaption   = ConvertTo-HtmlSafe $os.Caption
    $editionRaw  = if ($script:EditionId) { $script:EditionId } else {
                       switch -Regex ($os.Caption) {
                           '\bHome\b'       { 'Home';       break }
                           '\bEducation\b'  { 'Education';  break }
                           '\bEnterprise\b' { 'Enterprise'; break }
                           '\bPro\b'        { 'Pro';        break }
                           '\bServer\b'     { 'Server';     break }
                           default          { 'Unknown' }
                       }
                   }
    $osEdition   = ConvertTo-HtmlSafe $editionRaw
    # Build with update revision and release name, e.g. "22631.4602 (23H2)"
    $osBuild     = if ($script:OsBuildFull) { $script:OsBuildFull } else { "$($script:OsBuild)" }
    if ($script:OsDisplayVersion) { $osBuild = "$osBuild ($($script:OsDisplayVersion))" }
    $osBuild     = ConvertTo-HtmlSafe $osBuild
    $osArch      = ConvertTo-HtmlSafe $(if ($script:OsArch) { $script:OsArch } else { '-' })
    $ramGB       = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1)
    $uptimeHrs   = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
    $duration     = (Get-Date) - $script:StartTime
    $durationMins = [Math]::Floor($duration.TotalMinutes)
    $durationSecs = $duration.Seconds
    $durationFmt  = "${durationMins}m ${durationSecs}s"
    $timestamp    = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'

    Set-PhaseProgress -Activity (T 'PhaseReporting') -Status (T 'ProgReportBuild') -Current 2 -Total 3

    $badgeColor = switch ($OverallStatus) {
        'SUCCESS' { '#22c55e' }
        'WARNING' { '#f59e0b' }
        default   { '#ef4444' }
    }

    $sections  = $script:Results | Group-Object { $_.Section }
    $tableRows = foreach ($section in $sections) {
        "<tr class='section-header'><td colspan='3'>$(ConvertTo-HtmlSafe $section.Name)</td></tr>"
        foreach ($r in $section.Group) {
            $css  = switch ($r.Status) { 'OK'{'status-ok'} 'SKIPPED'{'status-skipped'} 'WARN'{'status-warn'} 'FAILED'{'status-failed'} }
            $icon = switch ($r.Status) { 'OK'{'&#10003;'}  'SKIPPED'{'&#8212;'}        'WARN'{'&#9888;'}     'FAILED'{'&#10007;'}      }
            "<tr><td>$(ConvertTo-HtmlSafe $r.Item)</td><td class='$css'>$icon $($r.Status)</td><td>$(ConvertTo-HtmlSafe $r.Detail)</td></tr>"
        }
    }

    $logRows = ($script:EventLog | Select-Object -Last 200) | ForEach-Object {
        $css = switch ($_.Level) { 'ERROR'{'log-error'} 'WARN'{'log-warn'} 'SUCCESS'{'log-success'} 'SECTION'{'log-section'} default{''} }
        "<tr class='$css'><td>$($_.Timestamp)</td><td>$($_.Level)</td><td>$(ConvertTo-HtmlSafe $_.Message)</td></tr>"
    }

    # Localized HTML labels
    $lHtmlTitle       = T 'HtmlTitle'
    $lGenerated       = T 'HtmlGenerated'
    $lSysInfo         = T 'HtmlSysInfo'
    $lSummary         = T 'HtmlSummary'
    $lResults         = T 'HtmlResults'
    $lEventLog        = T 'HtmlEventLog'
    $lHostname        = T 'HtmlHostname'
    $lOS              = T 'HtmlOS'
    $lCPU             = T 'HtmlCPU'
    $lRAM             = T 'HtmlRAM'
    $lUptime          = T 'HtmlUptime'
    $lRunTime         = T 'HtmlRunTime'
    $lVersion         = T 'HtmlVersion'
    $lTechnician      = T 'HtmlTechnician'
    $lItem            = T 'HtmlItem'
    $lStatus          = T 'HtmlStatus'
    $lDetail          = T 'HtmlDetail'
    $lTimestamp       = T 'HtmlTimestamp'
    $lLevel           = T 'HtmlLevel'
    $lMessage         = T 'HtmlMessage'
    $lAppsOK          = T 'HtmlAppsOK'
    $lAppsFail        = T 'HtmlAppsFail'
    $lAppxRemoved     = T 'HtmlAppxRemoved'
    $lCapsRemoved     = T 'HtmlCapsRemoved'
    $lConfigOK        = T 'HtmlConfigOK'
    $lConfigFail      = T 'HtmlConfigFail'
    $lMcAfee          = T 'HtmlMcAfee'
    $lHrs             = T 'HtmlHrs'
    $lEdition         = T 'HtmlEdition'
    $lBuild           = T 'HtmlBuild'
    $lArch            = T 'HtmlArch'

    # Update mode replaces the install phase, so show its counters instead
    if ($script:UpdateMode) {
        $appCounters = @(
            "<div class=`"counter-card`"><div class=`"num num-ok`">$($script:Summary.AppsUpdated)</div><div class=`"lbl`">$(T 'HtmlAppsUpdated')</div></div>"
            "<div class=`"counter-card`"><div class=`"num num-fail`">$($script:Summary.AppsUpdateFailed)</div><div class=`"lbl`">$(T 'HtmlAppsUpdFail')</div></div>"
            "<div class=`"counter-card`"><div class=`"num num-info`">$($script:Summary.AppsSkipped)</div><div class=`"lbl`">$(T 'HtmlAppsSkipped')</div></div>"
        ) -join "`n  "
    } else {
        $appCounters = @(
            "<div class=`"counter-card`"><div class=`"num num-ok`">$($script:Summary.AppsInstalled)</div><div class=`"lbl`">$lAppsOK</div></div>"
            "<div class=`"counter-card`"><div class=`"num num-fail`">$($script:Summary.AppsFailed)</div><div class=`"lbl`">$lAppsFail</div></div>"
        ) -join "`n  "
    }

    $rebootHtml = if ($script:Summary.RebootNeeded) {
        "<div class=`"reboot`">$(ConvertTo-HtmlSafe (T 'SumReboot'))</div>"
    } else { '' }

    $html = @"
<!DOCTYPE html>
<html lang="$resolvedLang">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>$lHtmlTitle - $env:COMPUTERNAME</title>
<style>
  :root {
    --bg:      #0f172a; --surface: #1e293b; --border: #334155;
    --text:    #e2e8f0; --muted:   #94a3b8;
    --ok:      #22c55e; --warn:    #f59e0b; --fail:   #ef4444;
    --skip:    #64748b; --accent:  #38bdf8;
  }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { background: var(--bg); color: var(--text); font-family: 'Segoe UI', system-ui, sans-serif;
         font-size: 14px; padding: 32px 24px; max-width: 1100px; margin: 0 auto; }
  h1   { font-size: 1.6rem; font-weight: 700; margin-bottom: 4px; }
  h2   { font-size: 1.05rem; font-weight: 600; color: var(--accent); margin: 28px 0 12px; }
  .subtitle { color: var(--muted); font-size: 0.85rem; margin-bottom: 24px; }
  .badge { display: inline-block; padding: 6px 20px; border-radius: 9999px; font-weight: 700;
           font-size: 0.9rem; color: #fff; background: $badgeColor; margin-bottom: 28px; }
  .info-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(200px,1fr)); gap: 12px; margin-bottom: 28px; }
  .info-card { background: var(--surface); border: 1px solid var(--border); border-radius: 8px; padding: 14px 16px; }
  .info-card .label { font-size: 0.72rem; color: var(--muted); text-transform: uppercase; letter-spacing: .05em; }
  .info-card .value { font-size: 0.95rem; font-weight: 600; margin-top: 4px; }
  .counter-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(155px,1fr)); gap: 12px; margin-bottom: 28px; }
  .counter-card { background: var(--surface); border: 1px solid var(--border); border-radius: 8px;
                  padding: 16px; text-align: center; }
  .counter-card .num { font-size: 2rem; font-weight: 700; line-height: 1; }
  .counter-card .lbl { font-size: 0.72rem; color: var(--muted); margin-top: 6px; }
  .num-ok   { color: var(--ok);    }
  .num-warn { color: var(--warn);  }
  .num-fail { color: var(--fail);  }
  .num-info { color: var(--accent);}
  .table-wrap { background: var(--surface); border: 1px solid var(--border);
                border-radius: 8px; overflow: hidden; margin-bottom: 28px; }
  table  { width: 100%; border-collapse: collapse; }
  th     { background: #0f172a; color: var(--muted); text-transform: uppercase;
           font-size: 0.72rem; letter-spacing: .06em; padding: 10px 14px; text-align: left; }
  td     { padding: 9px 14px; border-top: 1px solid var(--border); vertical-align: top; word-break: break-all; }
  tr:hover td { background: rgba(255,255,255,.03); }
  tr.section-header td { background: #0f172a; color: var(--accent); font-weight: 600;
                         font-size: 0.78rem; text-transform: uppercase; letter-spacing: .06em; padding: 8px 14px; }
  .status-ok      { color: var(--ok);   font-weight: 600; }
  .status-skipped { color: var(--skip); }
  .status-warn    { color: var(--warn); font-weight: 600; }
  .status-failed  { color: var(--fail); font-weight: 600; }
  tr.log-error   td { color: var(--fail);   }
  tr.log-warn    td { color: var(--warn);   }
  tr.log-success td { color: var(--ok);     }
  tr.log-section td { color: var(--accent); font-weight: 600; }
  details summary { cursor: pointer; color: var(--accent); font-weight: 600;
                    font-size: 1.05rem; margin: 28px 0 12px; user-select: none; }
  footer { margin-top: 40px; color: var(--muted); font-size: 0.78rem; text-align: center; }
  .reboot { background: rgba(245,158,11,.12); border: 1px solid var(--warn); color: var(--warn);
            border-radius: 8px; padding: 12px 16px; font-weight: 600; margin-bottom: 28px; }
</style>
</head>
<body>

<h1>&#128187; $lHtmlTitle</h1>
<div class="subtitle">$lGenerated $timestamp &nbsp;|&nbsp; Pacific Northwest Computers</div>
<div class="badge">$OverallStatus</div>
$rebootHtml

<h2>$lSysInfo</h2>
<div class="info-grid">
  <div class="info-card"><div class="label">$lHostname</div><div class="value">$env:COMPUTERNAME</div></div>
  <div class="info-card"><div class="label">$lOS</div><div class="value">$osCaption</div></div>
  <div class="info-card"><div class="label">$lEdition</div><div class="value">$osEdition</div></div>
  <div class="info-card"><div class="label">$lBuild</div><div class="value">$osBuild</div></div>
  <div class="info-card"><div class="label">$lArch</div><div class="value">$osArch</div></div>
  <div class="info-card"><div class="label">$lCPU</div><div class="value">$cpu</div></div>
  <div class="info-card"><div class="label">$lRAM</div><div class="value">$ramGB GB</div></div>
  <div class="info-card"><div class="label">$lUptime</div><div class="value">$uptimeHrs $lHrs</div></div>
  <div class="info-card"><div class="label">$lRunTime</div><div class="value">$durationFmt</div></div>
  <div class="info-card"><div class="label">$lVersion</div><div class="value">$($script:Version)</div></div>
  <div class="info-card"><div class="label">$lTechnician</div><div class="value">PNWC</div></div>
</div>

<h2>$lSummary</h2>
<div class="counter-grid">
  $appCounters
  <div class="counter-card"><div class="num num-info">$($script:Summary.AppxRemoved)</div><div class="lbl">$lAppxRemoved</div></div>
  <div class="counter-card"><div class="num num-info">$($script:Summary.CapabilitiesRemoved)</div><div class="lbl">$lCapsRemoved</div></div>
  <div class="counter-card"><div class="num num-ok">$($script:Summary.HardeningApplied)</div><div class="lbl">$lConfigOK</div></div>
  <div class="counter-card"><div class="num num-warn">$($script:Summary.HardeningFailed)</div><div class="lbl">$lConfigFail</div></div>
  <div class="counter-card"><div class="num num-info">$($script:Summary.McAfeeRemoved)</div><div class="lbl">$lMcAfee</div></div>
</div>

<h2>$lResults</h2>
<div class="table-wrap">
<table>
  <thead><tr><th>$lItem</th><th>$lStatus</th><th>$lDetail</th></tr></thead>
  <tbody>
$($tableRows -join "`n")
  </tbody>
</table>
</div>

<details>
  <summary>&#128196; $lEventLog</summary>
  <div class="table-wrap">
  <table>
    <thead><tr><th>$lTimestamp</th><th>$lLevel</th><th>$lMessage</th></tr></thead>
    <tbody>
$($logRows -join "`n")
    </tbody>
  </table>
  </div>
</details>

<footer>Pacific Northwest Computers &nbsp;&bull;&nbsp; pnwcomputers@pm.me &nbsp;&bull;&nbsp; 360-624-7379</footer>
</body>
</html>
"@

    try {
        Set-PhaseProgress -Activity (T 'PhaseReporting') -Status (T 'ProgReportWrite') -Current 3 -Total 3
        $html | Set-Content -Path $ReportPath -Encoding UTF8 -Force -ErrorAction Stop
        Write-Log "$(T 'ReportSaved'): $ReportPath" -Level 'SUCCESS'
    }
    catch {
        Write-Log "$(T 'ReportFail'): $($_.Exception.Message)" -Level 'WARN'
        # Same fallback as the log: the script folder may be read-only
        try {
            $fallbackDir = Join-Path $env:ProgramData 'DeployWorkstation'
            New-Item -Path $fallbackDir -ItemType Directory -Force -ErrorAction SilentlyContinue | Out-Null
            $script:ReportPath = Join-Path $fallbackDir (Split-Path $ReportPath -Leaf)
            $html | Set-Content -Path $script:ReportPath -Encoding UTF8 -Force -ErrorAction Stop
            Write-Log "$(T 'ReportSaved'): $script:ReportPath" -Level 'SUCCESS'
        }
        catch {
            Write-Log "$(T 'ReportFail'): $($_.Exception.Message)" -Level 'WARN'
        }
    }
    finally {
        Clear-PhaseProgress
    }
}

# Machine-readable reports are opt-in. Keep the schema independent of the
# localized console and HTML text and do not embed the raw event log.
function New-StructuredRunReport {
    param(
        [ValidateSet('SUCCESS','WARNING','FAILED')][string]$OverallStatus,
        [ValidateSet(0,1,2)][int]$ExitCode,
        [string]$FatalError = ''
    )
    $finished = Get-Date
    $results = @($script:Results | ForEach-Object {
        [pscustomobject][ordered]@{
            Section = [string]$_.Section
            Item    = [string]$_.Item
            Status  = [string]$_.Status
            Detail  = [string]$_.Detail
        }
    })
    [pscustomobject][ordered]@{
        SchemaVersion = 1
        RunId         = [guid]::NewGuid().ToString('D')
        ScriptVersion = [string]$script:Version
        StartedUtc    = $script:StartTime.ToUniversalTime().ToString('o')
        FinishedUtc   = $finished.ToUniversalTime().ToString('o')
        ComputerName  = [string]$env:COMPUTERNAME
        OsBuild       = [int]$script:OsBuild
        OsUbr         = [int]$script:OsUbr
        OsRelease     = [string]$script:OsDisplayVersion
        OsArchitecture = [string]$script:OsArch
        Mode          = if ($script:UpdateMode) { 'UPDATE' } else { 'DEPLOY' }
        OverallStatus = $OverallStatus
        ExitCode      = $ExitCode
        RebootNeeded  = [bool]$script:Summary.RebootNeeded
        FatalError    = $FatalError
        Summary       = $script:Summary
        Results       = $results
    }
}

function Protect-SpreadsheetCell {
    param([string]$Text)
    # CSV quoting alone does not prevent a spreadsheet from interpreting a cell
    # as a formula. Preserve the unaltered value in the JSON export.
    if ($Text -match '^(\s*[=+\-@]|[\t\r\n])') { return "'" + $Text }
    return $Text
}

function ConvertTo-StructuredRunCsv {
    param([psobject]$Report)
    $rows = @(
        [pscustomobject][ordered]@{ RecordType='RUN'; Section=''; Item=''; Status=$Report.OverallStatus; Detail=$Report.FatalError }
        foreach ($row in $Report.Results) {
            [pscustomobject][ordered]@{ RecordType='RESULT'; Section=$row.Section; Item=$row.Item; Status=$row.Status; Detail=$row.Detail }
        }
    )
    $rows | ForEach-Object {
        [pscustomobject][ordered]@{
            SchemaVersion = $Report.SchemaVersion
            RunId         = $Report.RunId
            FinishedUtc   = $Report.FinishedUtc
            ComputerName  = Protect-SpreadsheetCell $Report.ComputerName
            Mode          = $Report.Mode
            ExitCode      = $Report.ExitCode
            RebootNeeded  = $Report.RebootNeeded
            RecordType    = $_.RecordType
            Section       = Protect-SpreadsheetCell $_.Section
            Item          = Protect-SpreadsheetCell $_.Item
            Status        = $_.Status
            Detail        = Protect-SpreadsheetCell $_.Detail
        }
    } | ConvertTo-Csv -NoTypeInformation -Delimiter ',' -ErrorAction Stop
}

function Write-NewRunReportFile {
    param([string]$Path, [string]$Content, [System.Text.Encoding]$Encoding)
    # Same-directory rename keeps a partial write out of the final path.
    # Two-argument File.Move fails rather than replacing an existing report.
    $temporary = Join-Path (Split-Path -Parent $Path) ('.dwt-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try {
        [System.IO.File]::WriteAllText($temporary, $Content, $Encoding)
        [System.IO.File]::Move($temporary, $Path)
    } finally {
        if ([System.IO.File]::Exists($temporary)) {
            try { [System.IO.File]::Delete($temporary) } catch {}
        }
    }
}

function Export-StructuredRunReports {
    param([string]$Directory, [psobject]$Report)
    try {
        $provider = $null
        $drive = $null
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Directory, [ref]$provider, [ref]$drive)
        if ($provider.Name -ne 'FileSystem') { throw 'Report directory must use the FileSystem provider.' }
        [System.IO.Directory]::CreateDirectory($resolved) | Out-Null
    } catch {
        Write-Log ("{0} ({1}): {2}" -f (T 'StructuredReportFailed'), $Directory, $_.Exception.Message) -Level 'WARN'
        return
    }
    $stem = 'DeployWorkstation-' + $Report.RunId
    foreach ($format in 'json','csv') {
        $path = Join-Path $resolved "$stem.$format"
        try {
            if ($format -eq 'json') {
                $content = ConvertTo-Json -InputObject $Report -Depth 6 -ErrorAction Stop
            } else {
                $content = (ConvertTo-StructuredRunCsv -Report $Report) -join [Environment]::NewLine
            }
            $encoding = [System.Text.UTF8Encoding]::new(($format -eq 'csv'))
            Write-NewRunReportFile -Path $path -Content ($content + [Environment]::NewLine) -Encoding $encoding
            Write-Log ("{0}: {1}" -f (T 'StructuredReportSaved'), $path)
        } catch {
            Write-Log ("{0} ({1}): {2}" -f (T 'StructuredReportFailed'), $path, $_.Exception.Message) -Level 'WARN'
        }
    }
}

function Export-RequestedStructuredRunReport {
    param([string]$Directory, [string]$OverallStatus, [int]$ExitCode, [string]$FatalError = '')
    if (-not $Directory) { return }
    try {
        $runReport = New-StructuredRunReport -OverallStatus $OverallStatus -ExitCode $ExitCode -FatalError $FatalError
        Export-StructuredRunReports -Directory $Directory -Report $runReport
    } catch {
        Write-Log ("{0}: {1}" -f (T 'StructuredReportFailed'), $_.Exception.Message) -Level 'WARN'
    }
}

# The shared case is opt-in; the single-file utility and its existing report
# interfaces continue to work without the adjacent toolkit module.
function Initialize-RequestedDeploymentCase {
    param([string]$Root, [string]$Id, [string]$ModulePath)
    if (-not $Root -and -not $Id) { return $null }
    if (-not $Root -or -not $Id) { throw 'CaseRoot and CaseId must be supplied together.' }
    Import-Module -Name $ModulePath -Force -ErrorAction Stop
    Initialize-PnwcCase -CaseRoot $Root -CaseId $Id
}

function Export-DeploymentCaseResult {
    param([string]$OverallStatus, [int]$ExitCode, [string]$FatalError = '')
    if (-not $script:ToolkitCase) { return $true }
    try {
        $report = New-StructuredRunReport -OverallStatus $OverallStatus -ExitCode $ExitCode -FatalError $FatalError
        $caseStatus = switch ($OverallStatus) {
            'FAILED' { 'Failed' }
            'WARNING' { 'Partial' }
            default {
                # Existing process codes count specific counters. Preserve that
                # interface while retaining any item-level warnings in the case.
                if (@($report.Results | Where-Object { $_.Status -in @('WARN','FAIL','FAILED','ERROR') }).Count) { 'Partial' }
                else { 'Succeeded' }
            }
        }
        $null = Write-PnwcStageResult -CaseDirectory $script:ToolkitCase.CaseDirectory `
            -Tool 'DeployWorkstation' -ToolVersion $script:Version -Status $caseStatus `
            -Summary ("Workstation {0}: {1}; restart required: {2}." -f $report.Mode, $caseStatus, $report.RebootNeeded) `
            -NativeExitCode $ExitCode -Details ([ordered]@{
                run = $report
                limits = @('Execution results only; not a health or deployment certification.',
                    'Legacy HTML and log paths are independent of the case unless explicitly selected.',
                    'A forcibly terminated run may have no final stage result.')
            }) -ErrorAction Stop
        return $true
    } catch {
        Write-Log ("Could not save PNWC case result: {0}" -f $_.Exception.Message) -Level 'WARN'
        return $false
    }
}

# ================================
# Console Summary
# ================================

function Write-ConsoleSummary {
    $border = '=' * 52
    Write-Log $border -Level 'SECTION'
    Write-Log (T 'SumTitle') -Level 'SECTION'
    Write-Log $border -Level 'SECTION'
    if ($script:UpdateMode) {
        Write-Log "$( (T 'SumAppsUpdated')    ) : $($script:Summary.AppsUpdated)"
        Write-Log "$( (T 'SumAppsUpdateFail') ) : $($script:Summary.AppsUpdateFailed)"
        Write-Log "$( (T 'SumAppsSkipped')    ) : $($script:Summary.AppsSkipped)"
    } else {
        Write-Log "$( (T 'SumAppsOK')    ) : $($script:Summary.AppsInstalled)"
        Write-Log "$( (T 'SumAppsFail')  ) : $($script:Summary.AppsFailed)"
    }
    Write-Log "$( (T 'SumAppx')      ) : $($script:Summary.AppxRemoved)"
    Write-Log "$( (T 'SumCaps')      ) : $($script:Summary.CapabilitiesRemoved)"
    Write-Log "$( (T 'SumConfigOK')  ) : $($script:Summary.HardeningApplied)"
    Write-Log "$( (T 'SumConfigFail')) : $($script:Summary.HardeningFailed)"
    Write-Log "$( (T 'SumMcAfee')    ) : $($script:Summary.McAfeeRemoved)"
    if ($script:Summary.RebootNeeded) {
        Write-Log (T 'SumReboot') -Level 'WARN'
    }
    Write-Log $border -Level 'SECTION'
}

# ================================
# Main Execution
# ================================

# Overall progress weights (must total 100)
# Phases: Init=5, Bloatware=35, Apps=40, Config=15, Report=5
$script:PhasePct = @{ Init = 5; BloatStart = 5; BloatEnd = 40; AppsStart = 40; AppsEnd = 80; ConfigStart = 80; ConfigEnd = 95; Done = 100 }

# Process exit code: 0 = success, 1 = critical error, 2 = completed with warnings
$script:ExitCode = 0
$script:AppsSkippedNoWinget = $false
$script:ToolkitCase = $null

try {
    # Fail before package/system changes when a requested case cannot be opened.
    $script:ToolkitCase = Initialize-RequestedDeploymentCase -Root $CaseRoot -Id $CaseId `
        -ModulePath (Join-Path $scriptRoot 'toolkit\PNWC.Toolkit.psm1')
    Set-OverallProgress -Status (T 'ManagingSources') -Percent $script:PhasePct.Init

    # winget is needed only for app install/update and the winget uninstall pass.
    # Without it the run continues: Store app removal, McAfee removal and configuration
    # do not depend on it (pre-5.5 versions aborted the whole run here).
    if ($script:LegacyOs) {
        Write-Log (T 'LegacyMode') -Level 'WARN'
    } elseif (-not ($SkipAppInstall -and $SkipBloatwareRemoval)) {
        $wingetResult = @(Install-WingetIfNeeded)
        $script:WingetAvailable = ($wingetResult.Count -gt 0 -and $wingetResult[-1] -eq $true)
        if ($script:WingetAvailable) {
            Initialize-WingetSources
        } else {
            Write-Log "$(T 'WingetRequired') $(T 'WingetUnavailable')" -Level 'WARN'
        }
    }

    if (-not $SkipBloatwareRemoval) {
        Set-OverallProgress -Status (T 'PhaseBloatware') -Percent $script:PhasePct.BloatStart
        Write-Log "=== $(T 'PhaseBloatware') ===" -Level 'SECTION'
        # winget pass (catches the desktop/Win32 editions the Appx pass can't see) - see $script:WingetRemovalApps
        if ($script:WingetAvailable) {
            Remove-WingetApps -Apps $script:WingetRemovalApps
        } else {
            Add-Result -Section (T 'PhaseBloatware') -Item 'winget uninstall' -Status 'SKIPPED' -Detail (T 'WingetSkipped')
        }
        Remove-AppxPackages
        Remove-OneDriveOem
        Remove-WindowsCapabilities
        Remove-McAfeeProducts
        Disable-SponsoredApps
        Set-OverallProgress -Status "$(T 'PhaseBloatware') - Complete" -Percent $script:PhasePct.BloatEnd
        Write-Log "=== $(T 'PhaseBloatware') COMPLETE ===" -Level 'SUCCESS'
    } else {
        Write-Log (T 'SkipBloatware')
    }

    if (-not $SkipAppInstall -and -not $script:WingetAvailable) {
        $appPhase = if ($UpdateApps) { T 'PhaseUpdate' } else { T 'PhaseApps' }
        Write-Log "$appPhase - $(T 'WingetSkipped')" -Level 'WARN'
        Add-Result -Section $appPhase -Item 'winget' -Status 'WARN' -Detail (T 'WingetSkipped')
        $script:AppsSkippedNoWinget = $true
    } elseif (-not $SkipAppInstall) {
        if ($UpdateApps) {
            Set-OverallProgress -Status (T 'PhaseUpdate') -Percent $script:PhasePct.AppsStart
            Write-Log "=== $(T 'PhaseUpdate') ===" -Level 'SECTION'
            Update-InstalledApps
            Set-OverallProgress -Status "$(T 'PhaseUpdate') - Complete" -Percent $script:PhasePct.AppsEnd
            Write-Log "=== $(T 'PhaseUpdate') COMPLETE ===" -Level 'SUCCESS'
        } else {
            Set-OverallProgress -Status (T 'PhaseApps') -Percent $script:PhasePct.AppsStart
            Write-Log "=== $(T 'PhaseApps') ===" -Level 'SECTION'
            Install-StandardApps
            Set-OverallProgress -Status "$(T 'PhaseApps') - Complete" -Percent $script:PhasePct.AppsEnd
            Write-Log "=== $(T 'PhaseApps') COMPLETE ===" -Level 'SUCCESS'
        }
    } else {
        Write-Log (T 'SkipApps')
    }

    if (-not $SkipSystemConfig) {
        Set-OverallProgress -Status (T 'PhaseConfig') -Percent $script:PhasePct.ConfigStart
        Write-Log "=== $(T 'PhaseConfig') ===" -Level 'SECTION'
        Set-SystemConfiguration
        Set-OverallProgress -Status "$(T 'PhaseConfig') - Complete" -Percent $script:PhasePct.ConfigEnd
        Write-Log "=== $(T 'PhaseConfig') COMPLETE ===" -Level 'SUCCESS'
    } else {
        Write-Log (T 'SkipConfig')
    }

    Write-ConsoleSummary

    $overallStatus = if ($script:Summary.AppsFailed -gt 0 -or $script:Summary.HardeningFailed -gt 0 -or
                         $script:Summary.AppsUpdateFailed -gt 0 -or $script:AppsSkippedNoWinget) {
        'WARNING'
    } else {
        'SUCCESS'
    }
    if ($overallStatus -eq 'WARNING') { $script:ExitCode = 2 }

    Set-OverallProgress -Status (T 'PhaseReporting') -Percent $script:PhasePct.ConfigEnd
    Export-HtmlReport -OverallStatus $overallStatus
    if (-not (Export-DeploymentCaseResult -OverallStatus $overallStatus -ExitCode $script:ExitCode)) {
        $script:ExitCode = 2
        $overallStatus = 'WARNING'
    }
    Export-RequestedStructuredRunReport -Directory $StructuredReportDirectory -OverallStatus $overallStatus -ExitCode $script:ExitCode
    Set-OverallProgress -Status (T 'Completed') -Percent $script:PhasePct.Done

    Write-Log "===== $(T 'Completed') =====" -Level 'SUCCESS'
    Write-Host "`n*** $(T 'SetupComplete') ***" -ForegroundColor Green
    Write-Host "    Log    : $LogPath"          -ForegroundColor Gray
    Write-Host "    Report : $ReportPath"       -ForegroundColor Cyan
    if ($script:Summary.RebootNeeded) {
        Write-Host "`n$(T 'SumReboot')"         -ForegroundColor Yellow
    }
    if (-not $NoPause) {
        Write-Host "`n$(T 'PressEnter')"        -ForegroundColor Yellow
        Read-Host | Out-Null
    }
}
catch {
    $script:ExitCode = 1
    $fatalError = $_.Exception.Message
    Write-Log "$(T 'CriticalError'): $fatalError" -Level 'ERROR'
    try { Export-HtmlReport -OverallStatus 'FAILED' } catch {}
    $null = Export-DeploymentCaseResult -OverallStatus 'FAILED' -ExitCode $script:ExitCode -FatalError $fatalError
    Export-RequestedStructuredRunReport -Directory $StructuredReportDirectory -OverallStatus 'FAILED' -ExitCode $script:ExitCode -FatalError $fatalError
    Write-Host "`n*** $(T 'SetupFailed'): $LogPath ***" -ForegroundColor Red
    # Keep the window open so the error can be read (it closes on exit when relaunched elevated)
    if (-not $NoPause) {
        Write-Host "`n$(T 'PressEnter')"        -ForegroundColor Yellow
        try { Read-Host | Out-Null } catch {}
    }
}
finally {
    # Always clear progress bars - runs on success, failure, and Ctrl+C
    Write-Progress -Id 1 -Activity ' ' -Completed
    Write-Progress -Id 0 -Activity ' ' -Completed
}

exit $script:ExitCode
