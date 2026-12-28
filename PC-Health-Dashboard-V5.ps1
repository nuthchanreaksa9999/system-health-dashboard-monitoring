#requires -version 5.1
<#
.SYNOPSIS
  PC / Windows Server Health Dashboard V5 - offline, self-contained monitoring and safe maintenance.
.DESCRIPTION
  Runs a local HTTP dashboard using Windows PowerShell 5.1+ and HttpListener.
  No internet, external modules, CDN, or remote assets required.
  Default is loopback-only. LAN mode is opt-in and requires a bearer token.
.PARAMETER ListenAddress
  Default 127.0.0.1. Use a server's LAN IP or 0.0.0.0 only if you understand firewall exposure.
.PARAMETER Port
  Default 8765. If occupied, nearby ports are tried in local mode.
.PARAMETER AccessToken
  Required for non-loopback binding. Supply a long random token.
.EXAMPLE
  powershell.exe -ExecutionPolicy Bypass -File .\PC-Health-Dashboard-V5.ps1
.EXAMPLE
  .\PC-Health-Dashboard-V5.ps1 -ListenAddress 192.168.1.20 -Port 8765 -AccessToken "use-a-long-random-secret"
.NOTES
  Monitoring is read-only. Maintenance buttons run only listed safe commands.
  Run as Administrator for fuller service, disk, and system details; non-admin mode still works with reduced data.
#>
[CmdletBinding()]
param(
    [string]$ListenAddress = '127.0.0.1',
    [int]$Port = 8765,
    [string]$AccessToken = ''
)

$ErrorActionPreference = 'Continue'
$script:StartTime = Get-Date
$script:LogPath = Join-Path $env:ProgramData 'PCHealthDashboard\V5.log'
$script:LogDir = Split-Path $script:LogPath -Parent
try { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null } catch {}
function Write-Log([string]$Message) {
    try { Add-Content -Path $script:LogPath -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$Message) } catch {}
}
function Is-Loopback([string]$Address) {
    return ($Address -eq '127.0.0.1' -or $Address -eq 'localhost' -or $Address -eq '::1')
}
if (-not (Is-Loopback $ListenAddress) -and [string]::IsNullOrWhiteSpace($AccessToken)) {
    Write-Host 'LAN binding requires -AccessToken. Use a long random secret and restrict Windows Firewall access.' -ForegroundColor Red
    exit 2
}
if (-not (Is-Loopback $ListenAddress)) {
    Write-Warning 'LAN mode enabled. Dashboard data and maintenance actions are reachable from the network. Restrict access with Windows Firewall and keep your token private.'
}

function Get-PerfValue([string]$Counter) {
    try {
        $v = (Get-Counter -Counter $Counter -ErrorAction Stop).CounterSamples[0].CookedValue
        if ($null -ne $v -and [double]::IsNaN([double]$v) -eq $false) { return [math]::Round([double]$v,1) }
    } catch {}
    return $null
}
function Get-SystemSnapshot {
    $os = $null; $cs = $null; $cpu = $null
    try { $os = Get-CimInstance Win32_OperatingSystem -ErrorAction Stop } catch { try { $os = Get-WmiObject Win32_OperatingSystem -ErrorAction Stop } catch {} }
    try { $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop } catch { try { $cs = Get-WmiObject Win32_ComputerSystem -ErrorAction Stop } catch {} }
    try { $cpu = Get-CimInstance Win32_Processor -ErrorAction Stop | Select-Object -First 1 } catch { try { $cpu = Get-WmiObject Win32_Processor | Select-Object -First 1 } catch {} }
    $cpuPct = Get-PerfValue '\Processor(_Total)\% Processor Time'
    if ($null -eq $cpuPct -and $cpu) { $cpuPct = [double]$cpu.LoadPercentage }
    $totalMem = 0; $freeMem = 0
    if ($os) { $totalMem = [math]::Round(([double]$os.TotalVisibleMemorySize/1MB),2); $freeMem = [math]::Round(([double]$os.FreePhysicalMemory/1MB),2) }
    $usedMem = [math]::Max(0,$totalMem-$freeMem)
    $memPct = if ($totalMem -gt 0) { [math]::Round(($usedMem/$totalMem)*100,1) } else { $null }
    $uptime = if ($os) { (New-TimeSpan -Start $os.LastBootUpTime -End (Get-Date)).ToString('d\.hh\:mm\:ss') } else { 'Unavailable' }
    $disks = @()
    try {
        $disks = @(Get-CimInstance Win32_LogicalDisk -Filter "DriveType=3" | ForEach-Object {
            $size=[double]$_.Size; $free=[double]$_.FreeSpace
            [pscustomobject]@{ Name=$_.DeviceID; Label=$_.VolumeName; SizeGB=[math]::Round($size/1GB,1); FreeGB=[math]::Round($free/1GB,1); UsedPct=if($size -gt 0){[math]::Round((($size-$free)/$size)*100,1)}else{0}; FileSystem=$_.FileSystem }
        })
    } catch {}
    $processes = @()
    try { $processes = @(Get-Process | Sort-Object WorkingSet64 -Descending | Select-Object -First 10 | ForEach-Object { [pscustomobject]@{Name=$_.ProcessName; PID=$_.Id; MemoryMB=[math]::Round($_.WorkingSet64/1MB,1); CPUSeconds=if($_.CPU){[math]::Round($_.CPU,1)}else{0}} }) } catch {}
    $services = @()
    $serviceNames = @('EventLog','LanmanWorkstation','Dnscache','Dhcp','BITS','wuauserv','WinDefend','Audiosrv','WlanSvc','Spooler','TermService','WinRM')
    try { $services = @(Get-Service -Name $serviceNames -ErrorAction SilentlyContinue | Select-Object Name,DisplayName,Status,StartType) } catch {
        try { $services = @(Get-Service -Name $serviceNames -ErrorAction SilentlyContinue | Select-Object Name,DisplayName,Status) } catch {}
    }
    $physical = @()
    try { $physical = @(Get-PhysicalDisk -ErrorAction Stop | Select-Object FriendlyName,MediaType,HealthStatus,OperationalStatus,Size | ForEach-Object { [pscustomobject]@{Name=$_.FriendlyName; Type=[string]$_.MediaType; Health=[string]$_.HealthStatus; Status=(@($_.OperationalStatus) -join ', '); SizeGB=[math]::Round([double]$_.Size/1GB,1)} }) } catch {}
    $computerName = $env:COMPUTERNAME
    $domain = if($cs){[string]$cs.Domain}else{'Unavailable'}
    $role = if($cs){switch([int]$cs.DomainRole){0{'Standalone Workstation'}1{'Member Workstation'}2{'Standalone Server'}3{'Member Server'}4{'Domain Controller'}5{'Domain Controller'}default{'Unknown'}}}else{'Unknown'}
    $osName = if($os){$os.Caption}else{(Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption}
    $result = [pscustomobject]@{
        Timestamp=(Get-Date).ToString('o'); Computer=$computerName; Domain=$domain; MachineRole=$role
        OS=$osName; Version=if($os){$os.Version}else{'Unknown'}; Build=if($os){$os.BuildNumber}else{'Unknown'}
        Architecture=if($os){$os.OSArchitecture}else{'Unknown'}; Manufacturer=if($cs){$cs.Manufacturer}else{'Unknown'}
        Model=if($cs){$cs.Model}else{'Unknown'}; User="$env:USERDOMAIN\$env:USERNAME"
        CPU=if($cpu){$cpu.Name}else{'Unavailable'}; LogicalProcessors=if($cpu){$cpu.NumberOfLogicalProcessors}else{0}
        CPUPercent=$cpuPct; TotalRAMGB=$totalMem; UsedRAMGB=$usedMem; FreeRAMGB=$freeMem; MemoryPercent=$memPct
        Uptime=$uptime; Disks=$disks; Processes=$processes; Services=$services; PhysicalDisks=$physical
        Admin=([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    }
    return $result
}
function Send-Response($Context,[int]$Status,[string]$ContentType,[string]$Body) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($Body)
    $Context.Response.StatusCode=$Status
    $Context.Response.ContentType=$ContentType
    $Context.Response.ContentEncoding=[Text.Encoding]::UTF8
    $Context.Response.Headers['Cache-Control']='no-store'
    $Context.Response.Headers['X-Content-Type-Options']='nosniff'
    $Context.Response.Headers['X-Frame-Options']='DENY'
    $Context.Response.Headers['Referrer-Policy']='no-referrer'
    $Context.Response.ContentLength64=$bytes.Length
    $Context.Response.OutputStream.Write($bytes,0,$bytes.Length)
    $Context.Response.OutputStream.Close()
}
function Read-RequestBody($Request) {
    $reader = [IO.StreamReader]::new($Request.InputStream,$Request.ContentEncoding)
    try { return $reader.ReadToEnd() } finally { $reader.Dispose() }
}
function Invoke-Maintenance([string]$Action) {
    Write-Log "Maintenance requested: $Action by $env:USERDOMAIN\$env:USERNAME"
    switch ($Action) {
        'flush-dns' {
            $p = Start-Process -FilePath ipconfig.exe -ArgumentList '/flushdns' -Wait -PassThru -NoNewWindow
            return [pscustomobject]@{Ok=($p.ExitCode -eq 0); Message="DNS cache flush finished (exit code $($p.ExitCode))."}
        }
        'open-temp' {
            Start-Process explorer.exe -ArgumentList $env:TEMP
            return [pscustomobject]@{Ok=$true;Message='Opened your user TEMP folder in File Explorer. Review files and delete manually.'}
        }
        'network-report' {
            $file = Join-Path $script:LogDir ("NetworkReport-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
            $lines = @('PC Health Dashboard - Network report',("Created: "+(Get-Date)),('Computer: '+$env:COMPUTERNAME),'','--- ipconfig /all ---')
            $lines += (ipconfig.exe /all 2>&1 | Out-String)
            $lines += '--- route print ---'
            $lines += (route.exe print 2>&1 | Out-String)
            $lines += '--- DNS lookup (localhost only) ---'
            $lines += (Resolve-DnsName localhost -ErrorAction SilentlyContinue | Out-String)
            $lines | Set-Content -Path $file -Encoding UTF8
            return [pscustomobject]@{Ok=$true;Message="Saved network report: $file"}
        }
        'sfc-verify' {
            Write-Log 'Starting sfc /verifyonly'
            $p = Start-Process -FilePath sfc.exe -ArgumentList '/verifyonly' -Wait -PassThru -NoNewWindow
            return [pscustomobject]@{Ok=($p.ExitCode -eq 0);Message="System File Checker verification completed (exit code $($p.ExitCode)). It verifies files but does not repair them."}
        }
        'dism-scan' {
            Write-Log 'Starting DISM /ScanHealth'
            $p = Start-Process -FilePath dism.exe -ArgumentList '/Online','/Cleanup-Image','/ScanHealth' -Wait -PassThru -NoNewWindow
            return [pscustomobject]@{Ok=($p.ExitCode -eq 0);Message="DISM component-store scan completed (exit code $($p.ExitCode)). This can take several minutes."}
        }
        default { return [pscustomobject]@{Ok=$false;Message='Unknown or disallowed action.'} }
    }
}

$html = @'
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>PC Health Center V5</title>
<style>
:root{--bg:#0b1020;--panel:#131b2e;--panel2:#19243a;--line:#263550;--text:#e9efff;--muted:#91a2bf;--blue:#66a8ff;--green:#45d6a0;--yellow:#ffc76a;--red:#ff7585}
*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at top,#15213b 0,#0b1020 50%);color:var(--text);font:14px/1.5 Segoe UI,Arial,sans-serif}
.layout{display:grid;grid-template-columns:245px 1fr;min-height:100vh}.sidebar{background:#0b1221;border-right:1px solid var(--line);padding:24px 16px;position:sticky;top:0;height:100vh}
.brand{display:flex;gap:12px;align-items:center;margin:0 8px 28px}.logo{width:38px;height:38px;border-radius:12px;background:linear-gradient(135deg,#3989ff,#6a68ff);display:grid;place-items:center;font-weight:800}.brand strong{font-size:15px}.brand small{display:block;color:var(--muted);font-size:11px}
.nav-label{color:#617493;font-size:10px;font-weight:700;letter-spacing:1.5px;padding:12px 12px 8px}.nav{width:100%;border:0;background:transparent;color:#9fb0cb;text-align:left;padding:12px;border-radius:10px;display:flex;gap:12px;align-items:center;cursor:pointer;font:inherit}.nav:hover,.nav.active{background:#1b2a45;color:#fff}.nav.active{box-shadow:inset 3px 0 var(--blue)}.nav .ico{width:18px;text-align:center}
.side-foot{position:absolute;bottom:20px;left:20px;right:20px;color:var(--muted);font-size:11px;border-top:1px solid var(--line);padding-top:14px}
main{padding:30px clamp(18px,3vw,42px);max-width:1600px;width:100%;margin:auto}.topbar{display:flex;justify-content:space-between;gap:16px;align-items:center;margin-bottom:24px}.eyebrow{color:var(--blue);text-transform:uppercase;letter-spacing:1.5px;font-size:11px;font-weight:700}.topbar h1{font-size:27px;margin:4px 0}.subtitle{color:var(--muted)}.top-actions{display:flex;gap:10px;align-items:center;flex-wrap:wrap}.pill{border:1px solid var(--line);background:#111a2b;border-radius:20px;padding:8px 12px;color:var(--muted);font-size:12px}
.page{display:none}.page.active{display:block}.grid{display:grid;gap:16px}.stats{grid-template-columns:repeat(4,minmax(0,1fr));margin-bottom:18px}.two{grid-template-columns:repeat(2,minmax(0,1fr))}.three{grid-template-columns:repeat(3,minmax(0,1fr))}
.card{background:linear-gradient(145deg,#151f33,#111929);border:1px solid var(--line);border-radius:16px;padding:20px;min-width:0;box-shadow:0 8px 30px #0002}.card-head{display:flex;justify-content:space-between;align-items:center;gap:12px;margin-bottom:16px}.card h3{margin:0;font-size:14px}.muted{color:var(--muted)}.metric{font-size:30px;font-weight:750;letter-spacing:-1px;margin:6px 0}.metric small{font-size:13px;color:var(--muted);font-weight:500;letter-spacing:0}.trend{font-size:12px;color:var(--green)}.bar{height:8px;background:#25324a;border-radius:9px;overflow:hidden;margin-top:12px}.bar span{height:100%;display:block;background:linear-gradient(90deg,#438fff,#7b75ff);border-radius:9px;width:0;transition:width .3s}.bar.warn span{background:linear-gradient(90deg,#ffc76a,#ff7585)}
canvas{width:100%;height:220px;display:block}.chart-legend{display:flex;gap:16px;font-size:11px;color:var(--muted)}.dot{display:inline-block;width:7px;height:7px;border-radius:50%;margin-right:5px;background:var(--blue)}
table{width:100%;border-collapse:collapse;font-size:12px}th{text-align:left;color:#7f93b4;font-weight:600;padding:10px 8px;border-bottom:1px solid var(--line)}td{padding:10px 8px;border-bottom:1px solid #202c41;color:#c9d5e9}tr:last-child td{border-bottom:0}.status{display:inline-block;border-radius:20px;padding:3px 8px;font-size:10px;background:#1d3a34;color:var(--green)}.status.warn{background:#3d3324;color:var(--yellow)}.status.bad{background:#402530;color:var(--red)}
.info-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}.info{padding:12px;background:#10182a;border-radius:10px}.info label{display:block;color:var(--muted);font-size:11px}.info strong{display:block;margin-top:4px;word-break:break-word}
.btn{border:1px solid #345078;background:#1b3152;color:#dceaff;border-radius:9px;padding:10px 14px;cursor:pointer;font:inherit}.btn:hover{background:#26446e}.btn.primary{background:#387de1;border-color:#387de1;color:white}.btn.safe{border-color:#2d695b;background:#17382f;color:#a8f3d6}.btn:disabled{opacity:.5;cursor:wait}.actions{display:flex;gap:10px;flex-wrap:wrap}.notice{background:#172a40;border:1px solid #2d4d70;padding:14px;border-radius:12px;color:#b9d8ff;margin-bottom:16px}.notice.warn{background:#332a1c;border-color:#6a522d;color:#ffe0a5}.alert{padding:12px 14px;border:1px solid var(--line);background:#10182a;border-radius:10px;margin-bottom:9px}.alert.good{border-color:#285e50}.alert.warn{border-color:#70562c}.alert.bad{border-color:#743846}.empty{color:var(--muted);padding:15px;text-align:center}.footer{margin-top:22px;color:#6c7f9e;font-size:11px;display:flex;justify-content:space-between;gap:12px;flex-wrap:wrap}
@media(max-width:1050px){.stats{grid-template-columns:repeat(2,1fr)}.two,.three{grid-template-columns:1fr}}
@media(max-width:720px){.layout{grid-template-columns:1fr}.sidebar{height:auto;position:relative;padding:12px}.brand{margin:4px 8px 12px}.side-foot,.nav-label{display:none}.navs{display:flex;overflow:auto;gap:5px}.nav{white-space:nowrap;width:auto;padding:9px}.nav .ico{display:none}main{padding:18px}.topbar{align-items:flex-start;flex-direction:column}.stats{grid-template-columns:1fr 1fr}.metric{font-size:24px}.info-grid{grid-template-columns:1fr}}
</style></head><body><div class="layout"><aside class="sidebar"><div class="brand"><div class="logo">PC</div><div><strong>Health Center</strong><small>V5 · Offline Monitor</small></div></div>
<div class="nav-label">MONITOR</div><div class="navs">
<button class="nav active" data-page="overview"><span class="ico">◫</span>Overview</button>
<button class="nav" data-page="performance"><span class="ico">⌁</span>Performance</button>
<button class="nav" data-page="storage"><span class="ico">▤</span>Storage</button>
<button class="nav" data-page="services"><span class="ico">⚙</span>Services</button>
<button class="nav" data-page="processes"><span class="ico">▦</span>Processes</button>
<button class="nav" data-page="system"><span class="ico">▣</span>System Info</button>
<div class="nav-label">TOOLS</div>
<button class="nav" data-page="alerts"><span class="ico">♢</span>Alerts & Health</button>
<button class="nav" data-page="maintenance"><span class="ico">🛠</span>Maintenance</button>
<button class="nav" data-page="about"><span class="ico">ⓘ</span>About & Access</button></div>
<div class="side-foot">Local-first · No cloud telemetry<br>Refresh interval: 3 seconds</div></aside>
<main><div class="topbar"><div><div class="eyebrow">Windows infrastructure monitor</div><h1 id="pageTitle">System Overview</h1><div class="subtitle" id="machineSub">Connecting to local system…</div></div><div class="top-actions"><span class="pill" id="liveStatus">● Connecting</span><span class="pill" id="lastUpdate">Waiting for sample</span><button class="btn" id="refreshBtn">↻ Refresh</button></div></div>
<div class="notice" id="banner">Loading system snapshot. Dashboard data stays on this machine unless you explicitly configure LAN access.</div>
<section class="page active" id="overview"><div class="grid stats">
<div class="card"><div class="card-head"><h3>CPU Utilization</h3><span class="status" id="cpuState">Live</span></div><div class="metric"><span id="cpuMetric">—</span><small> %</small></div><div class="muted" id="cpuName">Processor</div><div class="bar" id="cpuBar"><span></span></div></div>
<div class="card"><div class="card-head"><h3>Memory Usage</h3><span class="status" id="ramState">Live</span></div><div class="metric"><span id="ramMetric">—</span><small> %</small></div><div class="muted" id="ramDetail">—</div><div class="bar" id="ramBar"><span></span></div></div>
<div class="card"><div class="card-head"><h3>Storage Pressure</h3><span class="status" id="diskState">Scan</span></div><div class="metric"><span id="diskMetric">—</span><small> drives</small></div><div class="muted" id="diskDetail">—</div><div class="bar" id="diskBar"><span></span></div></div>
<div class="card"><div class="card-head"><h3>System Uptime</h3><span class="status">OS</span></div><div class="metric" id="uptimeMetric">—</div><div class="muted">Since last boot</div><div class="trend" id="uptimeHint">Stable system session</div></div></div>
<div class="grid two"><div class="card"><div class="card-head"><h3>Performance History</h3><span class="muted">Last 60 samples</span></div><canvas id="overviewChart"></canvas><div class="chart-legend"><span><i class="dot"></i>CPU</span><span><i class="dot" style="background:#45d6a0"></i>RAM</span></div></div><div class="card"><div class="card-head"><h3>System Health Signals</h3><span class="status" id="healthBadge">Checking</span></div><div id="overviewAlerts"></div></div></div>
<div class="grid two" style="margin-top:16px"><div class="card"><div class="card-head"><h3>Windows Service Snapshot</h3><button class="btn" data-go="services">View all</button></div><div id="servicePreview"></div></div><div class="card"><div class="card-head"><h3>Top Memory Processes</h3><button class="btn" data-go="processes">View all</button></div><div id="processPreview"></div></div></div></section>
<section class="page" id="performance"><div class="grid two"><div class="card"><div class="card-head"><h3>CPU / Memory Live Trend</h3><span class="status">3-sec samples</span></div><canvas id="perfChart"></canvas><div class="chart-legend"><span><i class="dot"></i>CPU utilization</span><span><i class="dot" style="background:#45d6a0"></i>Memory utilization</span></div></div><div class="card"><h3>Performance Details</h3><div class="info-grid" id="perfInfo" style="margin-top:16px"></div><div class="notice warn" style="margin-top:16px">CPU values use the Windows total processor performance counter when available. Fallbacks can be less precise. Process CPU is cumulative CPU time, not instantaneous percent.</div></div></div></section>
<section class="page" id="storage"><div class="card"><div class="card-head"><h3>Local Fixed Volumes</h3><span class="muted">Capacity and free space</span></div><div id="diskTable"></div></div><div class="card" style="margin-top:16px"><div class="card-head"><h3>Physical Disk Health</h3><span class="muted">Provider / driver dependent</span></div><div id="physicalTable"></div><div class="notice warn" style="margin-top:12px">Health data may be unavailable on USB drives, RAID controllers, virtual disks, or storage providers that do not expose Windows physical disk health.</div></div></section>
<section class="page" id="services"><div class="card"><div class="card-head"><h3>Selected Windows Services</h3><span class="muted">Status snapshot, not a policy change</span></div><div id="serviceTable"></div><div class="notice" style="margin-top:12px">Service state depends on Windows edition, roles, installed features, and organizational policy. A stopped service is not automatically a fault.</div></div></section>
<section class="page" id="processes"><div class="card"><div class="card-head"><h3>Top Processes by Working Set</h3><span class="muted">Current sample · top 10</span></div><div id="processTable"></div><div class="notice warn" style="margin-top:12px">Memory is current working-set usage. CPU seconds are cumulative since each process started; they are not a per-second CPU percentage. No process is terminated by this dashboard.</div></div></section>
<section class="page" id="system"><div class="grid two"><div class="card"><div class="card-head"><h3>Operating System & Host</h3></div><div class="info-grid" id="systemInfo"></div></div><div class="card"><div class="card-head"><h3>Hardware & Session</h3></div><div class="info-grid" id="hardwareInfo"></div></div></div></section>
<section class="page" id="alerts"><div class="grid two"><div class="card"><div class="card-head"><h3>Current Alerts</h3><span class="status" id="alertCount">0</span></div><div id="alertList"></div></div><div class="card"><div class="card-head"><h3>Health Score</h3><span class="muted">Rule-based signal score</span></div><div class="metric"><span id="healthScore">—</span><small> / 100</small></div><div class="bar" id="healthBar"><span></span></div><div class="muted" id="healthDescription" style="margin-top:12px">Score is a simple operational signal, not a full diagnostic or security rating.</div><hr style="border-color:var(--line);margin:20px 0"><h3>Alert thresholds</h3><p class="muted">CPU ≥ 90%, RAM ≥ 90%, any fixed volume ≥ 90% used, and any monitored service reporting Stopped. Service alerts are informational because some services may be disabled by design.</p></div></div></section>
<section class="page" id="maintenance"><div class="notice warn"><strong>Maintenance Control Center</strong><br>Actions are limited and require a confirmation prompt. Diagnostics can take time. Run elevated for best results. No automatic service disabling, registry hardening, process killing, or bulk file deletion is offered.</div><div class="grid two">
<div class="card"><div class="card-head"><h3>Quick, low-risk actions</h3><span class="status">Safe tools</span></div><p class="muted">These actions are useful for basic troubleshooting. They do not promise a performance increase.</p><div class="actions"><button class="btn safe" data-action="flush-dns">Flush DNS cache</button><button class="btn" data-action="open-temp">Open user TEMP folder</button><button class="btn" data-action="network-report">Create network report</button></div></div>
<div class="card"><div class="card-head"><h3>Windows integrity checks</h3><span class="status warn">Can take minutes</span></div><p class="muted">Read/verify-only scans. They do not intentionally repair files. Keep the console open while a scan runs.</p><div class="actions"><button class="btn" data-action="sfc-verify">SFC verify-only</button><button class="btn" data-action="dism-scan">DISM ScanHealth</button></div></div>
<div class="card"><div class="card-head"><h3>Action output</h3><span class="muted">Latest response</span></div><div class="alert" id="actionOutput">No maintenance action has run this session.</div></div>
<div class="card"><div class="card-head"><h3>Recommended operational practice</h3></div><ul class="muted"><li>Capture a baseline before changing configuration.</li><li>Check Event Viewer and Reliability Monitor for recurring faults.</li><li>Use approved change control on production servers.</li><li>Back up data and verify recovery before remediation.</li><li>Do not disable services based on a dashboard alert alone.</li></ul></div></div></section>
<section class="page" id="about"><div class="grid two"><div class="card"><h3>About this dashboard</h3><p class="muted">PC Health Center V5 is a self-contained Windows PowerShell and HTML dashboard. The UI, charts, navigation, data API, and actions run locally without external scripts, fonts, or internet access.</p><div class="info-grid"><div class="info"><label>Runtime</label><strong id="runtimeInfo">Windows PowerShell 5.1+</strong></div><div class="info"><label>Refresh</label><strong>3 seconds</strong></div><div class="info"><label>Data storage</label><strong>Live snapshot in memory</strong></div><div class="info"><label>Log file</label><strong id="logPath"></strong></div></div></div><div class="card"><h3>Local or server use</h3><p class="muted">Default address is loopback, so only the same host can open it. To view a Windows Server dashboard from another computer, start the script with a LAN address and token, then configure Windows Firewall to allow only trusted management IPs.</p><div class="notice warn">HttpListener uses HTTP, not TLS. Do not expose this dashboard directly to the internet or an untrusted network. The token is a basic access gate, not enterprise authentication.</div><p class="muted">Supported target: Windows 10/11 and Windows Server with Windows PowerShell 5.1 or PowerShell 7 on Windows. Features vary by OS version, role, permissions, and drivers.</p></div></div></section>
<div class="footer"><span>PC Health Center V5 · local monitoring only</span><span id="footerHost">Waiting for host data</span></div></main></div>
<script>
const pages={overview:'System Overview',performance:'Performance Monitor',storage:'Storage & Disk Health',services:'Windows Services',processes:'Process Monitor',system:'System Information',alerts:'Alerts & Health',maintenance:'Maintenance Control Center',about:'About & Access'};
let snap=null, cpuHistory=[], ramHistory=[], busy=false;
document.querySelectorAll('.nav').forEach(b=>b.addEventListener('click',()=>showPage(b.dataset.page)));
document.querySelectorAll('[data-go]').forEach(b=>b.addEventListener('click',()=>showPage(b.dataset.go)));
function showPage(id){document.querySelectorAll('.page').forEach(p=>p.classList.toggle('active',p.id===id));document.querySelectorAll('.nav').forEach(n=>n.classList.toggle('active',n.dataset.page===id));document.getElementById('pageTitle').textContent=pages[id]||id;}
document.getElementById('refreshBtn').addEventListener('click',refresh);
function esc(v){return String(v??'—').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function table(headers,rows){if(!rows||!rows.length)return '<div class="empty">No data available on this system</div>';return '<div style="overflow:auto"><table><thead><tr>'+headers.map(h=>'<th>'+h+'</th>').join('')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+r.map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>';}
function statusBadge(s){let t=String(s||'Unknown'),cl=t.toLowerCase()==='running'||t.toLowerCase()==='healthy'?'':t.toLowerCase()==='stopped'?'warn':'warn';return '<span class="status '+cl+'">'+esc(t)+'</span>';}
function setBar(id,v){let n=document.querySelector('#'+id+' span');n.style.width=Math.max(0,Math.min(100,Number(v)||0))+'%';document.getElementById(id).classList.toggle('warn',Number(v)>=85);}
function info(items){return items.map(x=>'<div class="info"><label>'+esc(x[0])+'</label><strong>'+esc(x[1])+'</strong></div>').join('');}
function alertsFor(s){let a=[];if(s.CPUPercent!=null&&s.CPUPercent>=90)a.push({type:'bad',text:'High CPU utilization: '+s.CPUPercent+'%'});if(s.MemoryPercent!=null&&s.MemoryPercent>=90)a.push({type:'bad',text:'High memory pressure: '+s.MemoryPercent+'%'});(s.Disks||[]).forEach(d=>{if(d.UsedPct>=90)a.push({type:'bad',text:d.Name+' volume is '+d.UsedPct+'% full ('+d.FreeGB+' GB free)'});else if(d.UsedPct>=80)a.push({type:'warn',text:d.Name+' volume is nearing capacity: '+d.UsedPct+'% used'});});(s.Services||[]).forEach(x=>{if(String(x.Status)==='Stopped')a.push({type:'warn',text:'Monitored service stopped: '+x.Name+' (may be intentional)'});});if(!a.length)a.push({type:'good',text:'No configured threshold alerts in this snapshot.'});return a;}
function renderAlerts(s){let a=alertsFor(s);document.getElementById('alertList').innerHTML=a.map(x=>'<div class="alert '+x.type+'">'+esc(x.text)+'</div>').join('');document.getElementById('overviewAlerts').innerHTML=a.slice(0,4).map(x=>'<div class="alert '+x.type+'">'+esc(x.text)+'</div>').join('');document.getElementById('alertCount').textContent=a.length;let score=100-a.reduce((n,x)=>n+(x.type==='bad'?20:x.type==='warn'?7:0),0);score=Math.max(0,score);document.getElementById('healthScore').textContent=score;setBar('healthBar',score);document.getElementById('healthBadge').textContent=score>=85?'Good':score>=60?'Attention':'Critical';document.getElementById('healthDescription').textContent='Rule-based score: '+score+'/100. Alerts are operational hints, not a security assessment.';}
function drawChart(id){let c=document.getElementById(id),ctx=c.getContext('2d'),dpr=window.devicePixelRatio||1,w=c.clientWidth,h=c.clientHeight;c.width=w*dpr;c.height=h*dpr;ctx.scale(dpr,dpr);ctx.clearRect(0,0,w,h);ctx.strokeStyle='#263550';ctx.lineWidth=1;for(let i=0;i<=4;i++){let y=10+(h-25)*i/4;ctx.beginPath();ctx.moveTo(0,y);ctx.lineTo(w,y);ctx.stroke();ctx.fillStyle='#7184a3';ctx.font='10px Segoe UI';ctx.fillText(100-i*25+'%',4,y-3);}function line(arr,color){if(arr.length<2)return;ctx.beginPath();ctx.strokeStyle=color;ctx.lineWidth=2;arr.forEach((v,i)=>{let x=8+(w-16)*i/(arr.length-1),y=10+(h-25)*(1-Math.max(0,Math.min(100,v))/100);i?ctx.lineTo(x,y):ctx.moveTo(x,y);});ctx.stroke();}line(cpuHistory,'#66a8ff');line(ramHistory,'#45d6a0');}
function render(s){snap=s;let cpu=s.CPUPercent??0,ram=s.MemoryPercent??0;cpuHistory.push(cpu);ramHistory.push(ram);if(cpuHistory.length>60)cpuHistory.shift();if(ramHistory.length>60)ramHistory.shift();document.getElementById('machineSub').textContent=s.Computer+' · '+s.MachineRole+' · '+s.OS;document.getElementById('liveStatus').textContent='● Live';document.getElementById('lastUpdate').textContent='Updated '+new Date(s.Timestamp).toLocaleTimeString();document.getElementById('banner').textContent=(s.Admin?'Administrator context':'Standard user context')+' · '+s.Computer+' · Monitoring only; no automatic configuration changes.';document.getElementById('cpuMetric').textContent=s.CPUPercent??'N/A';document.getElementById('ramMetric').textContent=s.MemoryPercent??'N/A';document.getElementById('cpuName').textContent=(s.LogicalProcessors||'?')+' logical processors';document.getElementById('ramDetail').textContent=s.UsedRAMGB+' GB used / '+s.TotalRAMGB+' GB total · '+s.FreeRAMGB+' GB free';setBar('cpuBar',cpu);setBar('ramBar',ram);document.getElementById('diskMetric').textContent=(s.Disks||[]).length;let maxDisk=Math.max(0,...(s.Disks||[]).map(d=>d.UsedPct));document.getElementById('diskDetail').textContent=maxDisk+'% max used · '+(s.Disks||[]).length+' fixed volumes';setBar('diskBar',maxDisk);document.getElementById('uptimeMetric').textContent=s.Uptime;document.getElementById('cpuState').textContent=cpu>=90?'High':'Live';document.getElementById('ramState').textContent=ram>=90?'High':'Live';document.getElementById('diskState').textContent=maxDisk>=90?'Low space':'OK';
document.getElementById('perfInfo').innerHTML=info([['CPU',s.CPU],['Logical processors',s.LogicalProcessors],['CPU utilization',s.CPUPercent+'%'],['RAM total',s.TotalRAMGB+' GB'],['RAM in use',s.UsedRAMGB+' GB'],['RAM free',s.FreeRAMGB+' GB'],['Uptime',s.Uptime],['Sample time',new Date(s.Timestamp).toLocaleString()]]);
document.getElementById('systemInfo').innerHTML=info([['Computer',s.Computer],['OS',s.OS],['Version',s.Version],['Build',s.Build],['Architecture',s.Architecture],['Machine role',s.MachineRole],['Domain / workgroup',s.Domain],['Current user',s.User]]);
document.getElementById('hardwareInfo').innerHTML=info([['Manufacturer',s.Manufacturer],['Model',s.Model],['Processor',s.CPU],['Logical processors',s.LogicalProcessors],['Administrator',s.Admin?'Yes':'No'],['PowerShell',navigator.userAgent],['Local dashboard','Offline / self-contained'],['Last snapshot',new Date(s.Timestamp).toLocaleString()]]);
let services=(s.Services||[]).map(x=>[esc(x.Name),esc(x.DisplayName),statusBadge(x.Status),esc(x.StartType||'N/A')]);document.getElementById('serviceTable').innerHTML=table(['Name','Service','Status','Start type'],services);document.getElementById('servicePreview').innerHTML=table(['Service','Status'],(s.Services||[]).slice(0,6).map(x=>[esc(x.Name),statusBadge(x.Status)]));
let proc=(s.Processes||[]).map(x=>[esc(x.Name),esc(x.PID),esc(x.MemoryMB)+' MB',esc(x.CPUSeconds)+' sec']);document.getElementById('processTable').innerHTML=table(['Process','PID','Working set','CPU time'],proc);document.getElementById('processPreview').innerHTML=table(['Process','Memory'],(s.Processes||[]).slice(0,5).map(x=>[esc(x.Name),esc(x.MemoryMB)+' MB']));
document.getElementById('diskTable').innerHTML=table(['Drive','Volume','File system','Capacity','Free','Used'],(s.Disks||[]).map(d=>[esc(d.Name),esc(d.Label),esc(d.FileSystem),esc(d.SizeGB)+' GB',esc(d.FreeGB)+' GB',statusBadge(d.UsedPct+'% used')]));document.getElementById('physicalTable').innerHTML=table(['Disk','Type','Health','Operational status','Capacity'],(s.PhysicalDisks||[]).map(d=>[esc(d.Name),esc(d.Type),statusBadge(d.Health),esc(d.Status),esc(d.SizeGB)+' GB']));
renderAlerts(s);drawChart('overviewChart');drawChart('perfChart');document.getElementById('footerHost').textContent=s.Computer+' · '+s.OS+' · '+s.Version;document.getElementById('logPath').textContent='ProgramData\\PCHealthDashboard\\V5.log';}
async function refresh(){try{let r=await fetch('/api/snapshot',{cache:'no-store'});if(!r.ok)throw Error('HTTP '+r.status);render(await r.json());}catch(e){document.getElementById('liveStatus').textContent='● Disconnected';document.getElementById('banner').textContent='Dashboard connection error: '+e.message;}}
async function runAction(action,button){let labels={'flush-dns':'Flush DNS cache','open-temp':'Open TEMP folder','network-report':'Create network report','sfc-verify':'SFC verify-only','dism-scan':'DISM ScanHealth'};if(!confirm('Run action: '+labels[action]+'?\\n\\nThis action may open a folder or run a Windows diagnostic.'))return;button.disabled=true;button.textContent='Running…';document.getElementById('actionOutput').textContent='Running '+labels[action]+'…';try{let r=await fetch('/api/action',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({action})});let j=await r.json();document.getElementById('actionOutput').textContent=j.Message||'Action finished.';document.getElementById('actionOutput').className='alert '+(j.Ok?'good':'warn');}catch(e){document.getElementById('actionOutput').textContent='Action failed: '+e.message;}finally{button.disabled=false;button.textContent=labels[action];}}
document.querySelectorAll('[data-action]').forEach(b=>b.addEventListener('click',()=>runAction(b.dataset.action,b)));refresh();setInterval(refresh,3000);window.addEventListener('resize',()=>{if(snap){drawChart('overviewChart');drawChart('perfChart');}});
</script></body></html>
'@

$listener = New-Object Net.HttpListener
$prefixAddress = $ListenAddress
if ($prefixAddress -eq '::1') { $prefixAddress='[::1]' }
$actualPort = $Port
$bound = $false
for ($i=0; $i -lt 20; $i++) {
    $tryPort = $Port + $i
    $prefix = "http://${prefixAddress}:$tryPort/"
    try {
        $listener.Prefixes.Clear()
        $listener.Prefixes.Add($prefix)
        $listener.Start()
        $actualPort=$tryPort
        $bound=$true
        break
    } catch {
        Write-Log "Bind failed on $prefix : $($_.Exception.Message)"
        if (-not (Is-Loopback $ListenAddress)) { break }
    }
}
if (-not $bound) {
    Write-Host "Unable to start dashboard listener. Try another port or run elevated if required." -ForegroundColor Red
    Write-Log 'Listener failed to start.'
    exit 1
}
$url = "http://${prefixAddress}:$actualPort/"
if (-not (Is-Loopback $ListenAddress)) { $url += '?token=' + [Uri]::EscapeDataString($AccessToken) }
Write-Log "Dashboard started at $url"
Write-Host ''
Write-Host ' PC HEALTH CENTER V5 ' -ForegroundColor Cyan
Write-Host " URL: $url" -ForegroundColor Green
Write-Host " Log: $script:LogPath"
Write-Host ' Keep this PowerShell window open. Press Ctrl+C to stop.'
Write-Host ''
if (Is-Loopback $ListenAddress) {
    try { Start-Process $url } catch { Write-Host "Open this URL manually: $url" -ForegroundColor Yellow }
} else {
    Write-Host 'LAN mode: open the URL from a trusted remote browser. Configure firewall allow-listing first.' -ForegroundColor Yellow
}
try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        try {
            $path = $context.Request.Url.AbsolutePath
            $tokenOk = $true
            if (-not (Is-Loopback $ListenAddress)) {
                $tokenOk = ($context.Request.Headers['X-PCHealth-Token'] -eq $AccessToken)
                # Token is accepted via header for API. For the initial HTML, a query token is allowed then stored in session JS.
                if ($path -eq '/' -and $context.Request.QueryString['token'] -eq $AccessToken) { $tokenOk=$true }
            }
            if (-not $tokenOk) { Send-Response $context 401 'text/plain; charset=utf-8' 'Unauthorized. Provide the configured access token.'; continue }
            switch ($path) {
                '/' {
                    $page = $html
                    if (-not (Is-Loopback $ListenAddress)) {
                        $tokenJs = [System.Web.HttpUtility]::JavaScriptStringEncode($AccessToken)
                        $page = $page.Replace("async function refresh(){", "const accessToken='$tokenJs';\nhistory.replaceState(null,'',location.pathname);\nasync function refresh(){")
                        $page = $page.Replace("fetch('/api/snapshot',{cache:'no-store'})", "fetch('/api/snapshot',{cache:'no-store',headers:{'X-PCHealth-Token':accessToken}})")
                        $page = $page.Replace("headers:{'Content-Type':'application/json'}", "headers:{'Content-Type':'application/json','X-PCHealth-Token':accessToken}")
                    }
                    Send-Response $context 200 'text/html; charset=utf-8' $page
                }
                '/api/snapshot' {
                    $json = Get-SystemSnapshot | ConvertTo-Json -Depth 6 -Compress
                    Send-Response $context 200 'application/json; charset=utf-8' $json
                }
                '/api/action' {
                    if ($context.Request.HttpMethod -ne 'POST') { Send-Response $context 405 'application/json; charset=utf-8' '{"Ok":false,"Message":"POST required"}'; continue }
                    $body = Read-RequestBody $context.Request
                    $req = $body | ConvertFrom-Json -ErrorAction Stop
                    $result = Invoke-Maintenance ([string]$req.action)
                    Send-Response $context 200 'application/json; charset=utf-8' ($result | ConvertTo-Json -Compress)
                }
                default { Send-Response $context 404 'text/plain; charset=utf-8' 'Not found' }
            }
        } catch {
            Write-Log "Request error: $($_.Exception.Message)"
            try { Send-Response $context 500 'text/plain; charset=utf-8' 'Internal dashboard error. Check the log file.' } catch {}
        }
    }
} finally {
    try { $listener.Stop(); $listener.Close() } catch {}
    Write-Log 'Dashboard stopped.'
}
