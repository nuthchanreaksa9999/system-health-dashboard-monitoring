# SYSTEM Health Dashboard Deployment Runbook

Operator procedure for installing the dashboard as a Windows service and making it available to an approved Active Directory viewer group through IIS. The project-root guide generator creates the matching quick-start presentation in this folder.

> **Scope:** This deployment monitors the single Windows host where the dashboard service runs. It does not collect health information from every AD user's computer or from a server fleet.
>
> **Security boundary:** Keep the PowerShell listener on `127.0.0.1:8765`. Users connect only to the HTTPS IIS site with Windows Authentication and AD group authorization, then sign in to the dashboard as `OperatorMonitor`. The shared dashboard password is encrypted with machine DPAPI and ACL-restricted; use a unique, long passphrase, not a common or reused password. For viewer-only access, IIS must deny `/api/action`; hiding the page's maintenance controls is not sufficient. The backend does not receive each viewer's AD identity, and any action that reaches it runs as the service identity.
>
> **Isolation:** This deployment package is separate from the dashboard runtime. The active `SYSTEM-Health-Dashboard-V5.ps1` in the project root is the source to stage on the approved server; this runbook does not require editing it. Older `PC-`-named scripts and the legacy PC-branded deck are not deployment targets.

## Deployment record and placeholders

Replace every angle-bracket placeholder with an approved value before running commands. Do not put service-account passwords, tokens, or private keys in this document or in a shared change record.

| Input | Approved value |
| --- | --- |
| Windows Server name / FQDN | `<SERVER_HOSTNAME>` / `<SERVER_FQDN>` |
| Deployment owner and change ticket | `<OWNER>` / `<CHANGE_TICKET>` |
| Domain NetBIOS name | `<DOMAIN>` |
| Dedicated service identity | `<DOMAIN>\<SERVICE_ACCOUNT>` (or approved gMSA) |
| AD viewer security group | `<DOMAIN>\<DASHBOARD_VIEWER_GROUP>` |
| Dashboard application username | `OperatorMonitor` (shared application sign-in; IIS still authenticates individual AD users) |
| Protected dashboard credential | `%ProgramData%\SYSTEMHealthDashboard\Credentials\login-password.dpapi` (do not copy or store the plaintext password) |
| Dashboard source path approved by change control | `<APPROVED_SOURCE_PATH>\SYSTEM-Health-Dashboard-V5.ps1` |
| Approved NSSM executable | `<APPROVED_NSSM_PATH>\nssm.exe` |
| Public IIS DNS name | `<DASHBOARD_FQDN>` |
| HTTPS certificate | `<CERTIFICATE_THUMBPRINT>` / `<CERTIFICATE_OWNER>` |
| Approved client network ranges | `<APPROVED_CLIENT_SUBNETS>` |
| IIS site physical path | `<IIS_SITE_PATH>` |

Record approvals, implementation date, validation evidence, and rollback owner in the organization's change system, not in an unprotected local note.

## Intended architecture

```text
Approved AD viewer browser
        | HTTPS + Windows Authentication (443)
        v
IIS: TLS, AD allow-list, URL Rewrite + ARR
        | HTTP over loopback only
        +---- deny /api/action with 403 (viewer-only)
        v
SYSTEMHealthDashboard service -> 127.0.0.1:8765 -> local host metrics
```

IIS is the only network-facing entry point. The IIS backend target is fixed at `http://127.0.0.1:8765/`; do not open port `8765` in a network firewall. The dashboard logs to `%ProgramData%\SYSTEMHealthDashboard\V5.log` (normally `C:\ProgramData\SYSTEMHealthDashboard\V5.log`).

## Phase 1 — Preflight and approvals

### Required approvals and inputs

- [ ] Server owner approves `<SERVER_FQDN>` as the monitored host and confirms the maintenance window and change ticket.
- [ ] Security/IIS owners approve the HTTPS publication design, Windows Authentication, URL Authorization, reverse proxy, and the viewer-only denial of `/api/action`.
- [ ] AD owner creates or confirms `<DOMAIN>\<DASHBOARD_VIEWER_GROUP>` and supplies approved group membership; do not use a broad group unless policy explicitly authorizes it.
- [ ] Server/identity owner provisions `<DOMAIN>\<SERVICE_ACCOUNT>` or an approved gMSA, grants only the required logon and local file permissions, and defines credential handling outside this runbook.
- [ ] Software owner approves the NSSM package and verifies its provenance and integrity under organizational policy.
- [ ] DNS and certificate owners approve `<DASHBOARD_FQDN>`, certificate deployment, and renewal ownership.
- [ ] Network owner approves client-to-IIS HTTPS access and confirms that backend port `8765` is not reachable remotely.
- [ ] Confirm IIS features/modules are available: Windows Authentication, URL Authorization, URL Rewrite, and Application Request Routing (ARR); confirm who can enable ARR proxying and unlock/configure IIS sections.
- [ ] Confirm a maintenance window, a test account in the viewer group, a test account outside it, a local operator, and a rollback owner are available.

### Host and source checks

1. Confirm the target is Windows Server with Windows PowerShell 5.1 and approved access to install/configure the service and IIS.
2. Verify the approved source file is exactly `SYSTEM-Health-Dashboard-V5.ps1`; do not substitute `PC-Health-Dashboard-V4.ps1`, `PC-Health-Dashboard-V5.ps1`, or a legacy guide.
3. Confirm the source is reviewed and staged through the approved software/change process. Record its approved path and, if required by policy, its hash/signature validation in the change record.
4. Verify TCP port `8765` is available on the target before service installation. Resolve an existing listener with its owner; do not stop another service without approval.
5. Confirm the AD group, service identity, IIS hostname, certificate, network scope, and approved NSSM path are all known. Stop here if any required value or owner is missing.

Example read-only port check on the target:

```powershell
Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue
```

**Expected result:** No listener is returned for port `8765`. If a listener exists, identify it with the server owner and resolve the conflict before proceeding. The dashboard can try a following port when `8765` is occupied, which would not match the fixed IIS proxy target.

### Preflight go/no-go

Proceed only when the approvals and placeholders above are recorded, the target host and source are verified, port `8765` is free, and service/IIS owners are available to validate and roll back. Expected outcome is a documented change with named owners and no changes yet made to a production host.

**If preflight fails:** Do not install or expose the listener. Route missing AD, certificate, network, software, or privilege decisions to the named owner; reschedule the change if required.

## Phase 2 — Install the local Windows service

### Inputs and permissions

Run the preparation commands from an elevated Windows PowerShell 5.1 session on `<SERVER_FQDN>`. Replace `<APPROVED_SOURCE_PATH>`, `<APPROVED_NSSM_PATH>`, and `<DOMAIN>\<SERVICE_ACCOUNT>` with approved values first. The examples create `C:\Program Files\SYSTEMHealthDashboard`, store logs in `%ProgramData%\SYSTEMHealthDashboard`, register `SYSTEMHealthDashboard`, and reserve only `http://127.0.0.1:8765/`.

```powershell
$ErrorActionPreference = 'Stop'
$service = 'SYSTEMHealthDashboard'
$serviceAccount = '<DOMAIN>\<SERVICE_ACCOUNT>'
$installRoot = Join-Path $env:ProgramFiles 'SYSTEMHealthDashboard'
$logRoot = Join-Path $env:ProgramData 'SYSTEMHealthDashboard'
$sourcePath = '<APPROVED_SOURCE_PATH>\SYSTEM-Health-Dashboard-V5.ps1'
$nssm = '<APPROVED_NSSM_PATH>\nssm.exe'

if (-not (Test-Path -LiteralPath $sourcePath)) { throw "Approved dashboard source not found: $sourcePath" }
if (-not (Test-Path -LiteralPath $nssm)) { throw "Approved NSSM executable not found: $nssm" }
if (Get-Service -Name $service -ErrorAction SilentlyContinue) { throw "Service $service already exists; review it instead of installing a duplicate." }
if (Get-NetTCPConnection -LocalPort 8765 -State Listen -ErrorAction SilentlyContinue) { throw 'Port 8765 is already listening; resolve the conflict before installation.' }
if (Test-Path -LiteralPath $installRoot) { throw "Install folder already exists; review its contents and permissions before proceeding: $installRoot" }
if (Test-Path -LiteralPath $logRoot) { throw "Log folder already exists; review its contents and permissions before proceeding: $logRoot" }

New-Item -ItemType Directory -Force -Path $installRoot,$logRoot | Out-Null
Copy-Item -LiteralPath $sourcePath -Destination $installRoot

# Program files: admins and SYSTEM have full control; service identity can read/execute only.
icacls $installRoot /inheritance:r
if ($LASTEXITCODE -ne 0) { throw 'Could not set install-folder inheritance; stop and review the ACL error.' }
icacls $installRoot /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' "$($serviceAccount):(OI)(CI)RX"
if ($LASTEXITCODE -ne 0) { throw 'Could not set install-folder permissions; stop and review the ACL error.' }

# Logs: admins and SYSTEM have full control; service identity can append/write its log.
icacls $logRoot /inheritance:r
if ($LASTEXITCODE -ne 0) { throw 'Could not set log-folder inheritance; stop and review the ACL error.' }
icacls $logRoot /grant:r '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' "$($serviceAccount):(OI)(CI)M"
if ($LASTEXITCODE -ne 0) { throw 'Could not set log-folder permissions; stop and review the ACL error.' }

icacls $installRoot
icacls $logRoot
```

**Expected result:** The active dashboard file is staged in the protected install folder. Administrators and `SYSTEM` have full control; the service identity has read/execute on the install folder and modify access only to the log folder. If your organization manages ACLs centrally, apply the equivalent approved ACLs and verify them rather than overriding policy.

### Initialize the dashboard sign-in password

From the elevated deployment session, initialize the application password once. The script prompts securely; the value is encrypted with machine DPAPI and the credential directory is limited to administrators, `SYSTEM`, and the approved service identity. Do not put the password in a command, script, change record, or this runbook. Because the password is shared, use a unique passphrase of at least 14 characters and rely on IIS Windows Authentication for individual AD authorization and audit.

```powershell
$scriptPath = Join-Path $installRoot 'SYSTEM-Health-Dashboard-V5.ps1'
$powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
& $powershell -NoProfile -ExecutionPolicy Bypass -File $scriptPath -CredentialAccount $serviceAccount -InitializeLoginPassword
if ($LASTEXITCODE -ne 0) { throw 'Dashboard login credential initialization failed; do not start the service.' }
```

Run the prompt as an administrator on the same host, and verify that the service account named in `$serviceAccount` is correct. If the password must be changed, stop the service and repeat this initialization with the new passphrase.

### Reserve the exact loopback URL

Still elevated, register the HTTP.sys URL prefix for the exact service identity, then inspect the reservation:

```powershell
$urlAclUser = "user=$serviceAccount"
netsh http add urlacl url=http://127.0.0.1:8765/ $urlAclUser listen=yes
if ($LASTEXITCODE -ne 0) { throw 'URL reservation failed; do not remove or replace an existing reservation without administrator review.' }
netsh http show urlacl url=http://127.0.0.1:8765/
```

**Expected result:** The URL ACL lists `<DOMAIN>\<SERVICE_ACCOUNT>` for `http://127.0.0.1:8765/`. If the reservation already exists, stop and have the HTTP/IIS administrator confirm its owner; do not delete or replace an unknown reservation. Do not use wildcard prefixes such as `http://+:8765/` or `http://*:8765/`.

### Install and configure NSSM

In the same elevated PowerShell session, use only the organization-approved NSSM executable. The following installs the wrapper and configures automatic startup and a process restart after an unexpected exit; do not rerun `install` if the service already exists.

```powershell
$scriptPath = Join-Path $installRoot 'SYSTEM-Health-Dashboard-V5.ps1'
$powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

& $nssm install $service $powershell
if ($LASTEXITCODE -ne 0) { throw 'NSSM service installation failed; stop and review the error before continuing.' }
& $nssm set $service AppDirectory $installRoot
if ($LASTEXITCODE -ne 0) { throw 'NSSM AppDirectory configuration failed.' }
& $nssm set $service AppParameters ("-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"{0}`" -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser" -f $scriptPath)
if ($LASTEXITCODE -ne 0) { throw 'NSSM AppParameters configuration failed.' }
& $nssm set $service AppExit Default Restart
if ($LASTEXITCODE -ne 0) { throw 'NSSM restart policy configuration failed.' }
& $nssm set $service AppRestartDelay 5000
if ($LASTEXITCODE -ne 0) { throw 'NSSM restart delay configuration failed.' }
& $nssm set $service Start SERVICE_AUTO_START
if ($LASTEXITCODE -ne 0) { throw 'NSSM automatic startup configuration failed.' }
```

Open `services.msc` → `SYSTEMHealthDashboard` → **Properties** → **Log On**. Set the approved `<DOMAIN>\<SERVICE_ACCOUNT>` (or follow the AD team's gMSA procedure), securely enter credentials only in the approved Windows UI, and apply. Ensure the identity is granted **Log on as a service** by the policy owner; do not put its password in a script, command history, deck, or runbook. In **Recovery**, configure first/subsequent failure actions according to server standards; NSSM's application restart policy does not replace service monitoring.

**Expected result:** `SYSTEMHealthDashboard` has automatic startup, runs under the approved identity, starts the active script with `-ListenAddress 127.0.0.1 -Port 8765 -NoBrowser`, and does not open an interactive browser. If a service with this name exists, review it and its change record rather than replacing it.

### Start and smoke-test locally

```powershell
Start-Service -Name SYSTEMHealthDashboard
Get-Service -Name SYSTEMHealthDashboard
& $nssm status SYSTEMHealthDashboard
Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 8765 -State Listen
$loginPage = Invoke-WebRequest -Uri 'http://127.0.0.1:8765/' -UseBasicParsing
$loginPage.StatusCode
try { Invoke-RestMethod -Uri 'http://127.0.0.1:8765/api/snapshot' -ErrorAction Stop }
catch { if ([int]$_.Exception.Response.StatusCode -ne 401) { throw }; 'Unauthenticated snapshot correctly denied.' }
$credential = Get-Credential -UserName 'OperatorMonitor' -Message 'Dashboard application sign-in'
$plainPassword = [Net.NetworkCredential]::new('', $credential.Password).Password
$dashboardSession = New-Object Microsoft.PowerShell.Commands.WebRequestSession
try {
    $loginBody = @{ username = $credential.UserName; password = $plainPassword } | ConvertTo-Json -Compress
    Invoke-RestMethod -Uri 'http://127.0.0.1:8765/api/login' -Method Post -ContentType 'application/json' -Body $loginBody -WebSession $dashboardSession
    $snapshot = Invoke-RestMethod -Uri 'http://127.0.0.1:8765/api/snapshot' -WebSession $dashboardSession
} finally { $plainPassword = $null; $loginBody = $null }
$snapshot | Select-Object Computer,OS,Timestamp
Get-Content -LiteralPath (Join-Path $logRoot 'V5.log') -Tail 30
```

**Expected result:** Service status is `Running`, NSSM reports `SERVICE_RUNNING`, the listener is bound to `127.0.0.1:8765`, the unauthenticated page returns the sign-in form, `/api/snapshot` returns `401` before sign-in, and the authenticated snapshot includes this server's computer/OS and timestamp. `V5.log` contains a start entry. These checks are local to the server; a successful test does not yet publish browser access.

### Service troubleshooting and gate

- **Service fails to start:** Check **Log On** account spelling/credential validity, **Log on as a service**, URL ACL owner, install/log ACLs, and Service Control Manager/NSSM events in Event Viewer.
- **No log or access denied:** Check that `%ProgramData%\SYSTEMHealthDashboard` exists and the service identity has modify permission there; confirm the log folder is not redirected or controlled by a conflicting policy.
- **Port is occupied or log shows a different port:** The script can try following ports if `8765` becomes busy. Stop the service, identify the owner with `Get-NetTCPConnection -LocalPort 8765 -State Listen`, resolve the conflict with the server owner, and restart. Do not proceed to IIS while the listener is not exactly `127.0.0.1:8765`; do not silently point IIS at a fallback port.
- **Local request fails:** Confirm `Get-Service` is `Running`, NSSM has not restarted repeatedly, the URL ACL matches the service identity, and the log reports the listener start. If needed, stop the service before an approved foreground diagnostic, then stop that diagnostic with `Ctrl+C` before restarting the service.

**Gate:** Do not configure IIS to proxy until the service runs under the approved identity, the sign-in page loads locally, unauthenticated API requests are denied, and `/api/snapshot` succeeds with an authenticated session.

## Phase 3 — Publish through IIS for AD viewers

### Required inputs and IIS prerequisites

Have these approved values ready: `<DASHBOARD_FQDN>`, `<CERTIFICATE_THUMBPRINT>`, `<DOMAIN>\<DASHBOARD_VIEWER_GROUP>`, `<APPROVED_CLIENT_SUBNETS>`, and a healthy local backend at `http://127.0.0.1:8765/`. Do not continue unless Phase 2's local smoke tests passed.

On the IIS server, use Server Manager or the organization's approved configuration process to install IIS with **Windows Authentication** and **URL Authorization**. Install approved versions of **IIS URL Rewrite** and **Application Request Routing (ARR)** if they are not already present. Do not download/install modules outside software policy.

### Create the IIS site and enforce AD access

1. Create a dedicated IIS site and physical root at `<IIS_SITE_PATH>`. Grant the site's application-pool identity read access to the site files; keep write access limited to administrators/deployment automation.
2. Add an HTTPS binding on port `443` for host name `<DASHBOARD_FQDN>` and select the certificate with thumbprint `<CERTIFICATE_THUMBPRINT>`. Publish no plain-HTTP binding. Confirm the full certificate chain is trusted by intended client workstations and define a renewal owner.
3. In the site's **Authentication** settings, disable **Anonymous Authentication** and enable **Windows Authentication**. Configure Windows integrated authentication providers only as approved by the AD/IIS team. Users first authenticate as members of the AD viewer group, then use the dashboard's shared `OperatorMonitor` sign-in form; the dashboard never collects AD passwords.
4. In **Authorization Rules**, allow `<DOMAIN>\<DASHBOARD_VIEWER_GROUP>` and deny other users. The `web.config` below expresses this order; if the IIS Authorization section is locked, configure the equivalent in IIS Manager or ask the server administrator to delegate/unlock it. Do not remove authentication to work around a locked section.
5. At the IIS server level, allow URL Rewrite to set the `HTTP_X_FORWARDED_PROTO` server variable; the proxy rule below sets it to `https` so the app marks its session cookie `Secure`. If policy-managed configuration prevents this, have the IIS owner configure the equivalent safely before proceeding.
6. Confirm the site's physical root has the configuration below. Replace the sample host regex and AD group with approved values. In the regular expression, escape dots in the DNS name (for example, `health\.corp\.example\.com`). Merge with any existing site configuration rather than overwriting unrelated settings.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<configuration>
  <system.webServer>
    <security>
      <authentication>
        <anonymousAuthentication enabled="false" />
        <windowsAuthentication enabled="true" />
      </authentication>
      <authorization>
        <clear />
        <add accessType="Allow" roles="DOMAIN\DASHBOARD_VIEWER_GROUP" />
        <add accessType="Deny" users="*" />
      </authorization>
    </security>
    <rewrite>
      <rules>
        <rule name="Deny viewer maintenance endpoint" stopProcessing="true">
          <match url="^api/action/?$" />
          <action type="CustomResponse"
                  statusCode="403"
                  statusReason="Forbidden"
                  statusDescription="Maintenance actions are disabled for viewers." />
        </rule>
        <rule name="SYSTEM dashboard reverse proxy" stopProcessing="true">
          <serverVariables>
            <set name="HTTP_X_FORWARDED_PROTO" value="https" />
          </serverVariables>
          <match url="(.*)" />
          <conditions>
            <add input="{HTTP_HOST}" pattern="^health\.example\.com$" />
          </conditions>
          <action type="Rewrite"
                  url="http://127.0.0.1:8765/{R:1}"
                  appendQueryString="true" />
        </rule>
      </rules>
    </rewrite>
  </system.webServer>
</configuration>
```

The deny rule is intentionally first and matches `/api/action` without depending on the HTTP method; it therefore blocks both the dashboard's `POST` action and other requests to that path before the catch-all proxy. Keep the approved AD allow rule before the deny-all rule. `HTTP_HOST` is checked against the selected IIS host; the reverse proxy preserves the request path and query string while forwarding only to loopback. The server-level URL Rewrite allow-list must include `HTTP_X_FORWARDED_PROTO` for the HTTPS marker rule.

### Enable ARR proxy and restrict network paths

1. In IIS Manager, select the **server** node → **Application Request Routing Cache** → **Server Proxy Settings** → enable **Proxy** → **Apply**. URL Rewrite rules do not proxy until ARR proxying is enabled.
2. Confirm URL Rewrite and ARR are installed and that site-level configuration is permitted. If IIS returns configuration error `500.19`, have the IIS administrator review section locking and the site's delegated configuration; do not remove the security settings.
3. On the host and network firewalls, allow HTTPS `443` only from `<APPROVED_CLIENT_SUBNETS>` according to policy. Do not add an inbound rule for `8765`; the dashboard must remain bound to `127.0.0.1`.
4. Ensure users browse only to `https://<DASHBOARD_FQDN>/`. Do not publish the backend port or expose the PowerShell listener directly over HTTP.

### Validate authorized, unauthorized, and blocked requests

From an approved workstation, check:

- [ ] `https://<DASHBOARD_FQDN>/` presents a trusted certificate and loads for a member of `<DOMAIN>\<DASHBOARD_VIEWER_GROUP>`.
- [ ] The dashboard shows `<SERVER_HOSTNAME>` (the monitored IIS/backend host), and its data refreshes.
- [ ] A user outside the viewer group is denied by IIS. Test with a separate non-member account/session; record the actual IIS response (commonly `401` or `403`) and do not accept a successful page load.
- [ ] `Test-NetConnection -ComputerName <SERVER_FQDN> -Port 8765` from the workstation reports `TcpTestSucceeded: False`.
- [ ] On the server, `Get-NetTCPConnection -LocalPort 8765 -State Listen | Select-Object LocalAddress,LocalPort` shows only `127.0.0.1` on port `8765`.
- [ ] For viewer-only use, the following request uses a deliberately unsupported action name, so it cannot invoke a listed maintenance task if the IIS rule is accidentally missing. It must return `403`, not a backend response.

```powershell
try {
    $response = Invoke-WebRequest -Uri 'https://<DASHBOARD_FQDN>/api/action' `
        -Method Post -UseDefaultCredentials -UseBasicParsing `
        -ContentType 'application/json' -Body '{"action":"viewer-access-check"}' -ErrorAction Stop
    [int]$response.StatusCode
} catch {
    if ($_.Exception.Response) { [int]$_.Exception.Response.StatusCode }
    else { throw }
}
```

Expected result is `403`. A `200` with `Unknown or disallowed action` means IIS did not block the endpoint; stop the rollout and fix rule order/configuration. Do not test this boundary with a real maintenance action.

### IIS troubleshooting and publication gate

- **Certificate warning / TLS failure:** Check DNS, site binding/hostname, certificate expiration and chain, and client trust; involve the certificate owner.
- **User sees a sign-in prompt or `401`:** Verify Windows Authentication is enabled, Anonymous is disabled, client browser/intranet integrated-auth policy, AD group membership, and refreshed logon tokens.
- **Non-member unexpectedly loads:** Stop sharing the URL; inspect the effective authorization rules and confirm the group allow-list precedes deny-all.
- **`500.19`:** Ask the IIS administrator to check locked authentication, authorization, or rewrite sections and validate the merged `web.config`.
- **`502` / backend connection error:** Confirm `SYSTEMHealthDashboard` is running on `127.0.0.1:8765`, ARR proxy is enabled, and the rewrite target is exact.
- **Maintenance test does not return `403`:** Keep the site unavailable to viewers; confirm the deny rule is first, the URL Rewrite module is active, and the site is loading the intended `web.config`.

Review IIS logs and `%ProgramData%\SYSTEMHealthDashboard\V5.log` with the server owner. Record test identities by authorization status (not passwords) and validation results in the change record.

**Expected outcome:** Only approved AD users reach the dashboard through trusted HTTPS on IIS; direct remote access to port `8765` is blocked; viewer-only `/api/action` returns `403` before a request reaches the PowerShell service.

**Gate:** Do not share the dashboard URL until authorized and unauthorized account tests pass, remote access to port `8765` is blocked, and viewer-only `POST /api/action` is denied with `403`.

## Phase 4 — Operate, troubleshoot, and hand off

**Required inputs:** Named service/IIS owners, approved source/version, account, hostname, certificate renewal owner, viewer group, log location, validation evidence, change record, and rollback decision.

### Routine checks and service control

Use the approved operations account and change process. The service has no automatic log rotation; monitor `C:\ProgramData\SYSTEMHealthDashboard\V5.log` and apply the organization's retention policy without deleting evidence needed for an investigation.

```powershell
Get-Service -Name SYSTEMHealthDashboard
& '<APPROVED_NSSM_PATH>\nssm.exe' status SYSTEMHealthDashboard
Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 8765 -State Listen
$loginPage = Invoke-WebRequest -Uri 'http://127.0.0.1:8765/' -UseBasicParsing
$loginPage.StatusCode
try { Invoke-RestMethod -Uri 'http://127.0.0.1:8765/api/snapshot' -ErrorAction Stop }
catch { if ([int]$_.Exception.Response.StatusCode -ne 401) { throw }; 'Unauthenticated API correctly denied.' }
Get-Content -LiteralPath (Join-Path $env:ProgramData 'SYSTEMHealthDashboard\V5.log') -Tail 40
```

Expected healthy results: service `Running`, NSSM `SERVICE_RUNNING`, exactly the expected loopback listener, the local login page returning `200`, the unauthenticated API returning `401`, and a recent start entry in the log. Use the authenticated snapshot check from Phase 2 when verifying host data. If an approved restart is needed, use:

```powershell
Restart-Service -Name SYSTEMHealthDashboard
Get-Service -Name SYSTEMHealthDashboard
```

Use `Stop-Service` only for approved maintenance or rollback; restart the service after the change and repeat the local checks. Check **Event Viewer → Windows Logs → System** for Service Control Manager events and the dashboard log for listener/request errors. Do not interpret a dashboard warning as authorization to change production configuration.

### Troubleshooting quick reference

| Symptom | Checks and recovery |
| --- | --- |
| Service stopped or repeatedly restarting | Check the account's service logon right, NSSM configuration, URL ACL, credential-file ACL and machine-DPAPI access, folder ACLs, port ownership, Service Control Manager events, and the last lines of `V5.log`; correct the cause before starting again. |
| Log is missing or stale | Confirm the service can modify `%ProgramData%\SYSTEMHealthDashboard`, confirm the service is running, and inspect its startup message. Do not create a broad write grant. |
| Port `8765` unavailable or listener moved | Identify the listener owner, follow the approved conflict-resolution process, stop/restart the dashboard, and confirm the exact `127.0.0.1:8765` binding before IIS use. Never expose a fallback port to the network. |
| IIS shows `401` / `403` for the dashboard page | Separate expected deny behavior (`/api/action` and non-member users) from the app's sign-in failures; check group membership, integrated sign-in policy, URL Authorization, and the correct site configuration. |
| IIS shows `500.19` or `502` | Have the IIS owner check locked sections/modules and ARR proxy enablement; verify the backend is healthy on loopback before editing rewrite rules. |
| HTTPS trust warning | Stop user access until the certificate binding, hostname, expiry, full trust chain, and client trust are corrected by the certificate owner. |
| Log grows beyond retention policy | Archive/rotate only under the approved retention process; coordinate a service stop if required and retain records per incident/change policy. |

Do not expose the dashboard listener directly over HTTP or grant administrator/`LocalSystem` rights as a troubleshooting shortcut.

### Rollback procedure

Rollback requires the change owner and IIS/service owners. Preserve the log and change evidence according to policy; do not remove shared IIS, firewall, certificate, AD group, or service-account resources.

1. **Stop new viewer access first.** Remove/disable only the dashboard-specific IIS route or HTTPS binding. If the site is dedicated to this dashboard, the IIS owner may stop that site; if it is shared, preserve the site and remove only this dashboard's application/rules. Verify the dashboard URL no longer publishes the service.
2. **Stop the backend.** On the server, run `Stop-Service -Name SYSTEMHealthDashboard` and confirm `Get-Service -Name SYSTEMHealthDashboard` is `Stopped`.
3. **Remove the service only if approved.** With the approved NSSM path, run `& '<APPROVED_NSSM_PATH>\nssm.exe' remove SYSTEMHealthDashboard confirm`, then verify `Get-Service -Name SYSTEMHealthDashboard -ErrorAction SilentlyContinue` returns no service. If the service is retained for investigation or a later reinstall, leave it stopped and record that decision.
4. **Review and remove only the dedicated URL ACL if appropriate.** First run `netsh http show urlacl url=http://127.0.0.1:8765/` and confirm the reservation belongs to this deployment and is unused. Only then, with approval, run `netsh http delete urlacl url=http://127.0.0.1:8765/` and verify it is absent. If ownership is uncertain, leave it for the HTTP administrator.
5. **Preserve artifacts.** Retain `V5.log`, the change record, and the approved source/package per policy. Remove the deployment install folder only after the owner confirms the required evidence is preserved; do not use broad recursive cleanup commands.
6. **Close the change.** Confirm the IIS URL is no longer available to viewers, no dashboard process is listening on port `8765`, no dashboard-specific firewall exception was left behind, and shared certificate/IIS/AD resources remain intact. Record final state and approvals.

**Expected rollback result:** Viewer publication is removed, the `SYSTEMHealthDashboard` service is stopped (and removed only if approved), the dashboard-specific URL reservation is removed only after ownership verification, and evidence is retained. If rollback is blocked by a shared IIS site or policy-managed resource, leave it unchanged and escalate to its owner.

**Expected outcome:** Operations staff can check/restart the service, locate logs, escalate common IIS or listener issues, and roll back using the approved change process without exposing the backend or changing the active dashboard source.

### Generate the quick-start presentation

Run this from the project root on a workstation with Microsoft PowerPoint installed and available for COM automation:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Create-PC-Health-Dashboard-Service-Guide.ps1
```

**Expected result:** The presentation is saved as `SYSTEM-Health-Dashboard-Deployment\SYSTEM-Health-Dashboard-Windows-Service-Guide.pptx`. This generator updates only the deployment guide; it does not start or modify the dashboard runtime.

## Completion criteria

- [ ] The service runs automatically as the approved least-privilege identity and remains bound to `127.0.0.1:8765`.
- [ ] The local login page loads; unauthenticated API access returns `401`; an authenticated session retrieves the expected host snapshot.
- [ ] Approved AD viewers can use the trusted HTTPS IIS URL; users outside the allow-list are denied.
- [ ] The network cannot reach backend port `8765`; IIS is the only remote entry point.
- [ ] Viewer-only `POST /api/action` returns `403` and does not execute maintenance actions.
- [ ] A planned restart/reboot check confirms automatic startup and service recovery behavior.
- [ ] The service/log/IIS owners, certificate renewal, log retention, change record, routine operations, and rollback procedure are handed off.