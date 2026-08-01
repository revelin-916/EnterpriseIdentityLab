# Enterprise Identity Lab

A production-style Microsoft identity environment — hybrid Active Directory, Microsoft Entra ID, and Microsoft 365 — built, automated, secured, and documented the way an enterprise IT department would do it.

**Author:** Darren Woodard — Senior Identity & Access Engineer
**Background:** 10+ years of IAM and Microsoft 365 operations in federal enterprise environments (65,000+ user accounts). This lab recreates that operational experience in a demonstrable, version-controlled form.

---

## What this is

A fictional company — **Northwind Manufacturing** (650 employees, 6 offices) — implemented as a real hybrid identity environment:

```
Users → Active Directory (northwind.local) → Entra Connect → Entra ID → Microsoft 365
                                                                          ├─ Exchange Online
                                                                          ├─ Teams
                                                                          └─ SharePoint / OneDrive
```

The environment is deliberately imperfect: stale accounts, orphaned admins, nested and abandoned groups, mixed licensing. The tooling in this repo finds and fixes those problems — because that's what identity work actually is.

## What this is not

- Not a tutorial walkthrough. Design decisions are documented with rationale, risk, and rollback.
- Not fabricated production experience. Where lab constraints differ from production (e.g., `lastLogonTimestamp` cannot be backdated; sync agent on a DC), those limitations are called out explicitly.

---

## Repository map

| Folder | Contents |
|---|---|
| [`Documentation/`](Documentation/) | Architecture, naming standards, password policy, DR plan |
| [`PowerShell/EnterpriseIdentityTools/`](PowerShell/EnterpriseIdentityTools/) | Versioned PowerShell module — lifecycle automation, hygiene reporting, compliance checks |
| [`Automation/`](Automation/) | Environment build automation, incl. the Northwind seeding script |
| [`ConditionalAccess/`](ConditionalAccess/) | Conditional Access policy set, each documented consultant-style |
| [`SecurityBaseline/`](SecurityBaseline/) | Tiered admin model, break-glass accounts, gMSA, LAPS, JEA |
| [`SOPs/`](SOPs/) | Standard operating procedures written as internal IT documentation |
| [`IncidentResponse/`](IncidentResponse/) | Documented IR scenarios (privileged account compromise, phishing) |
| [`Reports/`](Reports/) | M365 health check, IAM dashboard output, license reporting |
| [`Diagrams/`](Diagrams/) | Architecture and flow diagrams (draw.io) |

## Highlights

- **`New-NorthwindEnvironment.ps1`** — reproducibly seeds ~300 users, 9 departments, 6 offices, realistic organizational mess, and real account lockouts. Fixed random seed: every rebuild produces the same environment.
- **`EnterpriseIdentityTools`** — a single disciplined module rather than scattered scripts: comment-based help, consistent parameters, pipeline support, Pester tests.
- **Documentation-first** — every policy and control ships with *why*, *risk*, *configuration*, *testing*, and *rollback*.

## Status

| Phase | Scope | Status |
|---|---|---|
| 1 | Lab build + Northwind seed | 🔨 In progress |
| 2 | Repo standards | 🔨 In progress |
| 3 | EnterpriseIdentityTools module | ⬜ Planned |
| 4 | SOPs | ⬜ Planned |
| 5 | Architecture diagrams | ⬜ Planned |
| 6 | Security hardening | ⬜ Planned |
| 7 | Consulting reports + IR scenarios | ⬜ Planned |

## Contact

- LinkedIn: [linkedin.com/in/darren-woodard-22733431](https://www.linkedin.com/in/darren-woodard-22733431)
