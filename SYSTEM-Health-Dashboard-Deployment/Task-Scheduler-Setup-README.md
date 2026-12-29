# SYSTEM Health Dashboard — Task Scheduler Setup

This guide explains how to start `SYSTEM-Health-Dashboard-V5.ps1` automatically with Windows Task Scheduler. It is for a single Windows PC or server; the dashboard monitors only the computer where the script runs.

For browser sign-in details, see [README.md](README.md). For the approved Windows service and internal IIS deployment, see [SYSTEM-Health-Dashboard-Deployment-Runbook.md](SYSTEM-Health-Dashboard-Deployment-Runbook.md).

## Before you begin

- Use Windows PowerShell 5.1 and confirm the script is in its final location. The examples below use `C:\Program Files\SYSTEMHealthDashboard\SYSTEM-Health-Dashboard-V5.ps1`; replace that path if yours differs.
- Choose the Windows account that will run the task. Use a dedicated, least-privilege account where practical. The dashboard's maintenance actions run on the host as this account.
- Confirm TCP port `8765` is available. Do not start another dashboard copy on the same port.
- The dashboard listener must stay on `127.0.0.1`. Do not bind it to a LAN address or open port `8765` in Windows Firewall.

## 1. Initialize the dashboard web-login password

The dashboard password is separate from the Windows account password used by Task Scheduler. Initialize the dashboard password once on the same computer that will run the task. Use an elevated Windows PowerShell session and enter a unique passphrase of at least 14 characters at the secure prompt; do not place it in a command or this guide.

Replace the sample script path and account with the actual values. The `-CredentialAccount` value must match the identity selected for the task:

```powershell
$scriptPath = 'C:\Program Files\SYSTEMHealthDashboard\SYSTEM-Health-Dashboard-V5.ps1'
$taskAccount = 'DOMAIN\DashboardTask'
$powershell = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
& $powershell -NoProfile -ExecutionPolicy Bypass -File $scriptPath -CredentialAccount $taskAccount -InitializeLoginPassword
```

The credential is protected with machine DPAPI and its file permissions are restricted. Do not copy it to another computer or make it broadly readable. The web form username is `OperatorMonitor`; users enter that and the passphrase in the browser after the task starts.

If the task will run as your current Windows identity, use that identity for `$taskAccount`. If you change the task identity later, reinitialize the dashboard password for the new identity.

## 2. Reserve the local listener URL

An account that is not an administrator may need an HTTP.sys URL reservation to listen on the loopback address. Run these commands from an elevated PowerShell session, replacing the account name with the task identity:

```powershell
$taskAccount = 'DOMAIN\DashboardTask'
netsh http show urlacl url=http://127.0.0.1:8765/
```

If there is no reservation for the exact URL, add one:

```powershell
netsh http add urlacl url=http://127.0.0.1:8765/ user=$taskAccount listen=yes
```

If a reservation already exists, confirm its owner with the administrator before making changes; do not replace an unknown reservation. Keep the reservation limited to `127.0.0.1:8765/`—never use a wildcard or LAN address.

## 3. Create the scheduled task

1. Open **Task Scheduler** and select **Create Task**.
2. On **General**:
   - Enter a descriptive name, such as `SYSTEM Health Dashboard`.
   - Select the same Windows account used for `-CredentialAccount` above.
   - Select **Run whether user is logged on or not**. Windows may ask for the Windows account password when you save the task; provide it only through the Windows dialog, never in the action arguments. The account must be allowed to log on as a batch job by local or domain policy.
   - Do not select **Run with highest privileges** unless an administrator has approved the additional privileges. The dashboard can run with reduced data when not elevated.
3. On **Triggers**, select **New…**, choose **At startup**, and save the trigger. Add a short delay only if this computer needs time to finish starting.
4. On **Actions**, select **New… → Start a program** and enter:
   - **Program/script:** `C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe`
   - **Add arguments:**

     ```text
     -NoProfile -WindowStyle Hidden -NonInteractive -ExecutionPolicy Bypass -File "C:\Reaksa-File\Scripts\pc-optimization-maintenance\SYSTEM-Health-Dashboard-V5.ps1" -ListenAddress 127.0.0.1 -Port 8765 -NoBrowser
     ```

   - **Start in:** `C:\Program Files\SYSTEMHealthDashboard`

   Replace the script path and **Start in** folder if the script is installed elsewhere. Keep the quotes around the script path if it contains spaces.
5. On **Conditions**, clear any condition that would prevent a server from starting the dashboard when it is on AC power or idle, unless your organization requires that condition.
6. On **Settings**, set **If the task is already running** to **Do not start a new instance**. If appropriate, configure the task to restart after a failure, and clear **Stop the task if it runs longer than** so Windows does not terminate the dashboard after a time limit.
7. Save the task. If Windows requests the Windows account password, provide it in the Task Scheduler prompt.

## 4. Start and verify

In Task Scheduler, right-click the task and select **Run**. Confirm that its status becomes **Running** and check the **History** tab for a successful start. While the process is active, **Last Run Result** may show `0x41301` (task currently running); `0x0` indicates a successful completion after the process exits. If it exits unexpectedly or reports an error, review the task's **History** tab and the dashboard log at `%ProgramData%\SYSTEMHealthDashboard\V5.log`.

On the dashboard computer, open `http://127.0.0.1:8765/` and sign in through the web form using `OperatorMonitor` and the initialized dashboard passphrase. The task runs without opening a browser, so `-NoBrowser` is expected. Stop or disable the task to stop automatic startup; stopping the task process also stops the dashboard.

## Access from another LAN computer

`127.0.0.1` always refers to the computer running the browser, so that address works only on the dashboard host. For another approved LAN computer, use the internal HTTPS IIS address configured by the deployment runbook. Keep IIS Windows Authentication and authorization enabled, proxy to `http://127.0.0.1:8765/` on the host, and restrict access to approved users and networks. Do not expose port `8765` directly to the LAN or Internet, and do not configure public DNS or Internet port forwarding.

## Troubleshooting

- **The task starts and then stops:** Check Task Scheduler **History**, **Last Run Result**, and `%ProgramData%\SYSTEMHealthDashboard\V5.log`. Confirm the script path and **Start in** folder are correct.
- **The log says the login credential is missing or cannot be read:** Reinitialize it on this host with `-CredentialAccount` set to the exact task identity; verify the task uses that same account.
- **The listener cannot start:** Confirm port `8765` is not already in use and that the exact loopback URL reservation belongs to the task identity.
- **The page works locally but not from another computer:** Use the internal HTTPS IIS URL and check the IIS proxy and authorization configuration. Do not solve this by binding the script to a LAN address or opening port `8765`.
- **Monitoring or maintenance details are limited:** The task runs with the selected Windows account's permissions. Do not grant elevated rights unless required and approved; maintenance actions execute on the host under that account.