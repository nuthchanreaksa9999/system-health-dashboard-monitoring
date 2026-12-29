# SYSTEM Health Dashboard — Internal IIS Reverse Proxy

This guide explains how to publish the existing PowerShell dashboard at a friendly, internal hostname, such as `https://dashboard.<your-internal-domain>/`, using IIS as a reverse proxy. The dashboard remains in `SYSTEM-Health-Dashboard-V5.ps1`; you do not need to convert its UI to static HTML.

For the full, approved service installation, IIS authentication, URL Rewrite configuration, validation, and rollback procedure, follow [SYSTEM-Health-Dashboard-Deployment-Runbook.md](SYSTEM-Health-Dashboard-Deployment-Runbook.md). This guide supplements that runbook and describes the hostname and common IIS/ARR troubleshooting.

## Important: this guide matches the current script

The active script requires its web-form login (`OperatorMonitor` plus the initialized dashboard password) and accepts connections only on loopback. It does **not** support `-AccessToken`, a `?token=` login URL, or a LAN-bound listener. Do not copy those commands from older instructions; the current script rejects non-loopback addresses.

The dashboard login sends a password, so users must reach it over **HTTPS**. Use IIS HTTPS with a trusted certificate, Windows Authentication, and AD authorization for LAN use. Do not publish a plain-HTTP login page, expose port `8765` to other computers, configure public DNS, or forward ports from the Internet. The dashboard monitors only the Windows computer where its PowerShell backend runs.

## How the hostname and proxy fit together

```text
Approved browser
  https://dashboard.<your-internal-domain>/
        |
        | Internal DNS resolves the name to the IIS host
        v
IIS on the dashboard host: HTTPS, Windows Authentication, AD authorization
        |
        | URL Rewrite + ARR forwards locally
        v
PowerShell dashboard: http://127.0.0.1:8765/
```

The browser uses the friendly hostname. IIS receives that request and proxies it to the local PowerShell listener. Port `8765` remains private to the host; IIS and the backend should be on the same host for the loopback proxy target in the runbook.

## Prerequisites

- The approved `SYSTEM-Health-Dashboard-V5.ps1` is running on the IIS host and its local sign-in page is available at `http://127.0.0.1:8765/`.
- The dashboard password has been initialized for the identity running the service/task. See [README.md](README.md) and [Task-Scheduler-Setup-README.md](Task-Scheduler-Setup-README.md).
- IIS has **Windows Authentication**, **URL Authorization**, **URL Rewrite**, and **Application Request Routing (ARR)** installed and configured by the IIS administrator.
- The IIS host has an approved certificate for the friendly hostname, trusted by client computers. An internal certificate authority can issue certificates in an offline environment.
- An internal DNS name and approved AD viewer group are available. Confirm the hostname, certificate, and allowed client networks with their owners.

No Internet connection is required at runtime if IIS and its modules, the dashboard, certificate trust, and internal name resolution are already available. If installation packages are needed in an offline environment, use your organization's approved offline software source.

## 1. Choose and resolve the friendly hostname

Use a hostname in an internal DNS namespace owned by your organization. `dashboard.monitoring.com` is only an example: do not use it if your organization does not control that DNS name. A public domain name does not become an internal hostname merely by entering it in a hosts file.

### Quick test on the IIS computer

For a one-computer test, an administrator can edit `C:\Windows\System32\drivers\etc\hosts` and add a line such as:

```text
127.0.0.1 dashboard.<your-internal-domain>
```

Save the file, then run:

```powershell
ipconfig /flushdns
Resolve-DnsName dashboard.<your-internal-domain>
```

The name should resolve to `127.0.0.1` for this local test. Browse only to the HTTPS URL after the IIS HTTPS binding and certificate are configured. Do not enter the dashboard password over HTTP.

### Test from another LAN computer

For a temporary, single-client test, add this to the client's hosts file, replacing the example address with the **IIS host's private LAN IP**:

```text
192.168.1.10 dashboard.<your-internal-domain>
```

Flush the client DNS cache and verify the result with `Resolve-DnsName`. For normal use by multiple domain computers, ask the DNS administrator to create an internal DNS A record for the dashboard hostname pointing to the IIS host's private LAN IP. Do not point clients to the backend port or use `127.0.0.1` for a remote computer; loopback always means the computer running the browser. Ping may be blocked by firewall policy and is not a reliable web-service test.

## 2. Start and verify the PowerShell backend

For a temporary local diagnostic, open PowerShell on the dashboard host in the script's folder and run:

```powershell
.\SYSTEM-Health-Dashboard-V5.ps1 -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser
```

Keep that PowerShell process running during this manual test. Closing its window stops the backend. For ongoing use, run it under the approved Windows service or scheduled task described in the linked deployment guides; IIS does not start the PowerShell script by itself.

Confirm the listener is on the expected address and port:

```powershell
Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort 8765 -State Listen
Invoke-WebRequest -Uri 'http://127.0.0.1:8765/' -UseBasicParsing
```

The page should return the dashboard sign-in form. The script can try following ports if `8765` is already occupied. If the listener is not exactly `127.0.0.1:8765`, resolve the port conflict with the host administrator before configuring IIS; do not silently change the proxy to a different port.

## 3. Check ARR and URL Rewrite

URL Rewrite being visible in IIS Manager does not prove that ARR is installed. A registry entry alone also does not prove IIS has loaded ARR's module. In an elevated PowerShell session on the IIS host, the IIS administrator can check:

```powershell
Import-Module WebAdministration
Get-WebGlobalModule | Where-Object { $_.Name -match 'RequestRouting' }
Get-WebConfiguration -Filter '/system.webServer/proxy' -PSPath 'MACHINE/WEBROOT/APPHOST'
Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\IIS Extensions\Application Request Routing' -ErrorAction SilentlyContinue
```

The first check should show ARR's request-routing module when it is registered. The registry check is informational only; it is not sufficient by itself. In IIS Manager, select the **server** node (not a site) and look for **Application Request Routing Cache**. Open it, select **Server Proxy Settings**, enable **Proxy**, and select **Apply**. URL Rewrite rules will not proxy requests until ARR proxying is enabled.

If the ARR feature is missing, have the IIS administrator verify the approved ARR installation and module registration, then reopen IIS Manager. If a repair or IIS restart is needed, schedule it with the IIS owner because restarting IIS can interrupt every hosted site. Do not weaken authentication or remove existing IIS security settings to work around a missing feature.

## 4. Create or reuse the IIS site

Do not create a duplicate site if `HealthDashboard` (or the chosen site name) already exists. In IIS Manager, expand **Sites**, inspect the existing site, and use **Edit Bindings** to update it as approved. To inspect sites and bindings read-only:

```powershell
Import-Module WebAdministration
Get-Website | Select-Object Name, State, PhysicalPath, Bindings
```

If creating a new dedicated site, give it a unique site name and an existing physical root folder containing the site's approved `web.config`. The folder can be empty otherwise; a test `index.html` is not needed for a reverse proxy. If the **Add Website** dialog's **OK** button is disabled, fill in the required **Site name** and **Physical path** fields. If IIS reports that the site name already exists, cancel and configure the existing site instead of making another one.

For production, configure an **HTTPS** binding on port `443` for the approved hostname and select the matching trusted certificate. Do not publish the dashboard on a plain-HTTP binding. If the organization requires port `80`, configure an approved redirect to HTTPS rather than proxying the dashboard login over HTTP.

## 5. Configure authentication and the reverse proxy

Follow **Phase 3 — Publish through IIS for AD viewers** in the [deployment runbook](SYSTEM-Health-Dashboard-Deployment-Runbook.md). It provides the full `web.config` pattern, including:

- Anonymous Authentication disabled and Windows Authentication enabled.
- URL Authorization allowing only the approved AD viewer group.
- A first-priority `403` rule for `/api/action` when viewers must be read-only.
- A hostname-restricted reverse-proxy rule to `http://127.0.0.1:8765/`.
- The HTTPS forwarding marker required for the dashboard's secure session cookie.

Enable ARR proxying as described above, and merge the runbook configuration with any existing site configuration rather than overwriting unrelated settings. Replace all example hostnames and group names with approved values. The IIS administrator may need to allow the URL Rewrite server variable `HTTP_X_FORWARDED_PROTO` at the server level. If IIS returns `500.19`, ask the IIS administrator to check locked configuration sections and the effective `web.config`; do not remove the authentication or authorization rules.

For read-only viewers, verify that `/api/action` is denied at IIS with `403` before sharing the URL. The dashboard's maintenance actions otherwise run on the host as the backend service/task identity. Hiding buttons in the page is not an authorization control.

## 6. Test the dashboard

From an approved client, browse to:

```text
https://dashboard.<your-internal-domain>/
```

IIS should first authenticate the user's AD account and enforce viewer-group membership. The dashboard then displays its separate application sign-in form; enter `OperatorMonitor` and the initialized dashboard password. The dashboard should load data for the IIS/backend host and refresh it periodically.

There is no `?token=...` step for this script. Do not put a dashboard password or other secret in a URL. Before rollout, complete the authorized-user, unauthorized-user, backend-loopback, and viewer-only action-denial checks in the runbook.

## Offline and LAN notes

- IIS, ARR, URL Rewrite, the PowerShell backend, local hosts-file mapping, and internal DNS can all work without Internet access once installed and configured.
- Active Directory Windows Authentication still requires the client and server to have the organization's required domain connectivity, trust, and policy configuration.
- Clients on an isolated LAN need internal DNS or a temporary hosts entry pointing to the IIS host's private IP. Use an internally trusted HTTPS certificate.
- Allow HTTPS `443` only from approved internal networks. Do not add a remote firewall rule for port `8765`, expose the backend listener to the LAN, publish public DNS, or configure Internet port forwarding.

## Troubleshooting

| Symptom | Checks and safe next step |
| --- | --- |
| **ARR Cache is missing in IIS Manager** | Confirm ARR is installed and registered with `Get-WebGlobalModule`; a registry `Install` value alone is not proof. Select the server node, not a site. Ask the IIS administrator to repair/register the approved module and restart IIS Manager. Schedule any IIS restart because it can affect all sites. |
| **URL Rewrite is visible, but requests are not forwarded** | Confirm ARR's server-level **Enable Proxy** setting is enabled and applied, the rewrite rule targets `http://127.0.0.1:8765/`, and the backend is listening on that exact port. |
| **IIS site's Add/OK button is disabled** | Complete the required site name and physical path. If that site name already exists, cancel and edit its bindings rather than creating a duplicate. |
| **Hostname does not resolve** | Check the hosts-file entry or internal DNS A record, flush the DNS cache, then use `Resolve-DnsName`. The record must point to the IIS host's private IP for LAN clients. |
| **Browser reports a certificate warning** | Check that the HTTPS binding uses a current certificate for the exact hostname and that clients trust its issuing chain. Ask the certificate/DNS owners to correct it; do not train users to ignore certificate warnings. |
| **IIS returns `401` or repeatedly prompts** | Verify Windows Authentication is enabled, Anonymous Authentication is disabled, the user is in the approved AD group, and browser/domain integrated-auth policy is configured by the AD/IIS administrator. |
| **IIS returns `500.19`** | Ask the IIS administrator to review locked sections and the merged `web.config`. Do not remove authentication, authorization, or rewrite safeguards. |
| **IIS returns `502` or a proxy error** | Verify the backend service/task is running, the listener is exactly `127.0.0.1:8765`, ARR proxying is enabled, and the rewrite target is correct. Check `%ProgramData%\SYSTEMHealthDashboard\V5.log`. |
| **Dashboard stops when the PowerShell window closes** | That is expected for a manual foreground run. Use the approved scheduled-task or Windows-service setup so the backend has its own managed lifetime; IIS is only the proxy. |
| **Remote client cannot connect** | Use the HTTPS hostname, confirm it resolves to the IIS host, check the IIS HTTPS binding/certificate and approved firewall scope. Do not switch to a LAN listener or open port `8765`. |

If these checks do not resolve the issue, share the exact IIS status/error and relevant log entries with the IIS administrator. Do not share passwords, session cookies, or credential files.