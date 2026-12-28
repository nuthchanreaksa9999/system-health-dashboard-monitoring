#Requires -Version 5.1
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    PC Health Dashboard V4 - Professional Live Monitor
.DESCRIPTION
    Starts a localhost-only live dashboard automatically. No menu, internet,
    external modules, CDN libraries, or remote data sources.
    Dashboard polls local PowerShell data every 3 seconds.
.NOTES
    Windows PowerShell 5.1 / Windows 10 or 11.
    Run as Administrator. Keep this console open while dashboard is running.
    Press Ctrl+C in this console to stop the local dashboard server.
#>

$ErrorActionPreference = "Continue"
$BindAddress = "127.0.0.1"
$PreferredPort = 8765
$LogRoot = "C:\PC-Optimization"
$LogFile = Join-Path $LogRoot "Toolkit-V4.log"

if (-not (Test-Path $LogRoot)) {
    New-Item -Path $LogRoot -ItemType Directory -Force | Out-Null
}

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    Add-Content -Path $LogFile -Value $line
    Write-Host $line -ForegroundColor $(switch ($Level) {
        "ERROR" {"Red"} "WARN" {"Yellow"} "OK" {"Green"} default {"Gray"}
    })
}

function Get-PCHealthData {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $cpuList = @(Get-CimInstance Win32_Processor)
    $cpuPercent = [math]::Round(($cpuList | Measure-Object LoadPercentage -Average).Average, 0)

    $totalRam = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
    $freeRam = [math]::Round($os.FreePhysicalMemory * 1KB / 1GB, 2)
    $usedRam = [math]::Round($totalRam - $freeRam, 2)
    $ramPercent = if ($totalRam -gt 0) { [math]::Round(100 * $usedRam / $totalRam, 1) } else { 0 }

    $volumes = @()
    Get-Volume -ErrorAction SilentlyContinue | Where-Object { $_.DriveLetter } | ForEach-Object {
        $size = [double]$_.Size
        $free = [double]$_.SizeRemaining
        $volumes += [pscustomobject]@{
            Drive = "$($_.DriveLetter):"
            Label = "$($_.FileSystemLabel)"
            FileSystem = "$($_.FileSystem)"
            SizeGB = [math]::Round($size / 1GB, 2)
            FreeGB = [math]::Round($free / 1GB, 2)
            UsedGB = [math]::Round(($size - $free) / 1GB, 2)
            UsedPercent = if ($size -gt 0) { [math]::Round(100 * ($size - $free) / $size, 1) } else { 0 }
        }
    }

    $physicalDisks = @()
    try {
        Get-PhysicalDisk -ErrorAction Stop | ForEach-Object {
            $physicalDisks += [pscustomobject]@{
                Name = $_.FriendlyName
                Health = "$($_.HealthStatus)"
                Status = ($_.OperationalStatus -join ", ")
                MediaType = "$($_.MediaType)"
                SizeGB = [math]::Round($_.Size / 1GB, 1)
            }
        }
    } catch {
        $physicalDisks += [pscustomobject]@{
            Name = "Storage provider unavailable"
            Health = "N/A"
            Status = "Not exposed by this driver/provider"
            MediaType = "N/A"
            SizeGB = 0
        }
    }

    $services = @()
    foreach ($name in @("Audiosrv","Dhcp","Dnscache","EventLog","LanmanWorkstation","WlanSvc","BITS","wuauserv","WinDefend")) {
        $svc = Get-Service -Name $name -ErrorAction SilentlyContinue
        if ($svc) {
            $services += [pscustomobject]@{
                Name = $svc.DisplayName
                ServiceName = $svc.Name
                Status = "$($svc.Status)"
                StartType = "$($svc.StartType)"
            }
        }
    }

    $processes = @()
    Get-Process -ErrorAction SilentlyContinue |
        Sort-Object WorkingSet64 -Descending |
        Select-Object -First 8 |
        ForEach-Object {
            $processes += [pscustomobject]@{
                Name = $_.ProcessName
                PID = $_.Id
                MemoryMB = [math]::Round($_.WorkingSet64 / 1MB, 1)
                CPUSeconds = if ($_.CPU) { [math]::Round($_.CPU, 1) } else { 0 }
            }
        }

    $startupCount = 0
    foreach ($key in @(
        "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\Microsoft\Windows\CurrentVersion\Run",
        "HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run"
    )) {
        if (Test-Path $key) {
            $props = Get-ItemProperty -Path $key -ErrorAction SilentlyContinue
            $startupCount += @($props.PSObject.Properties | Where-Object { $_.Name -notmatch "^PS" }).Count
        }
    }

    $uptimeHours = [math]::Round(((Get-Date) - $os.LastBootUpTime).TotalHours, 1)
    $diskWarnings = @($volumes | Where-Object { $_.UsedPercent -ge 90 }).Count
    $serviceWarnings = @($services | Where-Object { $_.Status -ne "Running" -and $_.ServiceName -in @("Audiosrv","Dhcp","Dnscache","EventLog","LanmanWorkstation","WinDefend") }).Count
    $health = "Healthy"
    if ($cpuPercent -ge 90 -or $ramPercent -ge 90 -or $diskWarnings -gt 0 -or $serviceWarnings -gt 0) { $health = "Attention" }
    if ($cpuPercent -ge 98 -or $ramPercent -ge 98) { $health = "Critical" }

    [pscustomobject]@{
        Timestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        Computer = $env:COMPUTERNAME
        User = $env:USERNAME
        Windows = $os.Caption
        Version = $os.Version
        Build = $os.BuildNumber
        Architecture = $os.OSArchitecture
        Manufacturer = $cs.Manufacturer
        Model = $cs.Model
        CPUName = ($cpuList | Select-Object -First 1).Name
        CPUCores = ($cpuList | Measure-Object NumberOfCores -Sum).Sum
        CPULogical = ($cpuList | Measure-Object NumberOfLogicalProcessors -Sum).Sum
        CPU = $cpuPercent
        TotalRAM = $totalRam
        UsedRAM = $usedRam
        FreeRAM = $freeRam
        RAMPercent = $ramPercent
        UptimeHours = $uptimeHours
        DiskWarnings = $diskWarnings
        ServiceWarnings = $serviceWarnings
        StartupCount = $startupCount
        Health = $health
        Volumes = $volumes
        PhysicalDisks = $physicalDisks
        Services = $services
        Processes = $processes
    }
}

$html = @'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>PC Health Center | Live Dashboard</title>
<style>
:root{--bg:#0b1120;--panel:#111b2e;--panel2:#17243a;--line:#24344d;--text:#e8eef8;--muted:#8fa2bc;--blue:#62a8ff;--cyan:#45d6d0;--green:#42d392;--amber:#f4bd50;--red:#ff6b78}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--text);font:14px "Segoe UI",Inter,Arial,sans-serif}
.layout{display:grid;grid-template-columns:238px minmax(0,1fr);min-height:100vh}
.sidebar{background:#0d1728;border-right:1px solid var(--line);padding:24px 16px;position:sticky;top:0;height:100vh}
.brand{display:flex;gap:12px;align-items:center;padding:4px 8px 26px}
.logo{width:38px;height:38px;border-radius:12px;background:linear-gradient(135deg,#4f8cff,#45d6d0);display:grid;place-items:center;color:#071225;font-weight:900;font-size:20px}
.brand strong{display:block;font-size:15px}.brand small{color:var(--muted);font-size:11px}
.navtitle{color:#637995;font-size:10px;letter-spacing:1.5px;text-transform:uppercase;padding:12px}
.nav{display:flex;gap:12px;align-items:center;padding:12px;border-radius:10px;color:#9fb0c8;margin:4px 0}
.nav.active{background:#1a2b46;color:#fff}.nav.active .dot{background:var(--cyan)}
.dot{width:7px;height:7px;border-radius:50%;background:#52647e}
.sidebarfoot{position:absolute;bottom:20px;left:20px;right:20px;color:#71849e;font-size:11px;line-height:1.6}
main{padding:28px 32px;min-width:0;max-width:1600px;width:100%;margin:auto}
.topbar{display:flex;justify-content:space-between;gap:18px;align-items:center;margin-bottom:26px}
h1{font-size:26px;margin:0 0 7px;letter-spacing:-.5px}.subtitle{color:var(--muted)}
.livepill{display:flex;align-items:center;gap:8px;border:1px solid #235341;background:#112d27;color:#7fe2b1;padding:9px 13px;border-radius:30px;font-size:12px;white-space:nowrap}
.pulse{width:7px;height:7px;background:var(--green);border-radius:50%;box-shadow:0 0 0 5px #42d39220}
.meta{display:flex;flex-wrap:wrap;gap:8px;margin:18px 0 24px}.chip{border:1px solid var(--line);background:#101a2b;color:#a9bbd2;padding:7px 10px;border-radius:7px;font-size:12px}
.grid{display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:15px}
.card,.section{background:var(--panel);border:1px solid var(--line);border-radius:14px;padding:19px;min-width:0}
.cardhead{display:flex;justify-content:space-between;align-items:center;color:#a7b8cf;font-size:12px}
.iconbox{width:32px;height:32px;border-radius:9px;background:#1d3553;color:var(--blue);display:grid;place-items:center;font-size:17px}
.value{font-size:32px;font-weight:700;letter-spacing:-1px;margin:16px 0 4px}.unit{font-size:14px;color:#a7b8cf;font-weight:500}
.subvalue{color:var(--muted);font-size:12px}.bar{height:6px;background:#26344a;border-radius:9px;margin:15px 0 8px;overflow:hidden}.fill{height:100%;width:0;background:linear-gradient(90deg,var(--blue),var(--cyan));border-radius:9px;transition:width .45s}
.warn .fill{background:var(--amber)}.critical .fill{background:var(--red)}
.trend{height:58px;width:100%;margin-top:12px}
.two{display:grid;grid-template-columns:minmax(0,1.4fr) minmax(0,1fr);gap:15px;margin-top:15px}
.section{padding:21px}.secthead{display:flex;justify-content:space-between;align-items:center;margin-bottom:16px}.secthead h2{font-size:15px;margin:0}.secthead span{font-size:11px;color:var(--muted)}
table{width:100%;border-collapse:collapse}th{font-size:10px;text-transform:uppercase;letter-spacing:.8px;color:#7f94b0;text-align:left;font-weight:600;padding:10px 8px;border-bottom:1px solid var(--line)}
td{padding:12px 8px;border-bottom:1px solid #1e2c42;color:#c9d5e5;font-size:12px}tr:last-child td{border-bottom:0}
.tag{display:inline-block;border-radius:20px;padding:5px 9px;font-size:10px;background:#18382d;color:#7fe2b1}.tag.warn{background:#3a2d17;color:#ffd27a}.tag.bad{background:#3a2029;color:#ff9da6}
.diskbar{height:5px;background:#25334a;border-radius:10px;width:85px;overflow:hidden}.diskbar span{display:block;height:100%;background:var(--cyan)}
.systemgrid{display:grid;grid-template-columns:repeat(3,1fr);gap:12px}.sysitem{background:var(--panel2);padding:13px;border-radius:9px}.sysitem label{display:block;color:var(--muted);font-size:10px;margin-bottom:7px}.sysitem strong{font-size:12px;font-weight:600;overflow-wrap:anywhere}
.bottom{margin-top:15px}.footline{display:flex;justify-content:space-between;gap:12px;color:#70839d;font-size:11px;margin-top:22px}
@media(max-width:1100px){.grid{grid-template-columns:repeat(2,1fr)}.two{grid-template-columns:1fr}.layout{grid-template-columns:190px 1fr}.sidebar{padding:20px 10px}}
@media(max-width:700px){.layout{display:block}.sidebar{position:relative;height:auto;padding:12px;border-right:0;border-bottom:1px solid var(--line)}.brand{padding:4px 8px 10px}.navtitle,.sidebarfoot{display:none}.nav{display:inline-flex;padding:8px;margin:2px;font-size:11px}.grid{grid-template-columns:1fr 1fr}.systemgrid{grid-template-columns:1fr 1fr}main{padding:20px 14px}.topbar{align-items:flex-start}.value{font-size:26px}}
</style>
</head>
<body>
<div class="layout">
<aside class="sidebar">
<div class="brand"><div class="logo">P</div><div><strong>PC Health Center</strong><small>LOCAL SYSTEM MONITOR</small></div></div>
<div class="navtitle">Workspace</div>
<div class="nav active"><span class="dot"></span> Overview</div>
<div class="nav"><span class="dot"></span> Performance</div>
<div class="nav"><span class="dot"></span> Processes</div>
<div class="nav"><span class="dot"></span> Storage</div>
<div class="nav"><span class="dot"></span> Services</div>
<div class="navtitle" style="margin-top:20px">System</div>
<div class="nav"><span class="dot"></span> Hardware info</div>
<div class="sidebarfoot">Offline monitoring<br>Data stays on this PC<br><br>PowerShell local service<br>127.0.0.1</div>
</aside>
<main>
<div class="topbar"><div><h1>System Overview</h1><div class="subtitle">Live performance and health telemetry for your Windows workstation.</div></div><div class="livepill"><span class="pulse"></span> LIVE MONITORING</div></div>
<div class="meta"><span class="chip" id="host">Detecting PC…</span><span class="chip" id="windows">Windows…</span><span class="chip" id="lastupdate">Waiting for data</span><span class="chip">Refresh · 3 seconds</span></div>
<div class="grid">
<div class="card" id="cpuCard"><div class="cardhead">CPU UTILIZATION <div class="iconbox">⌁</div></div><div class="value" id="cpu">—<span class="unit"> %</span></div><div class="subvalue" id="cpuinfo">Processor load</div><div class="bar"><div class="fill" id="cpuFill"></div></div><canvas class="trend" id="cpuChart"></canvas></div>
<div class="card" id="ramCard"><div class="cardhead">MEMORY USAGE <div class="iconbox">▤</div></div><div class="value" id="ram">—<span class="unit"> %</span></div><div class="subvalue" id="raminfo">— GB available</div><div class="bar"><div class="fill" id="ramFill"></div></div><canvas class="trend" id="ramChart"></canvas></div>
<div class="card" id="diskCard"><div class="cardhead">STORAGE PRESSURE <div class="iconbox">▱</div></div><div class="value" id="disk">—<span class="unit"> %</span></div><div class="subvalue" id="diskinfo">Highest volume utilization</div><div class="bar"><div class="fill" id="diskFill"></div></div><div class="subvalue" id="disknote">Checking local drives</div></div>
<div class="card"><div class="cardhead">SYSTEM UPTIME <div class="iconbox">◷</div></div><div class="value" id="uptime">—<span class="unit"> h</span></div><div class="subvalue">Time since last boot</div><div class="bar"><div class="fill" style="width:100%;background:var(--cyan)"></div></div><div class="subvalue" id="health">Health status: checking</div></div>
</div>
<div class="two">
<section class="section"><div class="secthead"><h2>Storage overview</h2><span>LOCAL VOLUMES</span></div><table><thead><tr><th>Drive</th><th>Capacity</th><th>Free</th><th>Used</th><th>Utilization</th></tr></thead><tbody id="volumes"><tr><td colspan="5">Collecting drive data…</td></tr></tbody></table></section>
<section class="section"><div class="secthead"><h2>Hardware & OS</h2><span>DEVICE PROFILE</span></div><div class="systemgrid" id="hardware"></div></section>
</div>
<div class="two">
<section class="section"><div class="secthead"><h2>Top memory-consuming processes</h2><span>WORKING SET · LIVE SNAPSHOT</span></div><table><thead><tr><th>Process</th><th>PID</th><th>Memory</th><th>CPU time</th></tr></thead><tbody id="processes"><tr><td colspan="4">Collecting process data…</td></tr></tbody></table><div class="subvalue" style="margin-top:12px">CPU time is cumulative process time, not current per-process CPU percentage.</div></section>
<section class="section"><div class="secthead"><h2>Windows service health</h2><span>SELECTED SERVICES</span></div><table><thead><tr><th>Service</th><th>Status</th><th>State</th></tr></thead><tbody id="services"><tr><td colspan="3">Collecting service data…</td></tr></tbody></table></section>
</div>
<div class="bottom section"><div class="secthead"><h2>Physical disk health</h2><span>STORAGE PROVIDER DATA</span></div><table><thead><tr><th>Device</th><th>Health</th><th>Operational status</th><th>Media type</th></tr></thead><tbody id="physical"><tr><td colspan="4">Checking storage provider…</td></tr></tbody></table><div class="subvalue" style="margin-top:12px">Some SSD/HDD drivers do not expose health data through Windows storage APIs. N/A is not itself a failure warning.</div></div>
<div class="footline"><span>PC Health Center V4 · Local-only · No internet dependency</span><span id="serverstate">Connecting to local PowerShell monitor…</span></div>
</main></div>
<script>
const cpuHistory=[],ramHistory=[];
function esc(v){return String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));}
function setLevel(id,v){const e=document.getElementById(id);e.classList.remove("warn","critical");if(v>=90)e.classList.add("critical");else if(v>=75)e.classList.add("warn");}
function draw(id,arr){const c=document.getElementById(id),ctx=c.getContext("2d"),w=c.clientWidth,h=c.clientHeight;c.width=w*devicePixelRatio;c.height=h*devicePixelRatio;ctx.scale(devicePixelRatio,devicePixelRatio);ctx.clearRect(0,0,w,h);if(arr.length<2)return;ctx.beginPath();arr.forEach((v,i)=>{const x=i*(w/(arr.length-1)),y=h-(Math.min(100,Math.max(0,v))/100*h);if(i===0)ctx.moveTo(x,y);else ctx.lineTo(x,y)});ctx.lineWidth=2;ctx.strokeStyle="#45d6d0";ctx.stroke();ctx.lineTo(w,h);ctx.lineTo(0,h);ctx.closePath();ctx.fillStyle="#45d6d012";ctx.fill();}
function render(d){
 document.getElementById("host").textContent=d.Computer+" · "+d.User;
 document.getElementById("windows").textContent=d.Windows+" · Build "+d.Build;
 document.getElementById("lastupdate").textContent="Updated "+d.Timestamp;
 document.getElementById("cpu").innerHTML=d.CPU+'<span class="unit"> %</span>';
 document.getElementById("cpuinfo").textContent=d.CPUCores+" cores · "+d.CPULogical+" logical processors";
 document.getElementById("cpuFill").style.width=d.CPU+"%";setLevel("cpuCard",d.CPU);
 document.getElementById("ram").innerHTML=d.RAMPercent+'<span class="unit"> %</span>';
 document.getElementById("raminfo").textContent=d.UsedRAM+" GB used · "+d.FreeRAM+" GB free / "+d.TotalRAM+" GB";
 document.getElementById("ramFill").style.width=d.RAMPercent+"%";setLevel("ramCard",d.RAMPercent);
 const maxDisk=Math.max(0,...(d.Volumes||[]).map(v=>v.UsedPercent));
 document.getElementById("disk").innerHTML=maxDisk+'<span class="unit"> %</span>';
 document.getElementById("diskFill").style.width=maxDisk+"%";setLevel("diskCard",maxDisk);
 document.getElementById("diskinfo").textContent="Highest volume utilization";
 document.getElementById("disknote").textContent=d.DiskWarnings+" drive(s) with at least 90% used";
 document.getElementById("uptime").innerHTML=d.UptimeHours+'<span class="unit"> h</span>';
 document.getElementById("health").textContent="Health status: "+d.Health+" · "+d.ServiceWarnings+" critical service warning(s)";
 document.getElementById("volumes").innerHTML=(d.Volumes||[]).map(v=>`<tr><td><strong>${esc(v.Drive)}</strong> ${esc(v.Label)}</td><td>${v.SizeGB} GB</td><td>${v.FreeGB} GB</td><td>${v.UsedGB} GB</td><td><div class="diskbar"><span style="width:${Math.min(100,v.UsedPercent)}%;background:${v.UsedPercent>=90?'var(--red)':v.UsedPercent>=80?'var(--amber)':'var(--cyan)'}"></span></div><small>${v.UsedPercent}%</small></td></tr>`).join("");
 const hw=[["Manufacturer",d.Manufacturer],["Model",d.Model],["Processor",d.CPUName],["Memory",d.TotalRAM+" GB"],["Architecture",d.Architecture],["Windows build",d.Build]];
 document.getElementById("hardware").innerHTML=hw.map(x=>`<div class="sysitem"><label>${esc(x[0])}</label><strong>${esc(x[1])}</strong></div>`).join("");
 document.getElementById("processes").innerHTML=(d.Processes||[]).map(p=>`<tr><td>${esc(p.Name)}</td><td>${p.PID}</td><td>${p.MemoryMB} MB</td><td>${p.CPUSeconds}s</td></tr>`).join("");
 document.getElementById("services").innerHTML=(d.Services||[]).map(s=>`<tr><td>${esc(s.Name)}</td><td>${esc(s.Status)}</td><td><span class="tag ${s.Status==="Running"?"":"warn"}">${s.Status==="Running"?"ACTIVE":"CHECK"}</span></td></tr>`).join("");
 document.getElementById("physical").innerHTML=(d.PhysicalDisks||[]).map(p=>`<tr><td>${esc(p.Name)}</td><td><span class="tag ${p.Health==="Healthy"?"":"warn"}">${esc(p.Health)}</span></td><td>${esc(p.Status)}</td><td>${esc(p.MediaType)}</td></tr>`).join("");
 cpuHistory.push(d.CPU);ramHistory.push(d.RAMPercent);if(cpuHistory.length>40)cpuHistory.shift();if(ramHistory.length>40)ramHistory.shift();draw("cpuChart",cpuHistory);draw("ramChart",ramHistory);
 document.getElementById("serverstate").textContent="Local monitor connected · 127.0.0.1";
}
async function update(){try{const r=await fetch("/api/data?ts="+Date.now(),{cache:"no-store"});if(!r.ok)throw Error("Request failed");render(await r.json());}catch(e){document.getElementById("serverstate").textContent="Local monitor disconnected";}}
update();setInterval(update,3000);
</script>
</body></html>
'@

function Start-DashboardServer {
    $listener = $null
    $port = $PreferredPort
    for ($candidate = $PreferredPort; $candidate -lt ($PreferredPort + 20); $candidate++) {
        try {
            $test = New-Object System.Net.HttpListener
            $test.Prefixes.Add("http://$BindAddress`:$candidate/")
            $test.Start()
            $listener = $test
            $port = $candidate
            break
        } catch {
            if ($test) { try { $test.Close() } catch {} }
        }
    }
    if (-not $listener) {
        Write-Log "Could not find a free localhost port in range $PreferredPort-$($PreferredPort + 19)." "ERROR"
        Read-Host "Press Enter to exit"
        return
    }

    $url = "http://$BindAddress`:$port/"
    Write-Log "PC Health Center V4 listening on $url" "OK"
    Write-Host ""
    Write-Host "Dashboard opened in your browser." -ForegroundColor Green
    Write-Host "Keep this PowerShell window open to monitor." -ForegroundColor Yellow
    Write-Host "Press Ctrl+C here to stop the local server." -ForegroundColor Cyan
    Start-Process $url

    try {
        while ($listener.IsListening) {
            $context = $listener.GetContext()
            try {
                $path = $context.Request.Url.AbsolutePath
                if ($path -eq "/api/data") {
                    $body = Get-PCHealthData | ConvertTo-Json -Depth 6 -Compress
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
                Write-Log "HTTP request handling error: $_" "WARN"
            } finally {
                try { $context.Response.OutputStream.Close() } catch {}
            }
        }
    } finally {
        try { $listener.Stop(); $listener.Close() } catch {}
        Write-Log "PC Health Center V4 server stopped." "OK"
    }
}

Write-Log "Starting PC Health Center V4 on $env:COMPUTERNAME"
Start-DashboardServer
