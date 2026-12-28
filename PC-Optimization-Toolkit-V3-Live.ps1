#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    PC Optimization Toolkit V3 - Live Offline Monitor
.DESCRIPTION
    Self-contained local PowerShell monitoring dashboard with auto-refresh,
    CPU/RAM/disk/network counters, service status, basic responsiveness checks,
    snapshots, cleanup, and Windows repair menu options.
    Works offline; no external modules, remote APIs, or CDN assets.
.NOTES
    Run in Windows PowerShell 5.1 as Administrator.
    Dashboard updates itself every 3 seconds while open.
    Performance counters and disk health availability vary by Windows edition/driver.
#>

$ErrorActionPreference = "Continue"
$Root = "C:\PC-Optimization"
$ReportPath = Join-Path $Root "Reports"
$SnapshotPath = Join-Path $Root "Snapshots"
$LogPath = Join-Path $Root "Toolkit.log"
foreach ($p in @($Root, $ReportPath, $SnapshotPath)) {
    if (-not (Test-Path $p)) { New-Item -Path $p -ItemType Directory -Force | Out-Null }
}

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    Add-Content -Path $LogPath -Value $line
    Write-Host $line -ForegroundColor $(switch ($Level) { "ERROR" {"Red"} "WARN" {"Yellow"} "OK" {"Green"} default {"Gray"} })
}

function Get-MonitorData {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $cpus = Get-CimInstance Win32_Processor
    $cpu = [math]::Round(($cpus | Measure-Object LoadPercentage -Average).Average, 0)
    $totalRam = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
    $freeRam = [math]::Round($os.FreePhysicalMemory * 1KB / 1GB, 2)
    $usedRam = [math]::Round($totalRam - $freeRam, 2)
    $ramPct = if ($totalRam -gt 0) { [math]::Round(100 * $usedRam / $totalRam, 1) } else { 0 }

    $disks = @()
    Get-Volume -ErrorAction SilentlyContinue | Where-Object DriveLetter | ForEach-Object {
        $size = [double]$_.Size
        $free = [double]$_.SizeRemaining
        $disks += [pscustomobject]@{
            Drive = "$($_.DriveLetter):"
            FileSystem = "$($_.FileSystem)"
            SizeGB = [math]::Round($size / 1GB, 2)
            FreeGB = [math]::Round($free / 1GB, 2)
            UsedPercent = if ($size -gt 0) { [math]::Round(100 * ($size - $free) / $size, 1) } else { 0 }
        }
    }

    $physical = @()
    try {
        Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
            $physical += [pscustomobject]@{
                Name = $_.FriendlyName
                Health = "$($_.HealthStatus)"
                Status = ($_.OperationalStatus -join ", ")
                MediaType = "$($_.MediaType)"
            }
        }
    } catch {
        $physical += [pscustomobject]@{ Name = "Not exposed by storage provider"; Health = "N/A"; Status = "Unavailable"; MediaType = "N/A" }
    }

    $services = @()
    foreach ($n in @("Audiosrv","Dhcp","Dnscache","EventLog","LanmanWorkstation","WlanSvc","BITS","wuauserv")) {
        $svc = Get-Service -Name $n -ErrorAction SilentlyContinue
        if ($svc) { $services += [pscustomobject]@{ Name = $svc.DisplayName; Status = "$($svc.Status)" } }
    }

    # Approximate responsiveness indicators: last boot uptime and current CPU/RAM.
    # This is not a synthetic benchmark or a guaranteed latency measurement.
    [pscustomobject]@{
        Timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Computer = $env:COMPUTERNAME
        Windows = $os.Caption
        Build = $os.BuildNumber
        UptimeHours = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
        CPUName = ($cpus | Select-Object -First 1).Name
        CPU = $cpu
        TotalRAM = $totalRam
        UsedRAM = $usedRam
        FreeRAM = $freeRam
        RAMPercent = $ramPct
        Disks = $disks
        PhysicalDisks = $physical
        Services = $services
    }
}

function Save-Snapshot {
    param([string]$Label = "Manual")
    $data = Get-MonitorData
    $file = Join-Path $SnapshotPath ("{0}_{1}.json" -f (Get-Date -Format "yyyyMMdd_HHmmss"), ($Label -replace "[^a-zA-Z0-9_-]","_"))
    $data | ConvertTo-Json -Depth 5 | Set-Content -Path $file -Encoding UTF8
    Write-Log "Snapshot saved: $file" "OK"
    return $file
}

function Get-DashboardHtml {
    $data = Get-MonitorData
    $json = $data | ConvertTo-Json -Depth 5 -Compress
    $json = $json.Replace("</", "<\/")
    $html = @'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>PC Optimization Toolkit V3 - Live Offline Dashboard</title>
<style>
:root{color-scheme:light;--navy:#15365b;--blue:#1769aa;--bg:#f2f5f9;--text:#182230;--muted:#64748b;--green:#18864b;--amber:#a15c00;--red:#b42318}
*{box-sizing:border-box}body{margin:0;background:var(--bg);font:15px "Segoe UI",Arial,sans-serif;color:var(--text);padding:22px}
header{background:var(--navy);color:white;padding:22px;border-radius:14px}header p{color:#d8e7f7;margin:5px 0}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(190px,1fr));gap:14px;margin:18px 0}
.card,section{background:white;border-radius:12px;padding:18px;box-shadow:0 2px 10px #10243a0d}
.metric{font-size:32px;font-weight:700;color:var(--blue);margin:8px 0}
.muted{color:var(--muted)}.bar{height:10px;background:#e7edf4;border-radius:20px;overflow:hidden}.fill{height:100%;width:0;background:var(--green);transition:width .4s}
.warn .fill{background:var(--amber)}.critical .fill{background:var(--red)}
section{margin:16px 0;overflow:auto}table{border-collapse:collapse;width:100%;margin-top:12px}th,td{padding:10px;text-align:left;border-bottom:1px solid #e6ebf1;overflow-wrap:anywhere}th{background:#edf3fa}
.status{font-weight:600}.good{color:var(--green)}.bad{color:var(--red)}
footer{margin:20px 0;color:var(--muted);font-size:13px}
</style></head><body>
<header><h1>PC Optimization Toolkit V3</h1><p>Live local dashboard · Offline · Localhost only</p>
<p id="machine">Loading…</p><p>Last update: <span id="updated">—</span> · Refresh every 3 seconds</p></header>
<div class="grid">
<div class="card" id="cpuCard">CPU load<div class="metric" id="cpu">—</div><div class="bar"><div class="fill" id="cpuBar"></div></div><p class="muted" id="cpuName"></p></div>
<div class="card" id="ramCard">RAM in use<div class="metric" id="ram">—</div><div class="bar"><div class="fill" id="ramBar"></div></div><p class="muted" id="ramDetail"></p></div>
<div class="card">Windows uptime<div class="metric" id="uptime">—</div><p class="muted">Time since last boot</p></div>
<div class="card">Monitor status<div class="metric" style="font-size:22px" id="status">Connecting…</div><p class="muted">Local PowerShell telemetry</p></div></div>
<section><h2>Local disk usage</h2><table><thead><tr><th>Drive</th><th>File system</th><th>Capacity</th><th>Free</th><th>Used</th><th>Usage</th></tr></thead><tbody id="disks"></tbody></table></section>
<section><h2>Physical disk health</h2><table><thead><tr><th>Disk</th><th>Health</th><th>Operational status</th><th>Media type</th></tr></thead><tbody id="physical"></tbody></table><p class="muted">Health details depend on Windows storage providers and drivers. N/A does not necessarily mean a disk is failing.</p></section>
<section><h2>Selected Windows services</h2><table><thead><tr><th>Service</th><th>Status</th></tr></thead><tbody id="services"></tbody></table></section>
<section><h2>Responsiveness indicators</h2><p id="responseText">CPU load, memory pressure, and disk space are indicators, not a formal benchmark or guarantee of speed.</p></section>
<footer>Data is served by a temporary local PowerShell listener at 127.0.0.1. No internet or external assets are used.</footer>
<script>
function esc(s){return String(s??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));}
function bar(id,pct){document.getElementById(id).style.width=Math.max(0,Math.min(100,pct))+"%";}
function level(card,pct){const el=document.getElementById(card);el.classList.remove("warn","critical");if(pct>=90)el.classList.add("critical");else if(pct>=75)el.classList.add("warn");}
function render(d){
 document.getElementById("machine").textContent=esc(d.Computer)+" · "+esc(d.Windows)+" · Build "+esc(d.Build);
 document.getElementById("updated").textContent=esc(d.Timestamp);
 document.getElementById("cpu").textContent=d.CPU+"%";bar("cpuBar",d.CPU);level("cpuCard",d.CPU);
 document.getElementById("cpuName").textContent=esc(d.CPUName);
 document.getElementById("ram").textContent=d.RAMPercent+"%";bar("ramBar",d.RAMPercent);level("ramCard",d.RAMPercent);
 document.getElementById("ramDetail").textContent=d.UsedRAM+" GB used / "+d.TotalRAM+" GB total · "+d.FreeRAM+" GB free";
 document.getElementById("uptime").textContent=d.UptimeHours+" h";
 document.getElementById("status").textContent="Live";
 document.getElementById("disks").innerHTML=(d.Disks||[]).map(x=>`<tr><td>${esc(x.Drive)}</td><td>${esc(x.FileSystem)}</td><td>${x.SizeGB} GB</td><td>${x.FreeGB} GB</td><td>${x.UsedPercent}%</td><td><div class="bar"><div class="fill" style="width:${Math.min(100,x.UsedPercent)}%;background:${x.UsedPercent>=90?'var(--red)':x.UsedPercent>=80?'var(--amber)':'var(--green)'}"></div></div></td></tr>`).join("");
 document.getElementById("physical").innerHTML=(d.PhysicalDisks||[]).map(x=>`<tr><td>${esc(x.Name)}</td><td>${esc(x.Health)}</td><td>${esc(x.Status)}</td><td>${esc(x.MediaType)}</td></tr>`).join("");
 document.getElementById("services").innerHTML=(d.Services||[]).map(x=>`<tr><td>${esc(x.Name)}</td><td class="status ${x.Status==="Running"?"good":"bad"}">${esc(x.Status)}</td></tr>`).join("");
 document.getElementById("responseText").textContent="Current CPU: "+d.CPU+"%; RAM used: "+d.RAMPercent+"%; uptime: "+d.UptimeHours+" hours. These are point-in-time indicators, not a benchmark.";
}
const initialData = __INITIAL_DATA__;
render(initialData);
async function refreshNow(){
 try{const r=await fetch("/data",{cache:"no-store"});if(!r.ok)throw Error("HTTP "+r.status);render(await r.json());}
 catch(e){document.getElementById("status").textContent="Connection lost";}
}
refreshNow();setInterval(refreshNow,3000);
</script></body></html>
'@
    $html = $html.Replace("__INITIAL_DATA__", $json)
    return $html
}

function New-LiveDashboard {
    $file = Join-Path $ReportPath "PC-Live-Dashboard.html"
    Set-Content -Path $file -Value (Get-DashboardHtml) -Encoding UTF8
    Write-Log "Dashboard HTML saved: $file" "OK"
    return $file
}

function Start-LiveMonitor {
    $port = 8765
    $listener = New-Object System.Net.HttpListener
    $prefix = "http://127.0.0.1:$port/"
    try {
        $listener.Prefixes.Add($prefix)
        $listener.Start()
    } catch {
        Write-Log "Could not start local dashboard listener on $prefix. Close another instance or choose a free port. $_" "ERROR"
        return
    }

    $html = Get-DashboardHtml
    $htmlFile = Join-Path $ReportPath "PC-Live-Dashboard.html"
    Set-Content -Path $htmlFile -Value $html -Encoding UTF8
    Write-Log "Live dashboard server started at $prefix" "OK"
    Start-Process $prefix
    Write-Host "Dashboard updates every 3 seconds. Keep this PowerShell window open; press Ctrl+C to stop." -ForegroundColor Cyan

    try {
        while ($listener.IsListening) {
            $async = $listener.BeginGetContext($null, $null)
            while (-not $async.IsCompleted) {
                Start-Sleep -Milliseconds 250
            }
            $context = $listener.EndGetContext($async)
            $path = $context.Request.Url.AbsolutePath
            try {
                if ($path -eq "/data") {
                    $body = (Get-MonitorData | ConvertTo-Json -Depth 5 -Compress)
                    $context.Response.ContentType = "application/json; charset=utf-8"
                    $context.Response.Headers.Add("Cache-Control", "no-store")
                } else {
                    $body = $html
                    $context.Response.ContentType = "text/html; charset=utf-8"
                }
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($body)
                $context.Response.ContentLength64 = $bytes.Length
                $context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
            } catch {
                Write-Log "Dashboard request error: $_" "WARN"
            } finally {
                $context.Response.OutputStream.Close()
            }
        }
    } finally {
        $listener.Stop()
        $listener.Close()
        Write-Log "Live dashboard server stopped." "OK"
    }
}

function Clear-TempFiles {
    Write-Log "Cleaning temporary files..."
    foreach ($path in @($env:TEMP, "$env:WINDIR\Temp")) {
        if (Test-Path $path) {
            Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue | ForEach-Object {
                try { Remove-Item -LiteralPath $_.FullName -Recurse -Force -ErrorAction Stop }
                catch { Write-Log "Skipped locked/protected item: $($_.FullName)" "WARN" }
            }
        }
    }
    Write-Log "Temporary cleanup finished." "OK"
}

function Repair-Windows {
    Write-Log "Running DISM RestoreHealth. Repair sources or internet may be required if component files are missing."
    DISM.exe /Online /Cleanup-Image /RestoreHealth
    Write-Log "DISM exit code: $LASTEXITCODE" $(if ($LASTEXITCODE -eq 0) {"OK"} else {"WARN"})
    Write-Log "Running SFC /scannow..."
    sfc.exe /scannow
    Write-Log "SFC exit code: $LASTEXITCODE" $(if ($LASTEXITCODE -eq 0) {"OK"} else {"WARN"})
}

function Optimize-Drives {
    Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter -and $_.DriveType -eq "Fixed" } | ForEach-Object {
        try {
            Write-Log "Optimizing $($_.DriveLetter):"
            Optimize-Volume -DriveLetter $_.DriveLetter -Verbose
            Write-Log "Completed $($_.DriveLetter):" "OK"
        } catch { Write-Log "Drive optimization failed: $_" "WARN" }
    }
}

function Show-Menu {
    Clear-Host
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host "       PC OPTIMIZATION TOOLKIT V3 - OFFLINE" -ForegroundColor Green
    Write-Host "====================================================" -ForegroundColor Cyan
    Write-Host "1. Start LIVE dashboard (localhost server, auto refresh every 3 sec)"
    Write-Host "2. Show current PC status"
    Write-Host "3. Save performance snapshot"
    Write-Host "4. Start live dashboard server (same as option 1)"
    Write-Host "5. Clean temporary files"
    Write-Host "6. Run Windows repair (DISM + SFC)"
    Write-Host "7. Optimize fixed drives"
    Write-Host "0. Exit"
    Write-Host ""
}

Write-Log "Toolkit V3 started on $env:COMPUTERNAME"
do {
    Show-Menu
    $choice = Read-Host "Select option"
    switch ($choice) {
        "1" { Start-LiveMonitor }
        "2" { Get-MonitorData | Format-List Computer,Windows,Build,CPUName,CPU,TotalRAM,UsedRAM,FreeRAM,RAMPercent,UptimeHours; (Get-MonitorData).Disks | Format-Table -AutoSize; (Get-MonitorData).PhysicalDisks | Format-Table -AutoSize; (Get-MonitorData).Services | Format-Table -AutoSize }
        "3" { Save-Snapshot "Manual" | Out-Null }
        "4" { Start-LiveMonitor }
        "5" { Clear-TempFiles }
        "6" { Repair-Windows }
        "7" { Optimize-Drives }
        "0" { Write-Log "Toolkit exited."; break }
        default { Write-Host "Invalid choice." -ForegroundColor Red }
    }
    if ($choice -ne "0") { Read-Host "`nPress Enter to return to menu" | Out-Null }
} while ($choice -ne "0")
