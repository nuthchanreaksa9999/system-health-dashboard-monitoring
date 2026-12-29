#requires -version 5.1
<#
.SYNOPSIS
  SYSTEM / Windows Server Health Dashboard V5 - offline, self-contained monitoring and safe maintenance.
.DESCRIPTION
  Runs a local HTTP dashboard using Windows PowerShell 5.1+ and HttpListener.
  No internet, external modules, CDN, or remote assets required.
  A local sign-in is required. Keep the listener on loopback and publish remotely only through HTTPS IIS.
  The script starts a local web server, opens the dashboard in your browser, and
  refreshes system information every three seconds. Monitoring is read-only;
  maintenance actions run only after you select an action and confirm it.
.EXAMPLE
  .\SYSTEM-Health-Dashboard-V5.ps1
  Starts the dashboard on 127.0.0.1 (default port 8765) and opens your browser.
.EXAMPLE
  .\SYSTEM-Health-Dashboard-V5.ps1 -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser
  Starts the listener without opening a browser, for use with a service wrapper.
.PARAMETER ListenAddress
  Must be loopback (default 127.0.0.1); use HTTPS IIS for remote LAN access.
.PARAMETER Port
  Default 8765. If occupied, nearby ports are tried in local mode.
.PARAMETER CredentialFile
  Machine-DPAPI-protected password file in an ACL-restricted folder.
.PARAMETER CredentialAccount
  Windows identity allowed to read the protected credential file, normally the dashboard service account.
.PARAMETER InitializeLoginPassword
  Securely prompts for the login password and stores it in the DPAPI-protected credential file, then exits.
.PARAMETER NoBrowser
  Do not launch a browser when starting the dashboard (useful for services).
.EXAMPLE
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\SYSTEM-Health-Dashboard-V5.ps1
.EXAMPLE
  .\SYSTEM-Health-Dashboard-V5.ps1 -InitializeLoginPassword
  Prompts securely and creates an encrypted credential readable by the current identity; use -CredentialAccount for a service identity.
.EXAMPLE
  Get-Help .\SYSTEM-Health-Dashboard-V5.ps1 -Full
  Displays the complete command help and usage examples.
.NOTES
  Monitoring is read-only. Maintenance buttons run only listed safe commands.
  Run as Administrator for fuller service, disk, and system details; non-admin mode still works with reduced data.
  Keep the PowerShell window open while using the dashboard; press Ctrl+C in it to stop the server.
#>
[CmdletBinding()]
param(
    [string]$ListenAddress = '127.0.0.1',
    [int]$Port = 8765,
    [string]$CredentialFile = (Join-Path $env:ProgramData 'SYSTEMHealthDashboard\Credentials\login-password.dpapi'),
    [string]$CredentialAccount = [Security.Principal.WindowsIdentity]::GetCurrent().Name,
    [switch]$InitializeLoginPassword,
    [switch]$NoBrowser
)

$ErrorActionPreference = 'Continue'
$script:StartTime = Get-Date
$script:LogPath = Join-Path $env:ProgramData 'SYSTEMHealthDashboard\V5.log'
$script:LogDir = Split-Path $script:LogPath -Parent
try { New-Item -ItemType Directory -Path $script:LogDir -Force | Out-Null } catch {}
function Write-Log([string]$Message) {
    try { Add-Content -Path $script:LogPath -Value ("[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'),$Message) } catch {}
}
function Is-Loopback([string]$Address) {
    return ($Address -eq '127.0.0.1' -or $Address -eq 'localhost' -or $Address -eq '::1')
}
if (-not (Is-Loopback $ListenAddress)) {
    Write-Host 'Sign-in credentials must not be sent over the listener HTTP connection. Bind to loopback and publish through HTTPS IIS.' -ForegroundColor Red
    exit 2
}
$script:CredentialFile = [IO.Path]::GetFullPath($CredentialFile)
$script:LoginUsername = 'OperatorMonitor'
function Set-LoginPassword {
    $password = Read-Host 'Enter the dashboard password' -AsSecureString
    if ($password.Length -lt 14) { throw 'Use a unique dashboard passphrase of at least 14 characters.' }
    $directory = Split-Path -Parent $script:CredentialFile
    New-Item -ItemType Directory -Path $directory -Force -ErrorAction Stop | Out-Null
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $directoryAcl = Get-Acl -LiteralPath $directory -ErrorAction Stop
    $directoryAcl.SetAccessRuleProtection($true,$false)
    foreach ($existingRule in @($directoryAcl.Access)) { [void]$directoryAcl.RemoveAccessRuleSpecific($existingRule) }
    $inheritance = [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit'
    $propagation = [Security.AccessControl.PropagationFlags]::None
    $administrativeRights = [Security.AccessControl.FileSystemRights]::FullControl
    foreach ($principal in @('SYSTEM','BUILTIN\Administrators',$identity) | Select-Object -Unique) {
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($principal,$administrativeRights,$inheritance,$propagation,'Allow')
        $directoryAcl.AddAccessRule($rule)
    }
    $serviceRule = New-Object Security.AccessControl.FileSystemAccessRule($CredentialAccount,[Security.AccessControl.FileSystemRights]::ReadAndExecute,$inheritance,$propagation,'Allow')
    $directoryAcl.AddAccessRule($serviceRule)
    Set-Acl -LiteralPath $directory -AclObject $directoryAcl -ErrorAction Stop
    Add-Type -AssemblyName System.Security -ErrorAction Stop
    $passwordBytes = [Text.Encoding]::UTF8.GetBytes((ConvertTo-PlainText $password))
    try {
        $protectedBytes = [Security.Cryptography.ProtectedData]::Protect($passwordBytes,$null,[Security.Cryptography.DataProtectionScope]::LocalMachine)
        [Convert]::ToBase64String($protectedBytes) | Set-Content -LiteralPath $script:CredentialFile -Encoding ASCII -ErrorAction Stop
    } finally { [Array]::Clear($passwordBytes,0,$passwordBytes.Length) }
    $fileAcl = Get-Acl -LiteralPath $script:CredentialFile -ErrorAction Stop
    $fileAcl.SetAccessRuleProtection($true,$false)
    foreach ($existingRule in @($fileAcl.Access)) { [void]$fileAcl.RemoveAccessRuleSpecific($existingRule) }
    foreach ($principal in @('SYSTEM','BUILTIN\Administrators',$identity) | Select-Object -Unique) {
        $rule = New-Object Security.AccessControl.FileSystemAccessRule($principal,$administrativeRights,'Allow')
        $fileAcl.AddAccessRule($rule)
    }
    $fileServiceRule = New-Object Security.AccessControl.FileSystemAccessRule($CredentialAccount,[Security.AccessControl.FileSystemRights]::Read,'Allow')
    $fileAcl.AddAccessRule($fileServiceRule)
    Set-Acl -LiteralPath $script:CredentialFile -AclObject $fileAcl -ErrorAction Stop
    Write-Host "Encrypted login password saved to $script:CredentialFile; access is restricted to administrators, SYSTEM, and $CredentialAccount." -ForegroundColor Green
    Write-Warning 'Use a unique, long passphrase. The password is not embedded in this script.'
}
function ConvertTo-PlainText([Security.SecureString]$SecureValue) {
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureValue)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}
function Get-LoginPassword {
    if (-not (Test-Path -LiteralPath $script:CredentialFile -PathType Leaf)) {
        throw 'Login credential is missing. Run -InitializeLoginPassword from an elevated prompt and set -CredentialAccount to the dashboard service identity.'
    }
    Add-Type -AssemblyName System.Security -ErrorAction Stop
    $protectedBytes = [Convert]::FromBase64String((Get-Content -LiteralPath $script:CredentialFile -Raw -ErrorAction Stop).Trim())
    $passwordBytes = [Security.Cryptography.ProtectedData]::Unprotect($protectedBytes,$null,[Security.Cryptography.DataProtectionScope]::LocalMachine)
    try { return [Text.Encoding]::UTF8.GetString($passwordBytes) }
    finally { [Array]::Clear($passwordBytes,0,$passwordBytes.Length) }
}
if ($InitializeLoginPassword) {
    try { Set-LoginPassword; exit 0 }
    catch { Write-Host "Could not initialize login password: $($_.Exception.Message)" -ForegroundColor Red; exit 2 }
}
try { $script:LoginPassword = Get-LoginPassword }
catch { Write-Host $_.Exception.Message -ForegroundColor Red; exit 2 }
$script:Sessions = @{}
$script:LoginFailureCount = 0
$script:LoginBlockedUntil = [DateTime]::MinValue
function Test-FixedTimeString([string]$Expected,[string]$Actual) {
    if ($null -eq $Actual) { $Actual = '' }
    $expectedBytes = [Text.Encoding]::UTF8.GetBytes($Expected)
    $actualBytes = [Text.Encoding]::UTF8.GetBytes($Actual)
    $difference = $expectedBytes.Length -bxor $actualBytes.Length
    $length = [math]::Max($expectedBytes.Length,$actualBytes.Length)
    for ($i=0; $i -lt $length; $i++) {
        $left = if ($i -lt $expectedBytes.Length) { [int]$expectedBytes[$i] } else { 0 }
        $right = if ($i -lt $actualBytes.Length) { [int]$actualBytes[$i] } else { 0 }
        $difference = $difference -bor ($left -bxor $right)
    }
    return ($difference -eq 0)
}
function Test-Session($Context) {
    $cookie = $Context.Request.Cookies['SYSTEMHealthSession']
    if (-not $cookie -or [string]::IsNullOrEmpty($cookie.Value)) { return $false }
    $sessionToken = $cookie.Value
    if (-not $script:Sessions.ContainsKey($sessionToken)) { return $false }
    if ($script:Sessions[$sessionToken] -le [DateTime]::UtcNow) {
        $script:Sessions.Remove($sessionToken)
        return $false
    }
    $script:Sessions[$sessionToken] = [DateTime]::UtcNow.AddHours(8)
    return $true
}
function New-SessionToken {
    $bytes = New-Object byte[] 32
    $generator = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
    return [BitConverter]::ToString($bytes).Replace('-','').ToLowerInvariant()
}
function Send-Unauthorized($Context) {
    Send-Response $Context 401 'application/json; charset=utf-8' '{"Ok":false,"Message":"Sign-in required."}'
}
function Set-SessionCookie($Context,[string]$Value,[int]$MaxAge) {
    $secure = if ($Context.Request.Headers['X-Forwarded-Proto'] -eq 'https') { '; Secure' } else { '' }
    $Context.Response.Headers['Set-Cookie'] = "SYSTEMHealthSession=$Value; Path=/; HttpOnly; SameSite=Strict; Max-Age=$MaxAge$secure"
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
    $uptime = if ($os) {
        $uptimeSpan = New-TimeSpan -Start $os.LastBootUpTime -End (Get-Date)
        $uptimeParts = @()
        if ($uptimeSpan.Days -gt 0) { $uptimeParts += '{0}d' -f $uptimeSpan.Days }
        if ($uptimeSpan.Hours -gt 0 -or $uptimeParts.Count -gt 0) { $uptimeParts += '{0}h' -f $uptimeSpan.Hours }
        if ($uptimeSpan.Minutes -gt 0 -or $uptimeParts.Count -gt 0) { $uptimeParts += '{0}m' -f $uptimeSpan.Minutes }
        if ($uptimeSpan.Seconds -gt 0 -or $uptimeParts.Count -eq 0) { $uptimeParts += '{0}s' -f $uptimeSpan.Seconds }
        $uptimeParts -join ' '
    } else { 'Unavailable' }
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
            $lines = @('SYSTEM Health Dashboard - Network report',("Created: "+(Get-Date)),('Computer: '+$env:COMPUTERNAME),'','--- ipconfig /all ---')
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

$loginHtml = @'
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="color-scheme" content="dark"><title>Sign in | SYSTEM Health Center</title>
<style>
:root{color-scheme:dark;--bg:#050914;--panel:#0b172b;--line:#1a3354;--text:#e8f2ff;--muted:#91a4c1;--blue:#159cff;--cyan:#39d8ff;--red:#ff8797}
*{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;padding:24px;background:radial-gradient(ellipse at 50% 0,#12305a 0,#080f1d 46%,#050914 100%);color:var(--text);font:15px/1.5 "Segoe UI",Arial,sans-serif}
.shell{width:min(100%,440px)}.brand{display:flex;align-items:center;gap:12px;margin:0 auto 22px;width:max-content}.logo{width:44px;height:44px;display:grid;place-items:center;border:1px solid #2863a0;border-radius:14px;background:linear-gradient(145deg,#16477f,#0a1a31);color:#9fe0ff;font-size:13px;font-weight:800;letter-spacing:1px;box-shadow:0 0 25px #078fff30}.brand strong{display:block;font-size:14px;letter-spacing:.1em}.brand small{display:block;color:var(--muted);font-size:9px;letter-spacing:.17em}
.card{padding:clamp(25px,6vw,38px);border:1px solid #1b3558;border-radius:20px;background:linear-gradient(155deg,#0d1b32f5,#091426f7);box-shadow:0 28px 80px #0008,inset 0 1px #ffffff0a}.eyebrow{color:var(--cyan);font-size:10px;font-weight:700;letter-spacing:.2em;text-transform:uppercase}.card h1{margin:8px 0 5px;font-size:27px;letter-spacing:-.04em}.intro{margin:0 0 25px;color:var(--muted);font-size:13px}
label{display:block;margin:16px 0 7px;color:#c5d6ec;font-size:12px;font-weight:600}.field{position:relative}.field input{width:100%;height:46px;padding:0 13px;border:1px solid #294363;border-radius:9px;outline:none;background:#071020;color:var(--text);font:inherit;transition:border-color .15s,box-shadow .15s}.field input:focus{border-color:var(--blue);box-shadow:0 0 0 3px #159cff25}.field input::placeholder{color:#7185a3}.submit{width:100%;height:46px;margin-top:24px;border:1px solid #28a9ef;border-radius:9px;background:linear-gradient(100deg,#087ed1,#147fe0);color:white;font:inherit;font-weight:700;cursor:pointer;box-shadow:0 8px 22px #087eff30}.submit:hover{filter:brightness(1.12)}.submit:disabled{opacity:.6;cursor:wait}.error{min-height:22px;margin-top:12px;color:var(--red);font-size:12px}.foot{margin:22px 4px 0;color:#778ba7;text-align:center;font-size:11px}.lock{display:inline-flex;align-items:center;gap:7px;margin-top:18px;padding:7px 10px;border:1px solid #1a3856;border-radius:99px;color:#9eb6d3;font-size:10px}
</style></head><body><main class="shell"><div class="brand"><div class="logo" aria-hidden="true">SM</div><div><strong>SYSTEM HEALTH</strong><small>MONITORING CONSOLE</small></div></div><section class="card" aria-labelledby="loginTitle"><div class="eyebrow">Secure sign-in</div><h1 id="loginTitle">Welcome back</h1><p class="intro">Sign in to view this system’s health dashboard.</p><form id="loginForm"><label for="username">Username</label><div class="field"><input id="username" name="username" autocomplete="username" placeholder="Enter your username" required autofocus></div><label for="password">Password</label><div class="field"><input id="password" name="password" type="password" autocomplete="current-password" placeholder="Enter your password" required></div><button class="submit" id="submitBtn" type="submit">Sign in</button><div class="error" id="error" role="alert" aria-live="polite"></div></form><div class="lock"><span aria-hidden="true">◆</span> Authorized monitoring access</div></section><p class="foot">SYSTEM Health Center V5 · Local system monitoring</p></main>
<script>
const form=document.getElementById('loginForm'),button=document.getElementById('submitBtn'),error=document.getElementById('error');
form.addEventListener('submit',async event=>{event.preventDefault();button.disabled=true;button.textContent='Verifying…';error.textContent='';try{const response=await fetch('/api/login',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({username:form.username.value,password:form.password.value})});const result=await response.json();if(!response.ok)throw Error(result.Message||'Sign-in failed. Check your username and password.');window.location.replace('/');}catch(e){error.textContent=e.message||'Unable to sign in. Try again.';form.password.value='';form.password.focus();}finally{button.disabled=false;button.textContent='Sign in';}});
</script></body></html>
'@

$html = @'
<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>SYSTEM Health Center V5</title>
<style>
:root{--bg:#050914;--panel:#091426;--panel2:#0d1b31;--line:#142b4b;--text:#e8f2ff;--muted:#8296b5;--blue:#159cff;--cyan:#39d8ff;--green:#38d9a0;--yellow:#ffc76a;--red:#ff7185}
*{box-sizing:border-box}body{margin:0;background:radial-gradient(ellipse at 50% -20%,#102b50 0,#050914 52%);color:var(--text);font:14px/1.5 "Segoe UI",Arial,sans-serif;min-height:100vh}
.layout{min-height:100vh}.app-header{position:sticky;top:0;z-index:10;display:flex;align-items:center;gap:clamp(14px,2vw,30px);padding:14px clamp(18px,3.4vw,48px);background:#050914ed;border-bottom:1px solid #112440;backdrop-filter:blur(16px)}
.brand{display:flex;gap:11px;align-items:center;flex:0 0 auto}.logo{width:40px;height:40px;border:1px solid #245e9e;border-radius:13px;background:linear-gradient(145deg,#123b70,#07172c);box-shadow:0 0 22px #087eff35;display:grid;place-items:center;color:#72caff;font-size:12px;font-weight:800;letter-spacing:1px}.brand strong{font-size:15px;letter-spacing:.08em}.brand small{display:block;color:var(--muted);font-size:9px;letter-spacing:.16em}
.navs{display:flex;align-items:center;gap:4px;flex:1;min-width:0;overflow-x:auto;scrollbar-width:none}.navs::-webkit-scrollbar{display:none}.nav{position:relative;flex:0 0 auto;border:0;background:transparent;color:#91a4c1;text-align:center;padding:11px 12px;border-radius:8px 8px 0 0;cursor:pointer;font:inherit;font-size:12px;font-weight:500;line-height:1.2;white-space:nowrap;transition:color .18s,background .18s}.nav:hover,.nav.active{background:#0c1a30;color:#dff5ff}.nav.active{color:#77caff}.nav.active:after{content:"";position:absolute;left:12px;right:12px;bottom:0;height:2px;background:linear-gradient(90deg,var(--blue),var(--cyan));box-shadow:0 0 12px #17aaff}
.header-tools{display:flex;align-items:center;justify-content:flex-end;gap:9px;flex:0 0 auto}.pill{display:inline-flex;align-items:center;gap:8px;border:1px solid #17345b;background:#09172b;border-radius:999px;padding:8px 11px;color:#a9bdd9;font-size:11px;white-space:nowrap}.live-dot{width:7px;height:7px;border-radius:50%;background:var(--green);box-shadow:0 0 10px var(--green)}.live-status.is-error .live-dot{background:var(--red);box-shadow:0 0 10px var(--red)}
main{padding:27px clamp(18px,3.4vw,48px) 34px;max-width:1740px;width:100%;margin:auto}.topbar{display:flex;justify-content:space-between;gap:16px;align-items:flex-end;margin-bottom:18px}.eyebrow{color:#52baff;text-transform:uppercase;letter-spacing:1.8px;font-size:10px;font-weight:700}.topbar h1{font-size:26px;letter-spacing:-.03em;margin:3px 0}.subtitle{color:var(--muted);font-size:12px}.top-actions{display:flex;gap:10px;align-items:center;flex-wrap:wrap}.page{display:none}.page.active{display:block}.grid{display:grid;gap:14px}.stats{grid-template-columns:repeat(5,minmax(0,1fr));margin-bottom:14px}.two{grid-template-columns:repeat(2,minmax(0,1fr))}.three{grid-template-columns:repeat(3,minmax(0,1fr))}.overview-main{grid-template-columns:minmax(0,1.8fr) minmax(280px,1fr);margin-bottom:14px}.overview-bottom{grid-template-columns:repeat(3,minmax(0,1fr));margin-bottom:14px}
.card{background:linear-gradient(145deg,#09172b,#071020 78%);border:1px solid #142b4a;border-radius:14px;padding:18px;min-width:0;box-shadow:0 12px 34px #0004,inset 0 1px #ffffff08}.stats .card{padding:16px 17px;min-height:137px;position:relative;overflow:hidden}.stats .card:after{content:"";position:absolute;right:-34px;top:-45px;width:115px;height:115px;border-radius:50%;background:#087dff0b;filter:blur(3px);pointer-events:none}.card-head{display:flex;justify-content:space-between;align-items:center;gap:12px;margin-bottom:14px}.card h3{margin:0;color:#9ecfff;font-size:12px;font-weight:700;letter-spacing:.06em;text-transform:uppercase}.muted{color:var(--muted)}.metric{font-size:29px;font-weight:700;letter-spacing:-1px;margin:5px 0;color:#b7e9ff;text-shadow:0 0 20px #159cff3a}.metric small{font-size:12px;color:var(--muted);font-weight:500;letter-spacing:0;text-shadow:none}.trend{font-size:11px;color:var(--green)}.bar{height:6px;background:#142644;border-radius:9px;overflow:hidden;margin-top:12px}.bar span{height:100%;display:block;background:linear-gradient(90deg,#087dff,#35d5ff);border-radius:9px;width:0;transition:width .3s}.bar.warn span{background:linear-gradient(90deg,#ffc76a,#ff7185)}.health-ring{width:66px;height:66px;margin:0 auto 3px;border-radius:50%;display:grid;place-items:center;background:conic-gradient(var(--cyan) var(--score,0%),#152b49 0);position:relative;box-shadow:0 0 22px #078fff21}.health-ring:before{content:"";position:absolute;inset:5px;background:#091426;border-radius:50%}.health-ring strong{position:relative;font-size:16px;color:#b7e9ff}.health-stat{text-align:center}.health-stat .card-head{justify-content:center;margin-bottom:8px}
canvas{width:100%;height:230px;display:block}.chart-legend{display:flex;gap:16px;font-size:11px;color:var(--muted)}.dot{display:inline-block;width:7px;height:7px;border-radius:50%;margin-right:5px;background:var(--blue)}table{width:100%;border-collapse:collapse;font-size:12px}th{text-align:left;color:#8298b9;font-weight:600;padding:9px 8px;border-bottom:1px solid var(--line)}td{padding:9px 8px;border-bottom:1px solid #10223c;color:#c9d8eb}tr:last-child td{border-bottom:0}.status{display:inline-block;border-radius:20px;padding:3px 8px;font-size:10px;background:#12382f;color:var(--green)}.status.warn{background:#382d1c;color:var(--yellow)}.status.bad{background:#3e202c;color:var(--red)}
.info-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}.info{padding:10px;background:#0a192d;border:1px solid #102644;border-radius:9px;min-width:0}.info label{display:block;color:var(--muted);font-size:10px}.info strong{display:block;margin-top:4px;font-size:12px;word-break:break-word}.btn{border:1px solid #1d5485;background:#0d2745;color:#c9e8ff;border-radius:8px;padding:8px 12px;cursor:pointer;font:inherit;font-size:11px;white-space:nowrap;transition:background .18s,border-color .18s}.btn:hover{background:#12385f;border-color:#318dd1}.btn:focus-visible,.nav:focus-visible{outline:2px solid var(--cyan);outline-offset:2px}.btn.primary{background:#087ed1;border-color:#159cff;color:white}.btn.safe{border-color:#23664f;background:#103527;color:#a8f3d6}.btn:disabled{opacity:.5;cursor:wait}.actions{display:flex;gap:10px;flex-wrap:wrap}.notice{background:#0b1c32;border:1px solid #17416b;padding:12px 14px;border-radius:10px;color:#afd7ff;margin-bottom:14px;font-size:12px}.notice.warn{background:#2c2418;border-color:#5a472b;color:#ffe0a5}.alert{padding:10px 12px;border:1px solid var(--line);background:#0a192d;border-radius:9px;margin-bottom:8px;font-size:12px}.alert.good{border-color:#205844}.alert.warn{border-color:#5c4827}.alert.bad{border-color:#633142}.empty{color:var(--muted);padding:15px;text-align:center}.footer{margin-top:18px;color:#647b9b;font-size:10px;display:flex;justify-content:space-between;gap:12px;flex-wrap:wrap}.disk-row{margin:12px 0}.disk-row-head{display:flex;justify-content:space-between;gap:10px;margin-bottom:6px;font-size:11px}.disk-row-head strong{color:#d6e8ff}.usage-track{height:6px;border-radius:10px;background:#142644;overflow:hidden}.usage-track span{height:100%;display:block;background:linear-gradient(90deg,#087dff,#35d5ff);border-radius:10px}.usage-track.warn span{background:linear-gradient(90deg,#ffc76a,#ff7185)}.card-link{margin-top:12px}
@media(max-width:1450px){.app-header{flex-wrap:wrap;gap:8px 16px}.brand{min-width:180px}.navs{order:3;flex-basis:100%}.header-tools{margin-left:auto}.stats{grid-template-columns:repeat(3,minmax(0,1fr))}.overview-main{grid-template-columns:minmax(0,1.5fr) minmax(250px,1fr)}}
@media(max-width:900px){.overview-main,.overview-bottom{grid-template-columns:repeat(2,minmax(0,1fr))}.overview-main .chart-card{grid-column:1/-1}.two,.three{grid-template-columns:1fr}.stats{grid-template-columns:repeat(2,minmax(0,1fr))}}
@media(max-width:620px){.app-header{position:relative;padding:12px 14px}.brand{min-width:0}.header-tools{gap:6px}.header-tools .pill{padding:7px 9px}.navs{margin:0 -4px;width:calc(100% + 8px)}.nav{padding:10px 11px;font-size:11px}main{padding:20px 14px}.topbar{align-items:flex-start;flex-direction:column}.stats,.overview-main,.overview-bottom{grid-template-columns:1fr}.overview-main .chart-card{grid-column:auto}.stats .card{min-height:125px}.metric{font-size:25px}.info-grid{grid-template-columns:1fr}canvas{height:200px}.card{padding:15px}.footer{font-size:9px}}
</style></head><body><div class="layout"><header class="app-header">
<div class="brand"><div class="logo" aria-hidden="true">SM</div><div><strong>SYSTEM HEALTH</strong><small>LOCAL SYSTEM MONITOR</small></div></div>
<nav class="navs" aria-label="Dashboard sections">
<button class="nav active" type="button" data-page="overview" aria-current="page">Dashboard</button>
<button class="nav" type="button" data-page="performance">Performance</button>
<button class="nav" type="button" data-page="storage">Storage</button>
<button class="nav" type="button" data-page="services">Services</button>
<button class="nav" type="button" data-page="processes">Processes</button>
<button class="nav" type="button" data-page="system">System Info</button>
<button class="nav" type="button" data-page="alerts">Alerts</button>
<button class="nav" type="button" data-page="maintenance">Maintenance</button>
<button class="nav" type="button" data-page="about">About</button>
</nav>
<div class="header-tools"><span class="pill live-status" id="liveStatus"><span class="live-dot" aria-hidden="true"></span><span id="liveLabel">Connecting</span></span><span class="pill" id="lastUpdate">Waiting for sample</span><button class="btn" id="refreshBtn" type="button">Refresh</button><button class="btn" id="logoutBtn" type="button">Sign out</button></div>
</header>
<main><div class="topbar"><div><div class="eyebrow">Real-time Windows health</div><h1 id="pageTitle">System Overview</h1><div class="subtitle" id="machineSub">Connecting to local system...</div></div></div>
<div class="notice" id="banner">Loading system snapshot. Remote access should use the approved HTTPS IIS site; the PowerShell listener stays on loopback.</div>
<section class="page active" id="overview"><div class="grid stats">
<div class="card"><div class="card-head"><h3>CPU Utilization</h3><span class="status" id="cpuState">Live</span></div><div class="metric"><span id="cpuMetric">N/A</span><small> %</small></div><div class="muted" id="cpuName">Processor</div><div class="bar" id="cpuBar"><span></span></div></div>
<div class="card"><div class="card-head"><h3>Memory Usage</h3><span class="status" id="ramState">Live</span></div><div class="metric"><span id="ramMetric">N/A</span><small> %</small></div><div class="muted" id="ramDetail">N/A</div><div class="bar" id="ramBar"><span></span></div></div>
<div class="card"><div class="card-head"><h3>Storage Pressure</h3><span class="status" id="diskState">Scan</span></div><div class="metric"><span id="diskMetric">N/A</span><small> drives</small></div><div class="muted" id="diskDetail">N/A</div><div class="bar" id="diskBar"><span></span></div></div>
<div class="card health-stat"><div class="card-head"><h3>System Health</h3></div><div class="health-ring" id="healthRing" role="img" aria-label="System health score"><strong id="overviewHealthScore">N/A</strong></div><div class="muted" id="overviewHealthLabel">Awaiting first sample</div></div>
<div class="card"><div class="card-head"><h3>System Uptime</h3><span class="status">OS</span></div><div class="metric" id="uptimeMetric" style="font-size:20px">N/A</div><div class="muted">Since last boot</div></div></div>
<div class="grid overview-main"><div class="card chart-card"><div class="card-head"><h3>Performance History</h3><span class="muted">Recent CPU and memory samples</span></div><canvas id="overviewChart" aria-label="CPU and memory utilization history"></canvas><div class="chart-legend"><span><i class="dot"></i>CPU</span><span><i class="dot" style="background:#38d9a0"></i>Memory</span></div></div><div class="card"><div class="card-head"><h3>System Summary</h3><button class="btn" type="button" data-go="system">System details</button></div><div class="info-grid" id="overviewSummary"></div><div class="card-head" style="margin-top:18px"><h3>Health Signals</h3><span class="status" id="healthBadge">Checking</span></div><div id="overviewAlerts"></div></div></div>
<div class="grid overview-bottom"><div class="card"><div class="card-head"><h3>Local Storage</h3><button class="btn" type="button" data-go="storage">View details</button></div><div id="overviewStorage"></div></div><div class="card"><div class="card-head"><h3>Top Memory Processes</h3><button class="btn" type="button" data-go="processes">View all</button></div><div id="processPreview"></div></div><div class="card"><div class="card-head"><h3>Windows Services</h3><button class="btn" type="button" data-go="services">View all</button></div><div id="servicePreview"></div></div></div></section>
<section class="page" id="performance"><div class="grid two"><div class="card"><div class="card-head"><h3>CPU / Memory Live Trend</h3><span class="status">3-sec samples</span></div><canvas id="perfChart"></canvas><div class="chart-legend"><span><i class="dot"></i>CPU utilization</span><span><i class="dot" style="background:#45d6a0"></i>Memory utilization</span></div></div><div class="card"><h3>Performance Details</h3><div class="info-grid" id="perfInfo" style="margin-top:16px"></div><div class="notice warn" style="margin-top:16px">CPU values use the Windows total processor performance counter when available. Fallbacks can be less precise. Process CPU is cumulative CPU time, not instantaneous percent.</div></div></div></section>
<section class="page" id="storage"><div class="card"><div class="card-head"><h3>Local Fixed Volumes</h3><span class="muted">Capacity and free space</span></div><div id="diskTable"></div></div><div class="card" style="margin-top:16px"><div class="card-head"><h3>Physical Disk Health</h3><span class="muted">Provider / driver dependent</span></div><div id="physicalTable"></div><div class="notice warn" style="margin-top:12px">Health data may be unavailable on USB drives, RAID controllers, virtual disks, or storage providers that do not expose Windows physical disk health.</div></div></section>
<section class="page" id="services"><div class="card"><div class="card-head"><h3>Selected Windows Services</h3><span class="muted">Status snapshot, not a policy change</span></div><div id="serviceTable"></div><div class="notice" style="margin-top:12px">Service state depends on Windows edition, roles, installed features, and organizational policy. A stopped service is not automatically a fault.</div></div></section>
<section class="page" id="processes"><div class="card"><div class="card-head"><h3>Top Processes by Working Set</h3><span class="muted">Current sample  |  top 10</span></div><div id="processTable"></div><div class="notice warn" style="margin-top:12px">Memory is current working-set usage. CPU seconds are cumulative since each process started; they are not a per-second CPU percentage. No process is terminated by this dashboard.</div></div></section>
<section class="page" id="system"><div class="grid two"><div class="card"><div class="card-head"><h3>Operating System & Host</h3></div><div class="info-grid" id="systemInfo"></div></div><div class="card"><div class="card-head"><h3>Hardware & Session</h3></div><div class="info-grid" id="hardwareInfo"></div></div></div></section>
<section class="page" id="alerts"><div class="grid two"><div class="card"><div class="card-head"><h3>Current Alerts</h3><span class="status" id="alertCount">0</span></div><div id="alertList"></div></div><div class="card"><div class="card-head"><h3>Health Score</h3><span class="muted">Rule-based signal score</span></div><div class="metric"><span id="healthScore">N/A</span><small> / 100</small></div><div class="bar" id="healthBar"><span></span></div><div class="muted" id="healthDescription" style="margin-top:12px">Score is a simple operational signal, not a full diagnostic or security rating.</div><hr style="border-color:var(--line);margin:20px 0"><h3>Alert thresholds</h3><p class="muted">CPU &gt;= 90%, RAM &gt;= 90%, any fixed volume &gt;= 90% used, and any monitored service reporting Stopped. Service alerts are informational because some services may be disabled by design.</p></div></div></section>
<section class="page" id="maintenance"><div class="notice warn"><strong>Maintenance Control Center</strong><br>Actions are limited and require a confirmation prompt. Diagnostics can take time. Run elevated for best results. No automatic service disabling, registry hardening, process killing, or bulk file deletion is offered.</div><div class="grid two">
<div class="card"><div class="card-head"><h3>Quick, low-risk actions</h3><span class="status">Safe tools</span></div><p class="muted">These actions are useful for basic troubleshooting. They do not promise a performance increase.</p><div class="actions"><button class="btn safe" data-action="flush-dns">Flush DNS cache</button><button class="btn" data-action="open-temp">Open user TEMP folder</button><button class="btn" data-action="network-report">Create network report</button></div></div>
<div class="card"><div class="card-head"><h3>Windows integrity checks</h3><span class="status warn">Can take minutes</span></div><p class="muted">Read/verify-only scans. They do not intentionally repair files. Keep the console open while a scan runs.</p><div class="actions"><button class="btn" data-action="sfc-verify">SFC verify-only</button><button class="btn" data-action="dism-scan">DISM ScanHealth</button></div></div>
<div class="card"><div class="card-head"><h3>Action output</h3><span class="muted">Latest response</span></div><div class="alert" id="actionOutput">No maintenance action has run this session.</div></div>
<div class="card"><div class="card-head"><h3>Recommended operational practice</h3></div><ul class="muted"><li>Capture a baseline before changing configuration.</li><li>Check Event Viewer and Reliability Monitor for recurring faults.</li><li>Use approved change control on production servers.</li><li>Back up data and verify recovery before remediation.</li><li>Do not disable services based on a dashboard alert alone.</li></ul></div></div></section>
<section class="page" id="about"><div class="grid two"><div class="card"><h3>About this dashboard</h3><p class="muted">SYSTEM Health Center V5 is a self-contained Windows PowerShell and HTML dashboard. The UI, charts, navigation, data API, and actions run locally without external scripts, fonts, or internet access.</p><div class="info-grid"><div class="info"><label>Runtime</label><strong id="runtimeInfo">Windows PowerShell 5.1+</strong></div><div class="info"><label>Refresh</label><strong>3 seconds</strong></div><div class="info"><label>Data storage</label><strong>Live snapshot in memory</strong></div><div class="info"><label>Log file</label><strong id="logPath"></strong></div></div></div><div class="card"><h3>Local or server use</h3><p class="muted">The listener is restricted to loopback. For LAN viewing, publish it through the approved IIS HTTPS site and keep port 8765 inaccessible to clients.</p><div class="notice warn">The PowerShell listener uses HTTP and is not safe to expose directly. The dashboard password is encrypted for its Windows service identity; replace weak passwords with a unique, long passphrase.</div><p class="muted">Supported target: Windows 10/11 and Windows Server with Windows PowerShell 5.1 or PowerShell 7 on Windows. Features vary by OS version, role, permissions, and drivers.</p></div></div></section>
<div class="footer"><span>SYSTEM Health Center V5  |  local monitoring only</span><span id="footerHost">Waiting for host data</span></div></main></div>
<script>
const pages={overview:'System Overview',performance:'Performance Monitor',storage:'Storage & Disk Health',services:'Windows Services',processes:'Process Monitor',system:'System Information',alerts:'Alerts & Health',maintenance:'Maintenance Control Center',about:'About & Access'};
let snap=null, cpuHistory=[], ramHistory=[], busy=false;
document.querySelectorAll('.nav').forEach(b=>b.addEventListener('click',()=>showPage(b.dataset.page)));
document.querySelectorAll('[data-go]').forEach(b=>b.addEventListener('click',()=>showPage(b.dataset.go)));
function showPage(id){document.querySelectorAll('.page').forEach(p=>p.classList.toggle('active',p.id===id));document.querySelectorAll('.nav').forEach(n=>{let active=n.dataset.page===id;n.classList.toggle('active',active);if(active)n.setAttribute('aria-current','page');else n.removeAttribute('aria-current');});document.getElementById('pageTitle').textContent=pages[id]||id;}
function setConnectionState(label,failed){document.getElementById('liveLabel').textContent=label;document.getElementById('liveStatus').classList.toggle('is-error',failed);}
document.getElementById('refreshBtn').addEventListener('click',refresh);
document.getElementById('logoutBtn').addEventListener('click',async()=>{try{await fetch('/api/logout',{method:'POST'});}finally{window.location.replace('/');}});
function esc(v){return String(v??'N/A').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));}
function table(headers,rows){if(!rows||!rows.length)return '<div class="empty">No data available on this system</div>';return '<div style="overflow:auto"><table><thead><tr>'+headers.map(h=>'<th>'+h+'</th>').join('')+'</tr></thead><tbody>'+rows.map(r=>'<tr>'+r.map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('')+'</tbody></table></div>';}
function statusBadge(s){let t=String(s||'Unknown'),cl=t.toLowerCase()==='running'||t.toLowerCase()==='healthy'?'':t.toLowerCase()==='stopped'?'warn':'warn';return '<span class="status '+cl+'">'+esc(t)+'</span>';}
function setBar(id,v){let n=document.querySelector('#'+id+' span');n.style.width=Math.max(0,Math.min(100,Number(v)||0))+'%';document.getElementById(id).classList.toggle('warn',Number(v)>=85);}
function info(items){return items.map(x=>'<div class="info"><label>'+esc(x[0])+'</label><strong>'+esc(x[1])+'</strong></div>').join('');}
function alertsFor(s){let a=[];if(s.CPUPercent!=null&&s.CPUPercent>=90)a.push({type:'bad',text:'High CPU utilization: '+s.CPUPercent+'%'});if(s.MemoryPercent!=null&&s.MemoryPercent>=90)a.push({type:'bad',text:'High memory pressure: '+s.MemoryPercent+'%'});(s.Disks||[]).forEach(d=>{if(d.UsedPct>=90)a.push({type:'bad',text:d.Name+' volume is '+d.UsedPct+'% full ('+d.FreeGB+' GB free)'});else if(d.UsedPct>=80)a.push({type:'warn',text:d.Name+' volume is nearing capacity: '+d.UsedPct+'% used'});});(s.Services||[]).forEach(x=>{if(String(x.Status)==='Stopped')a.push({type:'warn',text:'Monitored service stopped: '+x.Name+' (may be intentional)'});});if(!a.length)a.push({type:'good',text:'No configured threshold alerts in this snapshot.'});return a;}
function renderAlerts(s){let a=alertsFor(s);document.getElementById('alertList').innerHTML=a.map(x=>'<div class="alert '+x.type+'">'+esc(x.text)+'</div>').join('');document.getElementById('overviewAlerts').innerHTML=a.slice(0,4).map(x=>'<div class="alert '+x.type+'">'+esc(x.text)+'</div>').join('');document.getElementById('alertCount').textContent=a.length;let score=100-a.reduce((n,x)=>n+(x.type==='bad'?20:x.type==='warn'?7:0),0);score=Math.max(0,score);document.getElementById('healthScore').textContent=score;document.getElementById('overviewHealthScore').textContent=score;document.getElementById('healthRing').style.setProperty('--score',score+'%');document.getElementById('healthRing').setAttribute('aria-label','System health score '+score+' out of 100');document.getElementById('overviewHealthLabel').textContent=score>=85?'Healthy system signals':score>=60?'Some items need attention':'Critical signals detected';setBar('healthBar',score);document.getElementById('healthBadge').textContent=score>=85?'Good':score>=60?'Attention':'Critical';document.getElementById('healthBadge').className='status'+(score>=85?'':score>=60?' warn':' bad');document.getElementById('healthDescription').textContent='Rule-based score: '+score+'/100. Alerts are operational hints, not a security assessment.';}
function drawChart(id){let c=document.getElementById(id),ctx=c.getContext('2d'),dpr=window.devicePixelRatio||1,w=c.clientWidth,h=c.clientHeight;c.width=w*dpr;c.height=h*dpr;ctx.scale(dpr,dpr);ctx.clearRect(0,0,w,h);ctx.strokeStyle='#263550';ctx.lineWidth=1;for(let i=0;i<=4;i++){let y=10+(h-25)*i/4;ctx.beginPath();ctx.moveTo(0,y);ctx.lineTo(w,y);ctx.stroke();ctx.fillStyle='#7184a3';ctx.font='10px Segoe UI';ctx.fillText(100-i*25+'%',4,y-3);}function line(arr,color){if(arr.length<2)return;ctx.beginPath();ctx.strokeStyle=color;ctx.lineWidth=2;arr.forEach((v,i)=>{let x=8+(w-16)*i/(arr.length-1),y=10+(h-25)*(1-Math.max(0,Math.min(100,v))/100);i?ctx.lineTo(x,y):ctx.moveTo(x,y);});ctx.stroke();}line(cpuHistory,'#66a8ff');line(ramHistory,'#45d6a0');}
function render(s){snap=s;let cpu=s.CPUPercent??0,ram=s.MemoryPercent??0;cpuHistory.push(cpu);ramHistory.push(ram);if(cpuHistory.length>60)cpuHistory.shift();if(ramHistory.length>60)ramHistory.shift();document.getElementById('machineSub').textContent=s.Computer+'  |  '+s.MachineRole+'  |  '+s.OS;setConnectionState('Live',false);document.getElementById('lastUpdate').textContent='Updated '+new Date(s.Timestamp).toLocaleTimeString();document.getElementById('banner').textContent=(s.Admin?'Administrator context':'Standard user context')+'  |  '+s.Computer+'  |  Monitoring only; no automatic configuration changes.';document.getElementById('overviewSummary').innerHTML=info([['Computer',s.Computer],['Operating system',s.OS],['Machine role',s.MachineRole],['Administrator',s.Admin?'Yes':'No']]);document.getElementById('cpuMetric').textContent=s.CPUPercent??'N/A';document.getElementById('ramMetric').textContent=s.MemoryPercent??'N/A';document.getElementById('cpuName').textContent=(s.LogicalProcessors||'?')+' logical processors';document.getElementById('ramDetail').textContent=s.UsedRAMGB+' GB used / '+s.TotalRAMGB+' GB total  |  '+s.FreeRAMGB+' GB free';setBar('cpuBar',cpu);setBar('ramBar',ram);document.getElementById('diskMetric').textContent=(s.Disks||[]).length;let maxDisk=Math.max(0,...(s.Disks||[]).map(d=>d.UsedPct));document.getElementById('diskDetail').textContent=maxDisk+'% max used  |  '+(s.Disks||[]).length+' fixed volumes';setBar('diskBar',maxDisk);document.getElementById('uptimeMetric').textContent=s.Uptime;document.getElementById('cpuState').textContent=cpu>=90?'High':'Live';document.getElementById('ramState').textContent=ram>=90?'High':'Live';document.getElementById('diskState').textContent=maxDisk>=90?'Low space':'OK';
document.getElementById('perfInfo').innerHTML=info([['CPU',s.CPU],['Logical processors',s.LogicalProcessors],['CPU utilization',s.CPUPercent+'%'],['RAM total',s.TotalRAMGB+' GB'],['RAM in use',s.UsedRAMGB+' GB'],['RAM free',s.FreeRAMGB+' GB'],['Uptime',s.Uptime],['Sample time',new Date(s.Timestamp).toLocaleString()]]);
document.getElementById('systemInfo').innerHTML=info([['Computer',s.Computer],['OS',s.OS],['Version',s.Version],['Build',s.Build],['Architecture',s.Architecture],['Machine role',s.MachineRole],['Domain / workgroup',s.Domain],['Current user',s.User]]);
document.getElementById('hardwareInfo').innerHTML=info([['Manufacturer',s.Manufacturer],['Model',s.Model],['Processor',s.CPU],['Logical processors',s.LogicalProcessors],['Administrator',s.Admin?'Yes':'No'],['PowerShell',navigator.userAgent],['Local dashboard','Offline / self-contained'],['Last snapshot',new Date(s.Timestamp).toLocaleString()]]);
let services=(s.Services||[]).map(x=>[esc(x.Name),esc(x.DisplayName),statusBadge(x.Status),esc(x.StartType||'N/A')]);document.getElementById('serviceTable').innerHTML=table(['Name','Service','Status','Start type'],services);document.getElementById('servicePreview').innerHTML=table(['Service','Status'],(s.Services||[]).slice(0,6).map(x=>[esc(x.Name),statusBadge(x.Status)]));
let proc=(s.Processes||[]).map(x=>[esc(x.Name),esc(x.PID),esc(x.MemoryMB)+' MB',esc(x.CPUSeconds)+' sec']);document.getElementById('processTable').innerHTML=table(['Process','PID','Working set','CPU time'],proc);document.getElementById('processPreview').innerHTML=table(['Process','Memory'],(s.Processes||[]).slice(0,5).map(x=>[esc(x.Name),esc(x.MemoryMB)+' MB']));
document.getElementById('diskTable').innerHTML=table(['Drive','Volume','File system','Capacity','Free','Used'],(s.Disks||[]).map(d=>[esc(d.Name),esc(d.Label),esc(d.FileSystem),esc(d.SizeGB)+' GB',esc(d.FreeGB)+' GB',statusBadge(d.UsedPct+'% used')]));document.getElementById('physicalTable').innerHTML=table(['Disk','Type','Health','Operational status','Capacity'],(s.PhysicalDisks||[]).map(d=>[esc(d.Name),esc(d.Type),statusBadge(d.Health),esc(d.Status),esc(d.SizeGB)+' GB']));let disks=s.Disks||[];document.getElementById('overviewStorage').innerHTML=disks.length?disks.slice(0,4).map(d=>'<div class="disk-row"><div class="disk-row-head"><strong>'+esc(d.Name)+' - '+esc(d.Label||'Local volume')+'</strong><span>'+esc(d.UsedPct)+'% used</span></div><div class="usage-track'+(Number(d.UsedPct)>=85?' warn':'')+'"><span style="width:'+Math.max(0,Math.min(100,Number(d.UsedPct)||0))+'%"></span></div><div class="muted" style="font-size:10px;margin-top:5px">'+esc(d.FreeGB)+' GB free of '+esc(d.SizeGB)+' GB</div></div>').join(''):'<div class="empty">No fixed volumes found</div>';
renderAlerts(s);drawChart('overviewChart');drawChart('perfChart');document.getElementById('footerHost').textContent=s.Computer+'  |  '+s.OS+'  |  '+s.Version;document.getElementById('logPath').textContent='ProgramData\\SYSTEMHealthDashboard\\V5.log';}
async function refresh(){try{let r=await fetch('/api/snapshot',{cache:'no-store'});if(r.status===401){window.location.replace('/');return;}if(!r.ok)throw Error('HTTP '+r.status);render(await r.json());}catch(e){setConnectionState('Disconnected',true);document.getElementById('banner').textContent='Dashboard connection error: '+e.message;}}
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
Write-Log "Dashboard started at $url"
Write-Host ''
Write-Host ' SYSTEM HEALTH CENTER V5 ' -ForegroundColor Cyan
Write-Host " URL: $url" -ForegroundColor Green
Write-Host " Log: $script:LogPath"
Write-Host ' Keep this PowerShell window open. Press Ctrl+C to stop.'
Write-Host ''
if (-not $NoBrowser) {
    try { Start-Process $url } catch { Write-Host "Open this URL manually: $url" -ForegroundColor Yellow }
}
try {
    while ($listener.IsListening) {
        $context = $listener.GetContext()
        try {
            $path = $context.Request.Url.AbsolutePath
            if ($path -eq '/api/login') {
                if ($context.Request.HttpMethod -ne 'POST') { Send-Response $context 405 'application/json; charset=utf-8' '{"Ok":false,"Message":"POST required"}'; continue }
                if ([DateTime]::UtcNow -lt $script:LoginBlockedUntil) {
                    $context.Response.Headers['Retry-After'] = [string][math]::Ceiling(($script:LoginBlockedUntil-[DateTime]::UtcNow).TotalSeconds)
                    Send-Response $context 429 'application/json; charset=utf-8' '{"Ok":false,"Message":"Too many sign-in attempts. Try again later."}'
                    continue
                }
                if ($context.Request.ContentLength64 -lt 0 -or $context.Request.ContentLength64 -gt 8192) { Send-Response $context 413 'application/json; charset=utf-8' '{"Ok":false,"Message":"Sign-in request is too large."}'; continue }
                $loginBody = Read-RequestBody $context.Request
                if ($loginBody.Length -gt 8192) { Send-Response $context 413 'application/json; charset=utf-8' '{"Ok":false,"Message":"Sign-in request is too large."}'; continue }
                try { $loginRequest = $loginBody | ConvertFrom-Json -ErrorAction Stop }
                catch { Send-Response $context 400 'application/json; charset=utf-8' '{"Ok":false,"Message":"Invalid sign-in request."}'; continue }
                $userValid = [string]::Equals([string]$loginRequest.username,$script:LoginUsername,[StringComparison]::Ordinal)
                $passwordValid = Test-FixedTimeString $script:LoginPassword ([string]$loginRequest.password)
                if (-not ($userValid -and $passwordValid)) {
                    $script:LoginFailureCount++
                    if ($script:LoginFailureCount -ge 5) {
                        $script:LoginFailureCount = 0
                        $script:LoginBlockedUntil = [DateTime]::UtcNow.AddMinutes(5)
                    }
                        Write-Log 'Rejected dashboard sign-in attempt.'
                    Send-Response $context 401 'application/json; charset=utf-8' '{"Ok":false,"Message":"Sign-in failed. Check your username and password."}'
                    continue
                }
                $script:LoginFailureCount = 0
                $script:LoginBlockedUntil = [DateTime]::MinValue
                $sessionToken = New-SessionToken
                $script:Sessions[$sessionToken] = [DateTime]::UtcNow.AddHours(8)
                Set-SessionCookie $context $sessionToken 28800
                Send-Response $context 200 'application/json; charset=utf-8' '{"Ok":true}'
                continue
            }
            $authenticated = Test-Session $context
            if ($path -eq '/api/logout') {
                if ($context.Request.HttpMethod -ne 'POST') { Send-Response $context 405 'application/json; charset=utf-8' '{"Ok":false,"Message":"POST required"}'; continue }
                if (-not $authenticated) { Send-Unauthorized $context; continue }
                $sessionCookie = $context.Request.Cookies['SYSTEMHealthSession']
                if ($sessionCookie) { $script:Sessions.Remove($sessionCookie.Value) }
                Set-SessionCookie $context '' 0
                Send-Response $context 200 'application/json; charset=utf-8' '{"Ok":true}'
                continue
            }
            switch ($path) {
                '/' {
                    if ($authenticated) { Send-Response $context 200 'text/html; charset=utf-8' $html }
                    else { Send-Response $context 200 'text/html; charset=utf-8' $loginHtml }
                }
                '/api/snapshot' {
                    if (-not $authenticated) { Send-Unauthorized $context; continue }
                    if ($context.Request.HttpMethod -ne 'GET') { Send-Response $context 405 'application/json; charset=utf-8' '{"Ok":false,"Message":"GET required"}'; continue }
                    $json = Get-SystemSnapshot | ConvertTo-Json -Depth 6 -Compress
                    Send-Response $context 200 'application/json; charset=utf-8' $json
                }
                '/api/action' {
                    if (-not $authenticated) { Send-Unauthorized $context; continue }
                    if ($context.Request.HttpMethod -ne 'POST') { Send-Response $context 405 'application/json; charset=utf-8' '{"Ok":false,"Message":"POST required"}'; continue }
                    if ($context.Request.ContentLength64 -lt 0 -or $context.Request.ContentLength64 -gt 2048) { Send-Response $context 413 'application/json; charset=utf-8' '{"Ok":false,"Message":"Action request is too large."}'; continue }
                    $body = Read-RequestBody $context.Request
                    if ($body.Length -gt 2048) { Send-Response $context 413 'application/json; charset=utf-8' '{"Ok":false,"Message":"Action request is too large."}'; continue }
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
