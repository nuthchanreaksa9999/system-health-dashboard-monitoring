# SYSTEM Health Dashboard Form Login

This guide explains how to initialize and use the dashboard's browser sign-in form. For installing IIS on Windows 11 and a local smoke test, see [IIS-Windows-11-Installation-README.md](IIS-Windows-11-Installation-README.md). For friendly internal DNS names and IIS reverse-proxy setup, see [IIS-Reverse-Proxy-Setup-README.md](IIS-Reverse-Proxy-Setup-README.md). For the complete Windows service and production IIS installation procedure, see [SYSTEM-Health-Dashboard-Deployment-Runbook.md](SYSTEM-Health-Dashboard-Deployment-Runbook.md).

## How sign-in works

1. Open the dashboard URL. If you are not signed in, the dashboard displays the sign-in form before showing monitoring data.
2. Enter the application username `OperatorMonitor` and the password initialized by an administrator.
3. After successful sign-in, the browser opens the dashboard. The session cookie is HTTP-only, and the session expires after eight hours without activity. Use **Sign out** to end it sooner.

The form login is a shared dashboard account, not an Active Directory login. In the LAN deployment, IIS first requires HTTPS, Windows Authentication, and membership in the approved AD viewer group; after that, users also sign in to the dashboard form. IIS supplies individual AD access control, while the form supplies the dashboard's application sign-in.

## Initialize or change the form password

Initialize the password once on the Windows host where the dashboard runs. Use an elevated Windows PowerShell session and choose a unique passphrase of at least 14 characters. The prompt does not display the password. Do not put it in a command, script, README, ticket, or shared change record.

### Running as your current Windows account

From the folder containing `SYSTEM-Health-Dashboard-V5.ps1`, run:

```powershell
.\SYSTEM-Health-Dashboard-V5.ps1 -InitializeLoginPassword
```

Enter the new password at the secure prompt. The default credential file is:

```text
C:\ProgramData\SYSTEMHealthDashboard\Credentials\login-password.dpapi
```

### Running as a Windows service or scheduled task

Initialize the credential for the exact identity that will run the dashboard. Replace the example account with the approved service/task identity:

```powershell
$scriptPath = 'C:\Program Files\SYSTEMHealthDashboard\SYSTEM-Health-Dashboard-V5.ps1'
$serviceAccount = 'DOMAIN\DashboardService'
$powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
& $powershell -NoProfile -ExecutionPolicy Bypass -File $scriptPath -CredentialAccount $serviceAccount -InitializeLoginPassword
```

Enter the password at the prompt. Run this on the same host as the dashboard; the credential uses that computer's machine DPAPI protection. Ensure the dashboard service or task runs as the identity supplied to `-CredentialAccount`. To change the password, stop the dashboard service/task, repeat initialization with the new passphrase, then start it again.

The credential file is restricted to administrators, `SYSTEM`, and the configured credential identity. Do not copy it to another computer. The login username is fixed as `OperatorMonitor`; it is not configured in the password prompt.

## Start the dashboard and sign in

For a local manual run, start the script after the password has been initialized:

```powershell
.\SYSTEM-Health-Dashboard-V5.ps1
```

Open `http://127.0.0.1:8765/` on that same computer and enter `OperatorMonitor` and the password you initialized. Keep the PowerShell window open while using the dashboard; press `Ctrl+C` there to stop it.

For a Windows service or scheduled task, start it with `-NoBrowser` and use the approved local URL or IIS URL from the deployment runbook. Do not run a second foreground copy on the same port.

## LAN access

For access from other computers, use only the approved internal HTTPS IIS site configured by the runbook. The IIS site must use a trusted HTTPS certificate, Windows Authentication, and URL Authorization for the approved AD viewer group, then reverse-proxy to `http://127.0.0.1:8765/` on the dashboard host.

Do not expose the PowerShell listener or port `8765` directly to the LAN or Internet. The listener uses HTTP; the form password must be protected in transit by the HTTPS IIS gateway. Do not configure public DNS, Internet port forwarding, or public firewall access.

The dashboard's maintenance actions run on the monitored host under the service/task identity. A successful form sign-in does not give users separate roles. If users should be read-only, configure IIS to deny `/api/action` as specified in the runbook; hiding the maintenance buttons is not an access control.

## Troubleshooting

- **The script says the login credential is missing:** Initialize it using the steps above. Confirm the credential was created on the dashboard host and that `-CredentialAccount` matches the identity running the service/task.
- **The sign-in form rejects the password:** Verify the username is exactly `OperatorMonitor`; initialize a new unique passphrase if needed. After five failed attempts, sign-in is temporarily blocked for five minutes.
- **The service cannot read the credential:** Check that the service/task uses the configured credential identity and that the credential directory/file ACLs grant that identity read access. Do not work around the ACL by making the file broadly readable.
- **The page does not load from another computer:** Use the internal HTTPS IIS address, not `127.0.0.1` (which refers to the computer running the browser). Check IIS authorization and proxy configuration; port `8765` should remain inaccessible remotely.
- **The dashboard API returns unauthorized after sign-in:** Sign in again. The app protects its snapshot and action APIs with the browser session.

For service installation, IIS configuration, validation, rollback, and operational procedures, follow [SYSTEM-Health-Dashboard-Deployment-Runbook.md](SYSTEM-Health-Dashboard-Deployment-Runbook.md).