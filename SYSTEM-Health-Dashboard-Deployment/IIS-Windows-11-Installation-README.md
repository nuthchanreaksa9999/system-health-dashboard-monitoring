# SYSTEM Health Dashboard — IIS Installation on Windows 11

This guide installs the built-in IIS web server on a Windows 11 PC, verifies IIS with a simple local test page, and explains how IIS fits with the existing PowerShell dashboard. The test page is only an IIS smoke test; IIS does not run the dashboard's `.ps1` file by copying it into the website folder.

For friendly internal DNS names and reverse-proxy troubleshooting, see [IIS-Reverse-Proxy-Setup-README.md](IIS-Reverse-Proxy-Setup-README.md). For the approved service, HTTPS, Active Directory authorization, and production IIS procedure, see [SYSTEM-Health-Dashboard-Deployment-Runbook.md](SYSTEM-Health-Dashboard-Deployment-Runbook.md). For the dashboard's browser login setup, see [README.md](README.md).

## Before you begin

- These steps are for a Windows 11 **test PC**. Use the organization's approved Windows Server deployment process for a production or shared service.
- Installing Windows features requires an administrator account. A restart may be required.
- Windows 11 includes IIS, but **URL Rewrite** and **Application Request Routing (ARR)** are separate IIS extensions. Install them only from an organization-approved source when needed for the reverse proxy.
- Do not enable Basic Authentication for this setup. The dashboard's LAN publication should use HTTPS, IIS Windows Authentication, and AD authorization.
- Keep the dashboard backend bound to `127.0.0.1:8765`. Do not open port `8765` in Windows Firewall or bind the dashboard to a LAN address.

## 1. Install IIS and required Windows features

### Option A: Windows Features dialog

1. Press **Win + R**, enter `optionalfeatures`, and press **Enter**.
2. Select **Internet Information Services**.
3. Expand **Internet Information Services → World Wide Web Services → Common HTTP Features** and enable **Default Document** and **Static Content**.
4. Under **World Wide Web Services → Security**, enable **Windows Authentication** and **URL Authorization**.
5. Under **Web Management Tools**, enable **IIS Management Console**.
6. Leave **Basic Authentication** disabled. Select **OK** and wait for Windows to finish enabling the features.

### Option B: Elevated PowerShell

Open Windows PowerShell as Administrator and run:

```powershell
$features = @(
    'IIS-WebServerRole',
    'IIS-ManagementConsole',
    'IIS-DefaultDocument',
    'IIS-StaticContent',
    'IIS-WindowsAuthentication',
    'IIS-URLAuthorization'
)

foreach ($feature in $features) {
    Enable-WindowsOptionalFeature -Online -FeatureName $feature -All -NoRestart
}
```

Check the feature states:

```powershell
Get-WindowsOptionalFeature -Online |
    Where-Object { $_.FeatureName -in $features } |
    Select-Object FeatureName, State
```

Each listed feature should show `Enabled`. If Windows reports that a restart is required, restart when appropriate, then recheck the feature states.

## 2. Open IIS Manager and verify the default site

1. Press **Win + R**, enter `inetmgr`, and press **Enter**.
2. In IIS Manager, confirm the local computer and **Sites** appear in the Connections pane.
3. Open `http://localhost/` in a browser. The IIS welcome page or the configured default site confirms that IIS is responding locally.

If IIS Manager is missing, verify that **IIS Management Console** is enabled. If the page does not load, have an administrator check the **World Wide Web Publishing Service** (`W3SVC`), the site state, and whether another application already uses the port. Do not stop or change an existing listener without its owner's approval.

## 3. Create a simple local IIS test site

This optional test confirms IIS can serve static HTML. It is not the PowerShell dashboard and does not require opening a firewall port.

Create a test folder and page from PowerShell:

```powershell
$sitePath = 'C:\inetpub\wwwroot\HealthDashboard'
New-Item -Path $sitePath -ItemType Directory -Force | Out-Null

@'
<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><title>Health Dashboard IIS Test</title></head>
<body>
  <h1>IIS is working</h1>
  <p>This is a static IIS installation test page.</p>
</body>
</html>
'@ | Set-Content -LiteralPath (Join-Path $sitePath 'index.html') -Encoding UTF8
```

In IIS Manager:

1. Right-click **Sites** and select **Add Website**.
2. Set **Site name** to `HealthDashboard-Test` and **Physical path** to `C:\inetpub\wwwroot\HealthDashboard`.
3. Set **Type** to `http`, **IP address** to `127.0.0.1`, **Port** to `8080`, and leave **Host name** blank. This keeps the test binding on the local PC.
4. If the site name already exists, cancel and inspect the existing site instead of creating a duplicate. If **OK** is disabled, verify that the site name and physical path are filled in.
5. Open `http://127.0.0.1:8080/`. The page should say **IIS is working**.

If port `8080` is already in use, do not stop its current owner; ask the administrator to choose an available port. Keep this temporary test local. Do not use this plain-HTTP test site to collect dashboard credentials or publish the dashboard to other computers.

## 4. Start and verify the PowerShell dashboard locally

The dashboard runs its own PowerShell HTTP listener. It must be started separately from IIS, and it stops when its foreground PowerShell process exits. Initialize the dashboard's browser-login password first if it has not already been set; follow [README.md](README.md) and do not put the password in a command, URL, or document.

From the folder containing `SYSTEM-Health-Dashboard-V5.ps1`, run:

```powershell
.\SYSTEM-Health-Dashboard-V5.ps1 -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser
```

The command above starts the backend without opening a browser. In a separate PowerShell window, verify its local response:

```powershell
Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 8765 -State Listen
Invoke-WebRequest -Uri 'http://127.0.0.1:8765/' -UseBasicParsing
```

Then browse to `http://127.0.0.1:8765/` on the same PC and sign in with the initialized dashboard account. The listener uses HTTP locally; do not enter the dashboard password through an unencrypted LAN connection.

The current script requires its form login and loopback binding. It does **not** support the older `-AccessToken` or `?token=` examples. If port `8765` is occupied, resolve the conflict with the owner before configuring IIS; the backend may select another local port, but the approved IIS proxy configuration expects exactly `127.0.0.1:8765`.

## 5. Publish through IIS for approved LAN users

Do not treat the port `8080` static-page test as the dashboard deployment. For LAN access, use the approved internal HTTPS hostname and configure IIS to:

- Use a trusted HTTPS certificate and Windows Authentication.
- Allow only the approved AD viewer group through URL Authorization.
- Proxy to the dashboard at `http://127.0.0.1:8765/` with URL Rewrite and ARR enabled.
- Deny `/api/action` with `403` for viewer-only access, because dashboard maintenance actions run on the backend host under the service/task identity.
- Allow HTTPS only from approved internal networks; keep port `8765` inaccessible to LAN clients.

Follow **Phase 3 — Publish through IIS for AD viewers** in the [deployment runbook](SYSTEM-Health-Dashboard-Deployment-Runbook.md) for the approved configuration and validation. The [internal reverse-proxy guide](IIS-Reverse-Proxy-Setup-README.md) covers hostname resolution, ARR visibility, local testing, and common IIS errors. Do not configure public DNS or Internet port forwarding.

## Troubleshooting

- **A Windows feature is not found or enabled:** Run PowerShell as Administrator, confirm the feature name and state with `Get-WindowsOptionalFeature -Online`, and restart if Windows requested it.
- **`inetmgr` does not open:** Enable **IIS Management Console** and try again.
- **`http://127.0.0.1:8080/` does not load:** Check the test site's state, physical path, port binding, and whether the port is already in use.
- **The dashboard stops after closing PowerShell:** This is expected for a manual foreground run. Use the [Task Scheduler setup guide](Task-Scheduler-Setup-README.md) or the approved Windows service procedure in the runbook to manage its lifetime; IIS is only the reverse proxy.
- **ARR or URL Rewrite is missing:** These are separate extensions, not built-in Windows 11 IIS features. Ask the IIS administrator to install and register approved versions; do not weaken the IIS authentication settings as a workaround.
- **A remote computer cannot access the dashboard:** Use the approved HTTPS IIS hostname, not `127.0.0.1` or port `8765`. Confirm internal DNS, certificate trust, AD authorization, and the approved firewall scope with the responsible administrators.

Do not share dashboard passwords, session cookies, or credential files when requesting support.