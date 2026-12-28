#requires -version 5.1
[CmdletBinding()]
param(
    [string]$OutputPath = (Join-Path $PSScriptRoot 'SYSTEM-Health-Dashboard-Deployment\SYSTEM-Health-Dashboard-Windows-Service-Guide.pptx')
)

$ErrorActionPreference = 'Stop'
$outputDirectory = Split-Path -Parent $OutputPath
if ($outputDirectory -and -not (Test-Path -LiteralPath $outputDirectory)) {
    New-Item -ItemType Directory -Path $outputDirectory -Force | Out-Null
}

function Get-Rgb([int]$Red,[int]$Green,[int]$Blue) {
    return ($Red + ($Green * 256) + ($Blue * 65536))
}

$colors = @{
    Background = Get-Rgb 6 13 25
    Panel = Get-Rgb 12 27 47
    PanelLight = Get-Rgb 17 39 65
    Border = Get-Rgb 34 65 99
    Blue = Get-Rgb 40 158 255
    Cyan = Get-Rgb 72 218 255
    Green = Get-Rgb 69 214 160
    Gold = Get-Rgb 255 198 106
    Red = Get-Rgb 255 113 133
    White = Get-Rgb 232 243 255
    Muted = Get-Rgb 155 177 204
}

function Add-Text($Slide,[string]$Text,[single]$X,[single]$Y,[single]$Width,[single]$Height,[single]$FontSize,[int]$Color,[bool]$Bold=$false,[int]$Alignment=1) {
    $shape = $Slide.Shapes.AddTextbox(1,$X,$Y,$Width,$Height)
    $shape.TextFrame.MarginLeft = 1
    $shape.TextFrame.MarginRight = 1
    $shape.TextFrame.MarginTop = 1
    $shape.TextFrame.MarginBottom = 1
    $shape.TextFrame.WordWrap = -1
    $shape.TextFrame.TextRange.Text = $Text.Replace('`n',[Environment]::NewLine)
    $shape.TextFrame.TextRange.Font.Name = 'Arial'
    $shape.TextFrame.TextRange.Font.Size = $FontSize
    $shape.TextFrame.TextRange.Font.Bold = [int]$Bold
    $shape.TextFrame.TextRange.Font.Color.RGB = $Color
    $shape.TextFrame.TextRange.ParagraphFormat.Alignment = $Alignment
    return $shape
}

function Add-Box($Slide,[single]$X,[single]$Y,[single]$Width,[single]$Height,[int]$Fill,[int]$Border) {
    $shape = $Slide.Shapes.AddShape(5,$X,$Y,$Width,$Height)
    $shape.Fill.Solid()
    $shape.Fill.ForeColor.RGB = $Fill
    $shape.Line.ForeColor.RGB = $Border
    $shape.Line.Weight = 1
    return $shape
}

function Add-Card($Slide,[string]$Title,[string]$Body,[single]$X,[single]$Y,[single]$Width,[single]$Height,[int]$Accent=$colors.Blue,[single]$BodySize=13) {
    Add-Box $Slide $X $Y $Width $Height $colors.Panel $colors.Border | Out-Null
    Add-Text $Slide $Title ($X+16) ($Y+12) ($Width-32) 24 15 $Accent $true | Out-Null
    Add-Text $Slide $Body ($X+16) ($Y+42) ($Width-32) ($Height-50) $BodySize $colors.White | Out-Null
}

function Add-Arrow($Slide,[string]$Label,[single]$X,[single]$Y,[single]$Width=38) {
    Add-Text $Slide $Label $X $Y $Width 30 23 $colors.Cyan $true 2 | Out-Null
}

function New-GuideSlide($Presentation,[string]$Title,[string]$Subtitle) {
    $slide = $Presentation.Slides.Add($Presentation.Slides.Count+1,12)
    $slide.FollowMasterBackground = $false
    $slide.Background.Fill.Solid()
    $slide.Background.Fill.ForeColor.RGB = $colors.Background
    $slide.Shapes.AddShape(1,0,0,960,7).Fill.ForeColor.RGB = $colors.Blue
    Add-Text $slide $Title 42 23 870 34 24 $colors.White $true | Out-Null
    Add-Text $slide $Subtitle 44 61 870 25 11 $colors.Muted | Out-Null
    Add-Text $slide ('SYSTEM HEALTH DASHBOARD  |  SERVICE DEPLOYMENT  |  {0:00}' -f $slide.SlideIndex) 42 515 875 14 8 $colors.Muted | Out-Null
    return $slide
}

$powerPoint = $null
$presentation = $null
try {
    $powerPoint = New-Object -ComObject PowerPoint.Application
    $powerPoint.Visible = -1
    $presentation = $powerPoint.Presentations.Add()
    $presentation.PageSetup.SlideSize = 16

    # Deployment overview
    $s = $presentation.Slides.Add(1,12)
    $s.FollowMasterBackground = $false
    $s.Background.Fill.Solid()
    $s.Background.Fill.ForeColor.RGB = $colors.Background
    $s.Shapes.AddShape(1,0,0,960,9).Fill.ForeColor.RGB = $colors.Blue
    Add-Text $s 'SYSTEM HEALTH DASHBOARD  |  QUICK START' 54 35 850 25 13 $colors.Cyan $true | Out-Null
    Add-Text $s 'Deployment at a glance' 52 76 850 48 30 $colors.White $true | Out-Null
    Add-Text $s 'Follow these four checkpoints before sharing the dashboard with AD users.' 56 132 830 28 15 $colors.Muted | Out-Null
    Add-Card $s '01 / PREPARE' 'Get server and security approval. Choose a dedicated least-privilege service identity, approved NSSM package, and AD viewer group.' 40 184 205 220 $colors.Blue 12
    Add-Arrow $s '>' 245 272 25
    Add-Card $s '02 / INSTALL' 'Stage the script in a protected folder, grant the service account log access, reserve http://127.0.0.1:8765/, then configure the Windows service.' 270 184 205 220 $colors.Cyan 12
    Add-Arrow $s '>' 475 272 25
    Add-Card $s '03 / SECURE' 'Keep the listener on loopback. Publish through IIS over HTTPS with Windows Authentication and authorization for the approved AD group.' 500 184 205 220 $colors.Green 12
    Add-Arrow $s '>' 705 272 25
    Add-Card $s '04 / VERIFY' 'Test service startup, authorized and denied users, remote port isolation, and a 403 response from /api/action for viewer-only access.' 730 184 205 220 $colors.Gold 12
    Add-Text $s 'SECURITY BOUNDARY: IIS authenticates viewers, but the dashboard does not identify them. Any unblocked maintenance action runs as the service account; block /api/action for viewer-only deployments.' 50 425 860 61 12 $colors.Gold $true | Out-Null
    Add-Text $s 'Detailed steps: SYSTEM-Health-Dashboard-Deployment-Runbook.md  |  One monitored host only.' 54 510 850 16 9 $colors.Muted | Out-Null

    # Architecture
    $s = New-GuideSlide $presentation '1. Understand the service path' 'Keep identity checks at the network-facing IIS edge; the PowerShell listener is a local backend.'
    Add-Box $s 38 150 185 145 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'AD USER' 55 170 150 25 16 $colors.Cyan $true 2 | Out-Null
    Add-Text $s 'Browser`nHTTPS site URL`nWindows sign-in' 55 207 150 72 13 $colors.White $false 2 | Out-Null
    Add-Arrow $s '->' 225 205 35
    Add-Box $s 264 150 211 145 $colors.PanelLight $colors.Blue | Out-Null
    Add-Text $s 'IIS GATEWAY' 277 168 185 25 16 $colors.Blue $true 2 | Out-Null
    Add-Text $s 'TLS certificate`nWindows Authentication`nAD group allow-list`nBlock /api/action' 278 204 184 82 12 $colors.White $false 2 | Out-Null
    Add-Arrow $s '->' 477 205 35
    Add-Box $s 516 150 200 145 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'LOCAL SERVICE' 530 168 172 25 15 $colors.Cyan $true 2 | Out-Null
    Add-Text $s 'NSSM wrapper`nPowerShell 5.1`n127.0.0.1:8765`nNo browser window' 531 204 170 82 12 $colors.White $false 2 | Out-Null
    Add-Arrow $s '->' 720 205 35
    Add-Box $s 758 150 165 145 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'WINDOWS' 772 168 137 25 15 $colors.Green $true 2 | Out-Null
    Add-Text $s 'CIM / WMI`nCPU, memory, disks`nProcesses, services' 772 207 137 72 12 $colors.White $false 2 | Out-Null
    Add-Card $s 'IMPORTANT TRUST BOUNDARY' 'This service reports only its own Windows host; it does not collect every AD user computer. The backend does not authorize browser identities, so any unblocked action runs with service-account permissions.' 72 340 816 110 $colors.Gold 14

    # Prerequisites
    $s = New-GuideSlide $presentation '2. Prepare before installation' 'Do not install this on a production jump server until the server and identity teams approve the design.'
    Add-Card $s 'SERVER' 'Windows Server with Windows PowerShell 5.1. Confirm port 8765 is free and the host is approved for monitoring.' 42 118 278 145 $colors.Blue 13
    Add-Card $s 'SERVICE IDENTITY' 'Use a dedicated least-privilege account (or approved gMSA). Grant only Log on as a service and required local read/log permissions; avoid LocalSystem and local admin.' 340 118 278 145 $colors.Cyan 12
    Add-Card $s 'APPROVED WRAPPER' 'Use an organization-approved NSSM build from a trusted source; verify its signature/hash and keep it in a protected folder.' 638 118 278 145 $colors.Green 12
    Add-Card $s 'DASHBOARD FILE' 'Copy SYSTEM-Health-Dashboard-V5-Fixed-Encoding-Navigation.ps1 to a stable, administrator-writable / service-readable folder.' 42 285 278 145 $colors.Cyan 12
    Add-Card $s 'HTTP.SYS ACCESS' 'Reserve http://127.0.0.1:8765/ for the service identity with netsh http add urlacl. Do not grant a broad wildcard reservation.' 340 285 278 145 $colors.Blue 12
    Add-Card $s 'REMOTE AD USERS' 'For browser access, IIS needs HTTPS, Windows Authentication, URL Authorization, URL Rewrite, ARR, and a dedicated AD viewer group.' 638 285 278 145 $colors.Gold 12
    Add-Text $s 'The PowerShell listener uses HTTP. Never publish port 8765 directly to a network or the Internet.' 48 452 870 28 14 $colors.Red $true | Out-Null

    # Prepare folders
    $s = New-GuideSlide $presentation "3. Stage the script and permissions" "Run administrative preparation commands from an elevated PowerShell window; replace the sample account and paths."
    Add-Box $s 42 112 555 335 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'PREPARE INSTALL AND LOG LOCATIONS' 61 127 515 24 14 $colors.Cyan $true | Out-Null
    $prepareCommands = @(
        '$install = "C:\Program Files\SYSTEMHealthDashboard"',
        '$logs = Join-Path $env:ProgramData "SYSTEMHealthDashboard"',
        '$source = "<APPROVED_SOURCE_PATH>\SYSTEM-Health-Dashboard-V5-Fixed-Encoding-Navigation.ps1"',
        'New-Item -ItemType Directory -Force -Path $install,$logs',
        'Copy-Item $source $install'
    )
    Add-Text $s ([string]::Join([Environment]::NewLine,$prepareCommands)) 62 163 512 118 11 $colors.White | Out-Null
    Add-Text $s "Grant the service account Modify only on the log folder; keep the program folder read/execute for the service identity and writable only by administrators." 62 293 510 61 12 $colors.Muted | Out-Null
    Add-Text $s "icacls `$logs /grant `"DOMAIN\<SERVICE_ACCOUNT>:(OI)(CI)M`"" 62 369 512 43 11 $colors.Gold $true | Out-Null
    Add-Card $s "IMAGE GUIDE: FOLDER ROLES" "C:\Program Files\SYSTEMHealthDashboard`n  Script files - administrator write, service read/execute`n`nC:\ProgramData\SYSTEMHealthDashboard`n  V5.log - service account modify, admins full control" 625 124 290 205 $colors.Green 12
    Add-Card $s "ACCOUNT NOTE" "Use the exact wrapper account. If using a gMSA, follow the AD team procedure for host installation and service logon; do not put a service password in this guide or a script." 625 351 290 96 $colors.Gold 12

    # URL ACL and smoke test
    $s = New-GuideSlide $presentation "4. Reserve the local listener and smoke-test" "Create the URL reservation before starting under a non-administrator service identity."
    Add-Card $s '1  RESERVE URL' 'Run elevated; use the exact service identity and exact prefix:' 42 122 270 112 $colors.Blue 13
    Add-Box $s 42 250 270 125 $colors.PanelLight $colors.Border | Out-Null
    Add-Text $s 'netsh http add urlacl url=http://127.0.0.1:8765/ user=DOMAIN\<SERVICE_ACCOUNT> listen=yes' 57 266 240 96 11 $colors.White | Out-Null
    Add-Card $s '2  VERIFY RESERVATION' 'Confirm the URL ACL exists. If it already exists, have the server administrator review its owner before changing it.' 345 122 270 112 $colors.Cyan 13
    Add-Box $s 345 250 270 125 $colors.Panel $colors.Border | Out-Null
    Add-Text $s "netsh http show urlacl url=http://127.0.0.1:8765/" 361 281 240 55 11 $colors.White | Out-Null
    Add-Card $s '3  TEST AS SERVICE IDENTITY' 'Run the same PowerShell command/configuration that the service will use. Open the local URL on the server, confirm a snapshot loads, then stop the foreground test with Ctrl+C.' 648 122 270 112 $colors.Green 13
    Add-Box $s 648 250 270 125 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\SYSTEMHealthDashboard\SYSTEM-Health-Dashboard-V5-Fixed-Encoding-Navigation.ps1" -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser' 662 263 243 105 10 $colors.White | Out-Null
    Add-Text $s 'If 8765 is occupied, resolve the conflict before starting the service. Confirm the listener is exactly 127.0.0.1:8765 before configuring IIS.' 52 417 850 46 13 $colors.Gold $true | Out-Null

    # NSSM install/configure
    $s = New-GuideSlide $presentation "5. Install and configure the service wrapper" "Run from an elevated PowerShell prompt. Example assumes the approved 64-bit NSSM executable is already staged."
    Add-Box $s 42 112 875 328 $colors.Panel $colors.Border | Out-Null
    $serviceCommands = @(
        '$nssm = "<APPROVED_NSSM_PATH>\nssm.exe"',
        '$service = "SYSTEMHealthDashboard"',
        '$ps = "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe"',
        '$script = "C:\Program Files\SYSTEMHealthDashboard\SYSTEM-Health-Dashboard-V5-Fixed-Encoding-Navigation.ps1"',
        '& $nssm install $service $ps',
        '& $nssm set $service AppDirectory "C:\Program Files\SYSTEMHealthDashboard"',
        '& $nssm set $service AppParameters ("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"{0}`" -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser" -f $script)',
        '& $nssm set $service AppExit Default Restart',
        '& $nssm set $service AppRestartDelay 5000',
        '& $nssm set $service Start SERVICE_AUTO_START'
    )
    Add-Text $s ([string]::Join([Environment]::NewLine,$serviceCommands)) 60 128 838 254 11 $colors.White | Out-Null
    Add-Text $s 'Do not run install twice: check for an existing SYSTEMHealthDashboard service first. NSSM is third-party software - use only the build approved by your organization.' 54 455 850 35 12 $colors.Gold $true | Out-Null

    # Service account UI
    $s = New-GuideSlide $presentation '6. Set the service identity and start it' 'The service should start at boot without opening a desktop browser or requiring a user to sign in.'
    Add-Box $s 48 119 430 316 $colors.PanelLight $colors.Border | Out-Null
    Add-Text $s 'SERVICES  >  SYSTEMHealthDashboard  >  PROPERTIES' 67 135 390 25 13 $colors.Cyan $true | Out-Null
    Add-Box $s 72 177 382 209 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'General     Log On     Recovery' 89 190 342 24 12 $colors.Muted $true | Out-Null
    Add-Text $s 'Log on as:' 90 232 118 22 12 $colors.White $true | Out-Null
    Add-Box $s 211 225 217 31 $colors.Background $colors.Blue | Out-Null
    Add-Text $s 'This account: DOMAIN\<SERVICE_ACCOUNT>' 218 232 205 18 10 $colors.White | Out-Null
    Add-Text $s 'Use approved account / gMSA setup. Do not store passwords in this deck.' 91 274 331 46 11 $colors.Gold | Out-Null
    Add-Box $s 307 337 61 28 $colors.PanelLight $colors.Border | Out-Null
    Add-Text $s 'Apply' 309 344 56 16 10 $colors.White $false 2 | Out-Null
    Add-Card $s 'START AND CHECK' 'Start-Service SYSTEMHealthDashboard`nGet-Service SYSTEMHealthDashboard`nnssm status SYSTEMHealthDashboard`n`nOpen http://127.0.0.1:8765/ on the server and confirm fresh data appears.' 514 128 400 160 $colors.Green 13
    Add-Card $s 'RESTART BEHAVIOR' 'Configure Recovery in Services (or NSSM exit policy) according to server standards. A wrapper restart is for process failures, not a substitute for monitoring logs and service health.' 514 312 400 123 $colors.Blue 12
    Add-Text $s 'If the service cannot start, check service logon rights, URL ACL ownership, folder permissions, port usage, and V5.log.' 55 460 855 28 13 $colors.Gold $true | Out-Null

    # IIS route
    $s = New-GuideSlide $presentation '7. Publish to AD users through IIS only' 'Use IIS as the HTTPS / Windows Authentication gate. The PowerShell listener remains bound to loopback.'
    Add-Box $s 40 139 190 138 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'BROWSER' 53 157 164 24 15 $colors.Cyan $true 2 | Out-Null
    Add-Text $s 'https://<DASHBOARD_FQDN>`nApproved AD user' 53 196 164 52 12 $colors.White $false 2 | Out-Null
    Add-Arrow $s '-> HTTPS 443' 230 190 96
    Add-Box $s 337 139 275 138 $colors.PanelLight $colors.Blue | Out-Null
    Add-Text $s 'IIS AUTHENTICATION' 350 157 249 24 15 $colors.Blue $true 2 | Out-Null
    Add-Text $s 'Windows Authentication ON`nAnonymous Authentication OFF`nAllow approved AD group`nURL Rewrite + ARR proxy' 351 194 248 77 11 $colors.White $false 2 | Out-Null
    Add-Arrow $s '-> localhost' 612 190 105
    Add-Box $s 729 139 190 138 $colors.Panel $colors.Border | Out-Null
    Add-Text $s 'SERVICE' 742 157 164 24 15 $colors.Green $true 2 | Out-Null
    Add-Text $s 'http://127.0.0.1:8765`nNo inbound firewall rule' 742 196 164 52 12 $colors.White $false 2 | Out-Null
    Add-Card $s 'VIEWER-ONLY SECURITY CONTROL' 'Add an IIS Rewrite deny rule for ^api/action/?$ before the reverse-proxy rule and confirm POST to /api/action returns 403. Hiding the UI button is not a security control.' 74 320 812 108 $colors.Red 14
    Add-Text $s 'IIS controls who can reach the site, but this script does not identify browser users to its backend. All backend work runs as the service account.' 82 451 800 34 12 $colors.Gold $true | Out-Null

    # Verify
    $s = New-GuideSlide $presentation '8. Verify access, behavior, and boundaries' 'Test from the server and from a separate workstation before sharing the URL.'
    Add-Card $s 'LOCAL SERVICE' '[ ] Service status is Running`n[ ] http://127.0.0.1:8765/ loads locally`n[ ] /api/snapshot returns JSON`n[ ] V5.log updates in ProgramData`n[ ] Service starts after a planned reboot' 43 123 416 185 $colors.Green 13
    Add-Card $s 'AUTHORIZED AD USER' '[ ] HTTPS certificate is trusted`n[ ] Approved group member can sign in`n[ ] Dashboard refreshes and shows expected host`n[ ] Viewer account cannot reach maintenance action (403)' 501 123 416 185 $colors.Blue 13
    Add-Card $s 'UNAUTHORIZED / NETWORK' '[ ] User outside group is denied`n[ ] Port 8765 cannot be reached remotely`n[ ] IIS is the only network entry point`n[ ] Firewall scope matches server policy' 43 332 416 130 $colors.Cyan 13
    Add-Card $s 'SAFE OPERATIONS' '[ ] Do not run as LocalSystem or an administrator without an approved need`n[ ] Review logs and access with the server owner`n[ ] Change control before upgrades / rollback' 501 332 416 130 $colors.Gold 12

    # Operate/troubleshoot
    $s = New-GuideSlide $presentation '9. Operate and troubleshoot' 'Use Services or the approved wrapper commands; collect the application log before changing configuration.'
    Add-Card $s 'SERVICE CONTROL' 'Restart-Service SYSTEMHealthDashboard`nStop-Service SYSTEMHealthDashboard`nStart-Service SYSTEMHealthDashboard`nGet-Service SYSTEMHealthDashboard`n`nUse elevated PowerShell only for administration.' 43 123 416 166 $colors.Blue 13
    Add-Card $s 'LOG REVIEW' 'Get-Content "$env:ProgramData\SYSTEMHealthDashboard\V5.log" -Tail 40`n`nLog folder: C:\ProgramData\SYSTEMHealthDashboard`nCheck Windows Event Viewer for service-wrapper or Service Control Manager errors.' 501 123 416 166 $colors.Cyan 12
    Add-Card $s 'LISTENER DOES NOT START' 'Check port 8765 and existing URL ACLs. Resolve the conflict and restart; do not continue until the listener is exactly 127.0.0.1:8765.' 43 315 416 131 $colors.Gold 12
    Add-Card $s 'IIS PAGE FAILS' 'Check IIS auth / authorization, rewrite rule order, ARR proxy enablement, TLS binding, and that the backend service is Running on 127.0.0.1:8765.' 501 315 416 131 $colors.Red 12

    # Rollback
    $s = New-GuideSlide $presentation '10. Roll back safely' 'Remove viewer access first; preserve shared IIS, AD, certificate, firewall, and service-account resources.'
    Add-Card $s '1 / DISABLE DASHBOARD PUBLICATION' 'Remove only the dashboard-specific route or HTTPS binding. On a shared IIS site, preserve unrelated applications and rules; stop the site only when it is dedicated to this dashboard.' 43 123 416 145 $colors.Red 12
    Add-Card $s '2 / STOP THE BACKEND' 'Stop-Service -Name SYSTEMHealthDashboard`nConfirm the service is Stopped before removing it or its URL reservation.' 501 123 416 145 $colors.Blue 13
    Add-Card $s '3 / REMOVE ONLY APPROVED ITEMS' 'Use the approved NSSM remove command only if uninstall is approved. Delete the URL ACL only after the IIS/HTTP owner confirms it belongs to this deployment and is unused.' 43 290 416 145 $colors.Gold 12
    Add-Card $s '4 / PRESERVE AND VERIFY' 'Retain V5.log and change evidence per policy. Confirm the dashboard URL is unavailable, the service is stopped/removed as approved, and no shared IIS, AD, certificate, or firewall configuration was removed.' 501 290 416 145 $colors.Green 12
    Add-Text $s 'Do not delete shared resources or use broad recursive cleanup commands. Follow the runbook rollback procedure and record the final state.' 50 458 860 42 12 $colors.Gold $true | Out-Null

    # Final checklist and references
    $s = New-GuideSlide $presentation '11. Deployment hand-off checklist' 'Document the service owner, account, approved wrapper version, IIS URL, and rollback steps in your change record.'
    Add-Card $s 'DONE WHEN' '[ ] Service starts automatically and survives sign-out`n[ ] Listener is only 127.0.0.1:8765`n[ ] IIS HTTPS + Windows Authentication + AD group tested`n[ ] Maintenance endpoint denied for viewer-only use`n[ ] Port 8765 is not exposed to the network`n[ ] Operations owner and rollback are recorded' 45 122 535 250 $colors.Green 13
    Add-Card $s 'REFERENCES' 'Detailed procedure:`nSYSTEM-Health-Dashboard-Deployment-Runbook.md`n`nMicrosoft: netsh HTTP / URL ACL`nlearn.microsoft.com/windows-server/administration/windows-commands/netsh-http`n`nMicrosoft: Log on as a service`nlearn.microsoft.com/windows/security/threat-protection/security-policy-settings/log-on-as-a-service`n`nNSSM commands: nssm.cc/commands' 613 122 302 250 $colors.Blue 10
    Add-Text $s 'Deployment is an internal IT change. Validate the account, firewall, TLS, IIS rules, and wrapper package with your server/security teams.' 57 409 850 48 14 $colors.Gold $true | Out-Null

    $presentation.SaveAs($OutputPath,24)
    Write-Output "Saved PowerPoint guide: $OutputPath"
}
finally {
    if ($null -ne $presentation) {
        try { $presentation.Close() } catch {}
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($presentation)
    }
    if ($null -ne $powerPoint) {
        try { $powerPoint.Quit() } catch {}
        [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($powerPoint)
    }
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
}