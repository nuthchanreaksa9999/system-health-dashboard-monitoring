---
sessionId: session-261228-142056-pg46
---

# Requirements

### Overview & Goals
Provide an operator-ready, step-by-step deployment structure for the active SYSTEM Health Dashboard so an administrator can install it as a Windows service and let an approved AD group view it in a browser.

### Scope
- **In scope:** Create `SYSTEM-Health-Dashboard-Deployment\` as an isolated delivery folder for a detailed Markdown deployment runbook and a ready-to-explain PowerPoint quick-start. Cover prerequisites, local service installation, IIS/AD access, validation, routine operations, and rollback. Keep the active dashboard script and existing root-level guide files unchanged.
- **Out of scope:** Installing or changing anything on a real server; creating AD groups, certificates, service accounts, or IIS sites; adding multi-host endpoint collection; redesigning dashboard authentication or authorizing maintenance actions.

### Acceptance Criteria
- Instructions use the active `SYSTEM-Health-Dashboard-V5-Fixed-Encoding-Navigation.ps1` filename, `SYSTEMHealthDashboard` service/log naming, and explicit placeholders for domain, account, hostname, certificate, and approved source paths.
- New deployment documentation and the regenerated presentation are delivered in `SYSTEM-Health-Dashboard-Deployment\`; the active dashboard script is not modified.
- The deployment path keeps the PowerShell listener on `127.0.0.1:8765`, exposes browser access only through HTTPS IIS with Windows Authentication and an AD allow-list, and denies `/api/action` for viewer-only use.
- Each phase has prerequisites, concrete commands or IIS settings, expected results, and recovery/troubleshooting guidance; it is clear that the dashboard monitors the server where its service runs, not every AD user's computer.

# Technical Design

### Current Implementation
`SYSTEM-Health-Dashboard-V5-Fixed-Encoding-Navigation.ps1` is a self-contained Windows PowerShell 5.1+ `HttpListener` dashboard. It defaults to loopback port `8765`, writes `ProgramData\SYSTEMHealthDashboard\V5.log`, refreshes `/api/snapshot` every three seconds, and also exposes `/api/action`; the latter executes under the service process identity. If the requested local port is occupied, the script can try following ports, which can desynchronize a fixed IIS proxy target. `Create-PC-Health-Dashboard-Service-Guide.ps1` generates the existing SYSTEM-branded PowerPoint guide, which already covers NSSM, URL ACL, IIS/AD, and viewer-only blocking at a high level. Older PC-named scripts and a legacy PC-branded deck are present but are not the deployment target.

### Proposed Changes
Create `SYSTEM-Health-Dashboard-Deployment\` as an isolated delivery folder containing `SYSTEM-Health-Dashboard-Deployment-Runbook.md` and the regenerated `SYSTEM-Health-Dashboard-Windows-Service-Guide.pptx`. Update the existing `Create-PC-Health-Dashboard-Service-Guide.ps1` only to generate the concise, ready-to-explain visual companion into that folder. The runbook will separate preflight and approvals, local service installation, IIS publication, validation, daily operation, and rollback. It will include the IIS rule ordering and configuration required to deny `/api/action` before the catch-all reverse-proxy rule. Do not change the active dashboard script, existing root-level guide files, or dashboard application behavior.

### Architecture
```mermaid
graph LR
  ADUser[Approved AD user] -->|HTTPS and Windows sign-in| IIS[IIS gateway]
  IIS -->|Allow listed routes| Local[127.0.0.1:8765]
  IIS -->|Deny POST /api/action| Block[403 response]
  Local --> Service[PowerShell dashboard service]
  Service --> Host[Local Windows host metrics]
```

IIS is the sole network-facing entry point. The backend remains HTTP on loopback; the service account is dedicated and least-privileged. IIS gates the user identity but the dashboard backend does not receive it, so viewer deployments must block the maintenance endpoint rather than rely on hiding its UI.

### Risks
- A busy listener port can cause the script to bind a fallback port; require a preflight port check and align the IIS proxy target with the actual listener.
- IIS section locking, missing ARR proxy enablement, TLS trust, or browser integrated-auth policy may prevent access; include specific checks and escalation notes.
- The dashboard reports the host running the service, not a fleet of user computers; explicitly state this limitation to avoid deployment expectations mismatch.

# Testing

### Validation Approach
- Check that the runbook commands, IIS configuration, PowerPoint generator, and active script agree on filenames, service identity placeholders, log path, listener address, and port.
- Validate the documented local service smoke test, then document browser-side checks for authorized and unauthorized users and the maintenance endpoint boundary.
- Parse-check the PowerShell guide generator and inspect the regenerated deck/runbook for complete, consistent deployment phases; do not install or expose the service from this planning task.

### Key Scenarios
- The service starts at boot under the approved identity and the dashboard loads locally from `http://127.0.0.1:8765/`.
- An approved AD user reaches the HTTPS IIS URL; an unapproved account is denied.
- Port `8765` is not reachable remotely, IIS is the only network entry point, and `/api/action` returns `403` in viewer-only deployment.
- Logs, restart, port-conflict, IIS proxy, and rollback instructions let an operator diagnose common failures.

# Delivery Steps

### ✓ Step 1: Create the isolated deployment folder, runbook, and preflight checklist
The project has an isolated deployment package with a complete operator runbook, approved prerequisites, names, and a clear deployment sequence; the dashboard script remains untouched.
- Add `SYSTEM-Health-Dashboard-Deployment\SYSTEM-Health-Dashboard-Deployment-Runbook.md` as the detailed source of truth; identify the active SYSTEM script and distinguish legacy PC-named files as non-targets.
- Document the intended single-host architecture, ownership/approval prerequisites, service identity, approved NSSM package, AD viewer group, DNS/TLS inputs, required IIS modules, and firewall boundaries.
- Make each phase state required inputs, exact expected outcomes, and any organization-specific placeholder that an administrator must replace.

### ✓ Step 2: Document and validate local Windows service installation
An administrator can stage and run the dashboard as a loopback-only service, then confirm the local backend is healthy.
- Document protected install/log directories, least-privilege folder permissions, the exact `127.0.0.1:8765` URL reservation, and the NSSM configuration using the active script path and `-NoBrowser`.
- Include service identity/logon configuration, automatic start and recovery settings, and service control/log commands.
- Include a local smoke-test checklist and explain how to resolve a port conflict before IIS is configured, rather than silently targeting a different backend port.

### ✓ Step 3: Document secure IIS and AD publication
Approved AD users can reach the dashboard through the HTTPS IIS gateway while direct backend access and viewer maintenance actions remain blocked.
- Provide the IIS setup sequence for HTTPS binding, Windows Authentication, disabled Anonymous Authentication, URL Authorization for the approved AD group, URL Rewrite, and ARR proxy enablement.
- Include a copy-ready reverse-proxy configuration with the `/api/action` deny rule before the catch-all proxy rule, preserving the selected hostname and backend port.
- Document network restrictions and checks for allowed/denied AD users, remote port isolation, HTTPS trust, and a `403` maintenance-action response.

### ! Step 4: Synchronize the visual guide and operational handoff
The isolated deployment folder contains a presentation-ready quick-start matching the detailed runbook and giving operators a concise deployment overview and handoff checklist.
- Update `Create-PC-Health-Dashboard-Service-Guide.ps1` to align its phase titles, placeholders, service commands, IIS security rules, and runbook reference with the new runbook.
- Configure the generator to save `SYSTEM-Health-Dashboard-Deployment\SYSTEM-Health-Dashboard-Windows-Service-Guide.pptx`; leave existing root-level and legacy PC-branded presentations unchanged.
- Include operations, troubleshooting, rollback, and final handoff items; check the guide and runbook agree on filenames, paths, port, log location, and the single-host monitoring limitation.