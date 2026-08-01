# Changelog

## [0.1.0] - 2026-07-24
### Added
- Repository structure and README standards
- `Automation/New-NorthwindEnvironment.ps1` — reproducible environment seed
- `EnterpriseIdentityTools` module scaffold with `Get-StaleUsers`
- Naming standards documentation

## [0.2.0] - 2026-07-25
### Added
- `New-NewHire` — flagship hybrid provisioning: AD account to standard, group assignment,
  manager linkage, Entra sync-aware cloud licensing (Graph), Exchange Online mailbox via
  license, and structured JSONL audit logging. Honest hybrid handling: -WaitForSync / -SkipCloud.
- `Private/Write-AuditRecord.ps1` — append-only JSON audit helper.

## [0.3.0] - 2026-07-25
### Added
- `Disable-TerminatedUser` — hybrid offboarding with revoke-sessions-first ordering,
  AD disable + random password reset, group-membership capture and removal, optional
  mailbox hide/convert-to-shared, dated tombstone + move to Disabled OU, JSONL audit log.
  Switches: -PreserveGroups (legal hold), -SkipCloud, -MailboxAction.
