#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Offline Windows PC Optimization Toolkit V2
.DESCRIPTION
    Local maintenance, resource snapshots, disk/service checks, reports,
    and a self-contained HTML dashboard. No internet or external modules required.
    Windows 10/11; Windows PowerShell 5.1.
.NOTES
    Run as Administrator. Review actions before use.
    DISM RestoreHealth can require Windows Update or a local repair source if
    component files are missing. The rest of the toolkit works offline.
#>

$ErrorActionPreference = "Continue"
$Root = "C:\PC-Optimization"
$LogPath = Join-Path $Root "Toolkit.log"
$ReportPath = Join-Path $Root "Reports"
$SnapshotPath = Join-Path $Root "Snapshots"

foreach ($p in @($Root, $ReportPath, $SnapshotPath)) {
    if (-not (Test-Path $p)) { New-Item -Path $p -ItemType Directory -Force | Out-Null }
}

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    Add-Content -Path $LogPath -Value $line
    $color = switch ($Level) { "ERROR" {"Red"} "WARN" {"Yellow"} "OK" {"Green"} default {"Gray"} }
    Write-Host $line -ForegroundColor $color
}

function Get-LocalSnapshot {
    $os = Get-CimInstance Win32_OperatingSystem
    $computer = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor
    $totalRamGB = [math]::Round($computer.TotalPhysicalMemory / 1GB, 2)
    $freeRamGB = [math]::Round($os.FreePhysicalMemory * 1KB / 1GB, 2)
    $usedRamGB = [math]::Round($totalRamGB - $freeRamGB, 2)
    $cpuLoad = [math]::Round(($cpu | Measure-Object LoadPercentage -Average).Average, 0)

    $volumes = @()
    Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | ForEach-Object {
        $volumes += [pscustomobject]@{
            Drive = "$($_.DriveLetter):"
            FileSystem = $_.FileSystem
            SizeGB = [math]::Round($_.Size / 1GB, 2)
            FreeGB = [math]::Round($_.SizeRemaining / 1GB, 2)
            FreePercent = if ($_.Size -gt 0) { [math]::Round(100 * $_.SizeRemaining / $_.Size, 1) } else { 0 }
        }
    }

    $diskHealth = @()
    try {
        Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
            $diskHealth += [pscustomobject]@{
                Name = $_.FriendlyName
                Health = $_.HealthStatus
                OperationalStatus = ($_.OperationalStatus -join ", ")
                MediaType = $_.MediaType
                SizeGB = [math]::Round($_.Size / 1GB, 2)
            }
        }
    } catch {
        $diskHealth += [pscustomobject]@{ Name = "Physical disk details unavailable"; Health = "N/A"; OperationalStatus = "Provider/driver not supported"; MediaType = "N/A"; SizeGB = 0 }
    }

    $serviceNames = @("Audiosrv", "Dhcp", "Dnscache", "EventLog", "LanmanWorkstation", "WlanSvc", "BITS", "wuauserv")
    $services = @()
    foreach ($name in $serviceNames) {
        $s = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($s) { $services += [pscustomobject]@{ Name = $s.Name; DisplayName = $s.DisplayName; Status = "$($s.Status)"; StartType = "$($s.StartType)" } }
    }

    $startup = @()
    $runKeys = @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
    )
    foreach ($key in $runKeys) {
        if (Test-Path $key) {
            $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
            foreach ($prop in $props.PSObject.Properties) {
                if ($prop.Name -notmatch "^PS") {
                    $startup += [pscustomobject]@{ RegistryLocation = $key; Name = $prop.Name; Command = [string]$prop.Value }
                }
            }
        }
    }

    [pscustomobject]@{
        Timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        ComputerName = $env:COMPUTERNAME
        Windows = $os.Caption
        Version = $os.Version
        Build = $os.BuildNumber
        UptimeHours = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
        CPUName = ($cpu | Select-Object -First 1).Name
        CPUPercent = $cpuLoad
        TotalRAMGB = $totalRamGB
        UsedRAMGB = $usedRamGB
        FreeRAMGB = $freeRamGB
        RAMPercent = if ($totalRamGB -gt 0) { [math]::Round(100 * $usedRamGB / $totalRamGB, 1) } else { 0 }
        Volumes = $volumes
        DiskHealth = $diskHealth
        Services = $services
        Startup = $startup
    }
}

function Save-Snapshot {
    param([string]$Label)
    $data = Get-LocalSnapshot
    $safeLabel = ($Label -replace "[^a-zA-Z0-9_-]", "_")
    $file = Join-Path $SnapshotPath ("{0}_{1}.json" -f (Get-Date -Format "yyyyMMdd_HHmmss"), $safeLabel)
    $data | ConvertTo-Json -Depth 6 | Set-Content -Path $file -Encoding UTF8
    Write-Log "Saved system snapshot: $file" "OK"
    return $file
}

function Show-Status {
    $s = Get-LocalSnapshot
    Write-Host "`n===== CURRENT PC STATUS =====" -ForegroundColor Cyan
    Write-Host "Computer : $($s.ComputerName)"
    Write-Host "Windows  : $($s.Windows) / Build $($s.Build)"
    Write-Host "CPU      : $($s.CPUName)"
    Write-Host "CPU load : $($s.CPUPercent)%"
    Write-Host "RAM      : $($s.UsedRAMGB) / $($s.TotalRAMGB) GB ($($s.RAMPercent)% used)"
    Write-Host "Uptime   : $($s.UptimeHours) hours"
    $s.Volumes | Format-Table -AutoSize
    $s.DiskHealth | Format-Table -AutoSize
    $s.Services | Format-Table Name, Status, StartType -AutoSize
}

function Clear-TempFiles {
    Write-Log "Cleaning user and Windows temporary folders..."
    foreach ($path in @($env:TEMP, "$env:WINDIR\Temp")) {
        if (Test-Path $path) {
            Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue | ForEach-Object {
                try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop }
                catch { Write-Log "Skipped busy/protected item: $($_.FullName)" "WARN" }
            }
        }
    }
    Write-Log "Temporary cleanup finished. Files in use were skipped." "OK"
}

function Repair-Windows {
    Write-Log "Running DISM RestoreHealth. This may take a long time..."
    DISM.exe /Online /Cleanup-Image /RestoreHealth
    Write-Log "DISM exit code: $LASTEXITCODE" $(if ($LASTEXITCODE -eq 0) {"OK"} else {"WARN"})
    Write-Log "Running SFC /scannow..."
    sfc.exe /scannow
    Write-Log "SFC exit code: $LASTEXITCODE" $(if ($LASTEXITCODE -eq 0) {"OK"} else {"WARN"})
}

function Optimize-Drives {
    $fixed = Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq "Fixed" }
    foreach ($v in $fixed) {
        Write-Log "Running Windows drive optimization on $($v.DriveLetter):"
        try {
            Optimize-Volume -DriveLetter $v.DriveLetter -Verbose
            Write-Log "Optimize-Volume completed for $($v.DriveLetter):" "OK"
        } catch { Write-Log "Drive optimization error for $($v.DriveLetter): $_" "WARN" }
    }
}

function Export-StartupReport {
    $s = Get-LocalSnapshot
    $out = Join-Path $ReportPath ("StartupApps_{0}.csv" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
    $s.Startup | Export-Csv -NoTypeInformation -Encoding UTF8 -Path $out
    Write-Log "Startup app report saved: $out" "OK"
    Write-Host "This report does not disable startup apps."
}

function New-HtmlDashboard {
    $s = Get-LocalSnapshot
    $volRows = ($s.Volumes | ForEach-Object {
        "<tr><td>$($_.Drive)</td><td>$($_.FileSystem)</td><td>$($_.SizeGB)</td><td>$($_.FreeGB)</td><td>$($_.FreePercent)%</td></tr>"
    }) -join "`n"
    $diskRows = ($s.DiskHealth | ForEach-Object {
        "<tr><td>$([System.Net.WebUtility]::HtmlEncode($_.Name))</td><td>$($_.Health)</td><td>$([System.Net.WebUtility]::HtmlEncode($_.OperationalStatus))</td><td>$($_.MediaType)</td><td>$($_.SizeGB)</td></tr>"
    }) -join "`n"
    $serviceRows = ($s.Services | ForEach-Object {
        "<tr><td>$([System.Net.WebUtility]::HtmlEncode($_.DisplayName))</td><td>$($_.Status)</td><td>$($_.StartType)</td></tr>"
    }) -join "`n"
    $startupRows = ($s.Startup | ForEach-Object {
        "<tr><td>$([System.Net.WebUtility]::HtmlEncode($_.Name))</td><td>$([System.Net.WebUtility]::HtmlEncode($_.Command))</td></tr>"
    }) -join "`n"

    $html = @"
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>PC Optimization Toolkit - Local Dashboard</title>
<style>
body{font-family:Segoe UI,Arial,sans-serif;background:#f3f6fa;color:#172033;margin:0;padding:24px}
header{background:#17365d;color:white;padding:22px;border-radius:12px}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px;margin:18px 0}
.card,section{background:white;padding:18px;border-radius:10px;box-shadow:0 2px 8px #0001}
.metric{font-size:28px;font-weight:700;color:#1769aa}
small{color:#cfe1f5}table{width:100%;border-collapse:collapse;margin-top:12px}
th,td{text-align:left;padding:9px;border-bottom:1px solid #e5eaf0;overflow-wrap:anywhere}
th{background:#edf3fa}section{margin:16px 0}footer{color:#667085;margin-top:20px}
</style>
</head>
<body>
<header><h1>PC Optimization Toolkit</h1><small>Local / offline dashboard · $($s.ComputerName) · $($s.Timestamp)</small></header>
<div class="grid">
<div class="card">CPU load<div class="metric">$($s.CPUPercent)%</div></div>
<div class="card">RAM usage<div class="metric">$($s.RAMPercent)%</div><p>$($s.UsedRAMGB) / $($s.TotalRAMGB) GB</p></div>
<div class="card">Windows<div class="metric" style="font-size:18px">$([System.Net.WebUtility]::HtmlEncode($s.Windows))</div><p>Build $($s.Build)</p></div>
<div class="card">System uptime<div class="metric">$($s.UptimeHours) h</div></div>
</div>
<section><h2>Drive space</h2><table><tr><th>Drive</th><th>File system</th><th>Size GB</th><th>Free GB</th><th>Free %</th></tr>$volRows</table></section>
<section><h2>Physical disk health (when supported)</h2><table><tr><th>Disk</th><th>Health</th><th>Status</th><th>Media</th><th>Size GB</th></tr>$diskRows</table><p>Windows storage providers/drivers may not expose physical disk health on every PC.</p></section>
<section><h2>Selected Windows services</h2><table><tr><th>Service</th><th>Status</th><th>Start type</th></tr>$serviceRows</table></section>
<section><h2>Startup applications (report only)</h2><table><tr><th>Name</th><th>Command</th></tr>$startupRows</table></section>
<footer>Generated locally by PowerShell. No external scripts, fonts, libraries, or internet resources are used.</footer>
</body></html>
"@
    $file = Join-Path $ReportPath "PC-Dashboard.html"
    Set-Content -Path $file -Value $html -Encoding UTF8
    Write-Log "HTML dashboard generated: $file" "OK"
    Write-Host "Dashboard: $file" -ForegroundColor Green
    try { Start-Process $file } catch { Write-Log "Open the dashboard manually: $file" "WARN" }
}

function Compare-Snapshots {
    $files = Get-ChildItem $SnapshotPath -Filter "*.json" | Sort-Object LastWriteTime -Descending
    if ($files.Count -lt 2) {
        Write-Log "Need at least two snapshots. Save a Before snapshot, perform maintenance, then save After." "WARN"
        return
    }
    $after = Get-Content $files[0].FullName -Raw | ConvertFrom-Json
    $before = Get-Content $files[1].FullName -Raw | ConvertFrom-Json
    $cpuDiff = [math]::Round([double]$after.CPUPercent - [double]$before.CPUPercent, 1)
    $ramDiff = [math]::Round([double]$after.RAMPercent - [double]$before.RAMPercent, 1)
    $report = @"
PC Optimization Before/After Comparison
Generated: $(Get-Date)
Before snapshot: $($files[1].Name)
After snapshot:  $($files[0].Name)

CPU load before: $($before.CPUPercent)%
CPU load after:  $($after.CPUPercent)%
CPU change:     $cpuDiff percentage points

RAM use before: $($before.RAMPercent)%
RAM use after:  $($after.RAMPercent)%
RAM change:    $ramDiff percentage points

Note: CPU/RAM readings are point-in-time measurements and vary with workload.
Lower numbers do not automatically prove overall performance improved.
"@
    $out = Join-Path $ReportPath ("BeforeAfter_{0}.txt" -f (Get-Date -Format "yyyyMMdd_HHmmss"))
    Set-Content -Path $out -Value $report -Encoding UTF8
    Write-Log "Comparison report saved: $out" "OK"
    Get-Content $out
}

function Full-Maintenance {
    Write-Log "FULL MAINTENANCE START"
    Save-Snapshot "Before"
    Clear-TempFiles
    Optimize-Drives
    Repair-Windows
    Save-Snapshot "After"
    Compare-Snapshots
    New-HtmlDashboard
    Write-Log "FULL MAINTENANCE FINISHED" "OK"
}

function Show-Menu {
    Clear-Host
    Write-Host "===============================================" -ForegroundColor Cyan
    Write-Host "     PC OPTIMIZATION TOOLKIT V2 (OFFLINE)" -ForegroundColor Green
    Write-Host "===============================================" -ForegroundColor Cyan
    Write-Host "1. Full maintenance (Before -> cleanup -> drive optimize -> DISM/SFC -> After)"
    Write-Host "2. Show current CPU / RAM / disk / service status"
    Write-Host "3. Save current performance snapshot"
    Write-Host "4. Generate / open local HTML dashboard"
    Write-Host "5. Clean temporary files"
    Write-Host "6. Run Windows repair (DISM + SFC)"
    Write-Host "7. Optimize fixed drives"
    Write-Host "8. Export startup apps report (does not disable apps)"
    Write-Host "9. Compare latest two snapshots"
    Write-Host "0. Exit"
    Write-Host ""
}

Write-Log "Toolkit started on $env:COMPUTERNAME"
do {
    Show-Menu
    $choice = Read-Host "Select option"
    switch ($choice) {
        "1" { Full-Maintenance }
        "2" { Show-Status }
        "3" { Save-Snapshot "Manual" | Out-Null }
        "4" { New-HtmlDashboard }
        "5" { Clear-TempFiles }
        "6" { Repair-Windows }
        "7" { Optimize-Drives }
        "8" { Export-StartupReport }
        "9" { Compare-Snapshots }
        "0" { Write-Log "Toolkit exited."; break }
        default { Write-Host "Invalid choice." -ForegroundColor Red }
    }
    if ($choice -ne "0") { Read-Host "`nPress Enter to return to menu" | Out-Null }
} while ($choice -ne "0")
