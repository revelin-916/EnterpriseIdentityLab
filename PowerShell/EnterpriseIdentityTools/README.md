# EnterpriseIdentityTools

## Overview
A single versioned PowerShell module for identity lifecycle automation and directory hygiene in a hybrid AD / Entra ID / Microsoft 365 environment. One module with consistent standards — not a folder of disconnected scripts.

## Problem
Enterprise identity operations are repetitive, error-prone, and audit-sensitive: onboarding, offboarding, stale-account cleanup, license reporting, MFA compliance. Done manually at scale, they produce inconsistency and risk.

## Solution
Cmdlets following shared conventions: comment-based help, `[CmdletBinding()]`, validated parameters, object output (pipe to `Export-Csv`, `Where-Object`, etc.), and explicit documentation of lab-vs-production differences.

## Requirements
- PowerShell 5.1+ (7.x recommended)
- ActiveDirectory module (RSAT)
- Microsoft Graph PowerShell SDK (cloud cmdlets, later phases)

## Installation
```powershell
git clone https://github.com/<your-github-username>/EnterpriseIdentityLab.git
Import-Module ./EnterpriseIdentityLab/PowerShell/EnterpriseIdentityTools
```

## Usage
```powershell
Get-StaleUsers -DaysInactive 90 -SearchBase "OU=Northwind,DC=northwind,DC=local" -IncludeLockedOut |
    Export-Csv StaleUsers.csv -NoTypeInformation
```

## Cmdlet roadmap (Phase 3)
| Cmdlet | Purpose | Status |
|---|---|---|
| `Get-StaleUsers` | Inactive / never-logged-on / locked accounts | ✅ 0.1.0 |
| `New-NewHire` | Full provisioning: AD → sync → license → groups → mailbox → audit log | ✅ 0.2.0 |
| `Disable-TerminatedUser` | Offboarding incl. session/token revocation | ✅ 0.3.0 |
| `Get-LockedAccounts` | Lockout report with source DC | ⬜ |
| `Find-OrphanedGroups` | Empty / abandoned / legacy groups | ⬜ |
| `Export-LicenseReport` | SKU utilization by department | ⬜ |
| `Test-MFACompliance` | Registration & method report | ⬜ |
| `Invoke-PasswordAudit` | Password age / policy report | ⬜ |
| `Export-GroupMembers` | Recursive membership export | ⬜ |

## Limitations
Lab constraint: `lastLogonTimestamp` cannot be backdated, so freshly seeded environments surface staleness via the never-logged-on path; production environments surface it via the timestamp path. Both are implemented.

## Future Improvements
Pester test coverage, PSScriptAnalyzer CI via GitHub Actions, PowerShell Gallery publishing.
