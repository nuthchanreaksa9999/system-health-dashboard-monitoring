
#Requires -Version 5.1

<#
.SYNOPSIS
    Windows PC Optimization & Maintenance Toolkit

.DESCRIPTION
    Performs safe Windows maintenance, cleanup, system repair,
    disk optimization, network refresh, and system monitoring.

.NOTES
    Run PowerShell as Administrator.
    Compatible with Windows 10 and Windows 11.
    Does not disable essential services or Windows security.

    Log file:
    C:\PC-Maintenance\PC-Maintenance.log
#>

# ==========================================================
# PC OPTIMIZATION & MAINTENANCE TOOLKIT
# ==========================================================

$LogDirectory = "C:\PC-Maintenance"
$LogFile = Join-Path $LogDirectory "PC-Maintenance.log"

# ----------------------------------------------------------
# ADMINISTRATOR CHECK
# ----------------------------------------------------------

$CurrentUser = [Security.Principal.WindowsIdentity]::GetCurrent()
$Principal = New-Object Security.Principal.WindowsPrincipal($CurrentUser)

if (-not $Principal.IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)) {
    Write-Host "Please run PowerShell as Administrator!" -ForegroundColor Red
    exit
}

# ----------------------------------------------------------
# CREATE LOG DIRECTORY
# ----------------------------------------------------------

if (-not (Test-Path $LogDirectory)) {
    New-Item -Path $LogDirectory -ItemType Directory -Force | Out-Null
}

# ----------------------------------------------------------
# LOG FUNCTION
# ----------------------------------------------------------

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )

    $Time = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $Text = "[$Time] [$Level] $Message"

    Add-Content -Path $LogFile -Value $Text

    switch ($Level) {
        "ERROR" {
            Write-Host $Text -ForegroundColor Red
        }
        "SUCCESS" {
            Write-Host $Text -ForegroundColor Green
        }
        "WARNING" {
            Write-Host $Text -ForegroundColor Yellow
        }
        default {
            Write-Host $Text -ForegroundColor Cyan
        }
    }
}

# ----------------------------------------------------------
# SYSTEM INFORMATION
# ----------------------------------------------------------

function Get-SystemInformation {

    Write-Log "Collecting system information..."

    $OS = Get-CimInstance Win32_OperatingSystem
    $CPU = Get-CimInstance Win32_Processor
    $Computer = Get-CimInstance Win32_ComputerSystem

    $TotalRAM = [math]::Round(
        $Computer.TotalPhysicalMemory / 1GB, 2
    )

    $FreeRAM = [math]::Round(
        $OS.FreePhysicalMemory / 1MB, 2
    )

    $UsedRAM = [math]::Round(
        $TotalRAM - $FreeRAM, 2
    )

    Write-Host ""
    Write-Host "========== SYSTEM INFORMATION ==========" -ForegroundColor Green

    Write-Host "Computer Name : $env:COMPUTERNAME"
    Write-Host "Windows      : $($OS.Caption)"
    Write-Host "Version      : $($OS.Version)"
    Write-Host "CPU          : $($CPU.Name)"
    Write-Host "Total RAM    : $TotalRAM GB"
    Write-Host "Used RAM     : $UsedRAM GB"
    Write-Host "Free RAM     : $FreeRAM GB"

    Get-Volume |
        Where-Object DriveLetter |
        Select-Object DriveLetter, FileSystem,
        @{Name="SizeGB";Expression={
            [math]::Round($_.Size / 1GB, 2)
        }},
        @{Name="FreeGB";Expression={
            [math]::Round($_.SizeRemaining / 1GB, 2)
        }} |
        Format-Table -AutoSize

    Write-Log "System information collected." "SUCCESS"
}

# ----------------------------------------------------------
# CLEAN TEMPORARY FILES
# ----------------------------------------------------------

function Clear-TemporaryFiles {

    Write-Log "Starting temporary file cleanup..."

    $TempPaths = @(
        $env:TEMP,
        "$env:WINDIR\Temp"
    )

    foreach ($Path in $TempPaths) {

        if (Test-Path $Path) {

            Write-Log "Cleaning: $Path"

            Get-ChildItem -Path $Path -Force -ErrorAction SilentlyContinue |
                ForEach-Object {

                    try {
                        Remove-Item -Path $_.FullName `
                            -Recurse -Force -ErrorAction Stop

                    }
                    catch {
                        Write-Log "Skipped locked file: $($_.FullName)" "WARNING"
                    }
                }
        }
    }

    Write-Log "Temporary file cleanup completed." "SUCCESS"
}

# ----------------------------------------------------------
# SYSTEM FILE REPAIR
# ----------------------------------------------------------

function Repair-WindowsSystem {

    Write-Log "Starting DISM system image repair..."

    DISM.exe /Online /Cleanup-Image /RestoreHealth

    if ($LASTEXITCODE -ne 0) {
        Write-Log "DISM reported an error. Exit code: $LASTEXITCODE" "WARNING"
    }
    else {
        Write-Log "DISM completed successfully." "SUCCESS"
    }

    Write-Log "Starting System File Checker..."

    sfc.exe /scannow

    if ($LASTEXITCODE -ne 0) {
        Write-Log "SFC reported an error. Exit code: $LASTEXITCODE" "WARNING"
    }
    else {
        Write-Log "SFC completed successfully." "SUCCESS"
    }
}

# ----------------------------------------------------------
# DISK OPTIMIZATION
# ----------------------------------------------------------

function Optimize-SystemDrives {

    Write-Log "Starting Windows drive optimization..."

    $Volumes = Get-Volume |
        Where-Object {
            $_.DriveLetter -and
            $_.DriveType -eq "Fixed" -and
            $_.FileSystem -eq "NTFS"
        }

    foreach ($Volume in $Volumes) {

        $Drive = $Volume.DriveLetter

        Write-Log "Optimizing drive $Drive`:"

        try {
            Optimize-Volume -DriveLetter $Drive -Verbose
            Write-Log "Drive $Drive`: optimization completed." "SUCCESS"
        }
        catch {
            Write-Log "Drive $Drive`: optimization failed." "ERROR"
        }
    }
}

# ----------------------------------------------------------
# NETWORK REFRESH
# ----------------------------------------------------------

function Refresh-Network {

    Write-Log "Refreshing DNS cache..."

    ipconfig.exe /flushdns

    Write-Log "DNS cache refreshed." "SUCCESS"

    Write-Host ""
    Write-Host "Winsock reset requires a reboot and may affect VPN or network software." -ForegroundColor Yellow

    $Confirm = Read-Host "Do you want to reset Winsock? (Y/N)"

    if ($Confirm -eq "Y") {

        Write-Log "Resetting Winsock..."

        netsh.exe winsock reset

        Write-Log "Winsock reset requested. Restart Windows to apply." "WARNING"
    }
}

# ----------------------------------------------------------
# WINDOWS SERVICE HEALTH
# ----------------------------------------------------------

function Check-SystemServices {

    Write-Log "Checking important Windows services..."

    $Services = @(
        "AudioSrv",
        "Dhcp",
        "Dnscache",
        "EventLog",
        "LanmanWorkstation",
        "WlanSvc",
        "BITS",
        "wuauserv"
    )

    foreach ($ServiceName in $Services) {

        $Service = Get-Service -Name $ServiceName `
            -ErrorAction SilentlyContinue

        if ($Service) {

            Write-Host "$($Service.DisplayName) : $($Service.Status)"

            if ($Service.Status -ne "Running") {

                Write-Log "$ServiceName is not running." "WARNING"
            }
        }
    }

    Write-Log "Service health check completed." "SUCCESS"
}

# ----------------------------------------------------------
# STARTUP APPLICATION REPORT
# ----------------------------------------------------------

function Get-StartupApplications {

    Write-Log "Checking startup applications..."

    $StartupPaths = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
    )

    foreach ($Path in $StartupPaths) {

        if (Test-Path $Path) {

            Write-Host ""
            Write-Host "Startup entries: $Path" -ForegroundColor Yellow

            Get-ItemProperty -Path $Path |
                Select-Object -Property * |
                Format-List
        }
    }

    Write-Log "Startup report completed." "SUCCESS"
}

# ----------------------------------------------------------
# POWER PLAN REPORT
# ----------------------------------------------------------

function Get-PowerPlan {

    Write-Log "Checking current power plan..."

    powercfg.exe /getactivescheme

    Write-Log "Power plan report completed." "SUCCESS"
}

# ----------------------------------------------------------
# FULL MAINTENANCE
# ----------------------------------------------------------

function Start-FullMaintenance {

    Write-Log "========== FULL MAINTENANCE STARTED =========="

    Clear-TemporaryFiles

    Get-SystemInformation

    Check-SystemServices

    Get-StartupApplications

    Get-PowerPlan

    Optimize-SystemDrives

    Repair-WindowsSystem

    Write-Log "========== FULL MAINTENANCE COMPLETED ==========" "SUCCESS"

    Write-Host ""
    Write-Host "Maintenance completed!" -ForegroundColor Green
    Write-Host "Log file: $LogFile" -ForegroundColor Cyan
    Write-Host "Restart Windows if required." -ForegroundColor Yellow
}

# ----------------------------------------------------------
# MAIN MENU
# ----------------------------------------------------------

function Show-MainMenu {

    Clear-Host

    Write-Host "============================================" -ForegroundColor Cyan
    Write-Host "    WINDOWS PC OPTIMIZATION TOOLKIT" -ForegroundColor Green
    Write-Host "============================================" -ForegroundColor Cyan

    Write-Host ""
    Write-Host "1. Full PC Maintenance"
    Write-Host "2. Clean Temporary Files"
    Write-Host "3. Repair Windows System (DISM + SFC)"
    Write-Host "4. Optimize Disk Drives"
    Write-Host "5. Refresh Network DNS / Optional Winsock"
    Write-Host "6. Check System Services"
    Write-Host "7. Startup Application Report"
    Write-Host "8. System Information"
    Write-Host "9. Check Power Plan"
    Write-Host "0. Exit"

    Write-Host ""
}

# ----------------------------------------------------------
# EXECUTION
# ----------------------------------------------------------

do {

    Show-MainMenu

    $Choice = Read-Host "Select an option"

    switch ($Choice) {

        "1" { Start-FullMaintenance }

        "2" { Clear-TemporaryFiles }

        "3" { Repair-WindowsSystem }

        "4" { Optimize-SystemDrives }

        "5" { Refresh-Network }

        "6" { Check-SystemServices }

        "7" { Get-StartupApplications }

        "8" { Get-SystemInformation }

        "9" { Get-PowerPlan }

        "0" {
            Write-Log "Maintenance toolkit closed."
            exit
        }

        default {
            Write-Host "Invalid selection!" -ForegroundColor Red
        }
    }

    Write-Host ""
    Read-Host "Press Enter to continue"

} while ($true)
