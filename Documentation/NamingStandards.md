# Naming Standards — Northwind Manufacturing

Applied consistently by `New-NorthwindEnvironment.ps1` and all module tooling.

## Accounts
| Type | Pattern | Example |
|---|---|---|
| Standard user | first initial + surname, lowercase | `jsmith` |
| Collision | append increment | `jsmith1` |
| Privileged (tiered) | `adm.` prefix + role/owner | `adm.t0-dwoodard` |
| Service account | `svc-` + system | `svc-sql01` |
| gMSA (Phase 6) | `gmsa-` + system | `gmsa-backup` |
| Break-glass | `bg-` + sequence, excluded from CA | `bg-emergency01` |

## Groups
| Type | Pattern | Example |
|---|---|---|
| Security | `SEC-` + scope | `SEC-Finance`, `SEC-Office-Baltimore` |
| Distribution | `DL-` + purpose | `DL-CompanyNews` |
| Legacy (flagged for cleanup) | `LEGACY-` prefix | `LEGACY-VPN-Old` |

## Computers
`<OFFICE 4-char>-WS<###>` for workstations (`HARP-WS001`), `-SRV` for servers.

## OUs
Single `Northwind` root OU: `Users/<Dept>`, `Groups`, `Computers/<Office>`, `ServiceAccounts`, `Admins`, `Disabled`. Terminated accounts move to `Disabled` with a dated description before eventual deletion per retention policy.

## Attributes
`extensionAttribute1` = intended M365 SKU (`E5`, `E3`, `F3`, `BusinessPremium`) — consumed by licensing automation once Entra sync is live.
