function Disable-TerminatedUser {
<#
.SYNOPSIS
    Offboards a terminated user across the hybrid AD / Entra ID / Microsoft 365 estate.

.DESCRIPTION
    The security-critical half of identity lifecycle. Termination is not "disable the account
    and move on" — a disabled account with live refresh tokens can still act for up to an hour.
    This function performs offboarding in the order that actually contains access:

      1. Revoke Entra ID sessions/refresh tokens FIRST  (kills active cloud access now)
      2. Disable the on-prem AD account                 (blocks new Kerberos/NTLM auth)
      3. Reset the password to a random value           (defeats cached-cred reuse)
      4. Remove group memberships                       (strips entitlements; captured to audit)
      5. Hide from GAL / convert mailbox intent         (optional, -MailboxAction)
      6. Move to the Disabled OU with a dated tombstone (retention + reversibility)
      7. Cancel Entra sync opt-out is NOT done          (object must keep syncing so cloud
                                                          stays disabled — see notes)

    Everything is logged to an append-only JSON audit record, including the group list removed,
    so the action is fully reversible and auditable.

.PARAMETER SamAccountName
    The account to offboard.

.PARAMETER Reason
    Free-text termination reason, written to the account description and audit log.

.PARAMETER MailboxAction
    None (default), HideFromGAL, or ConvertToShared. Shared conversion requires the mailbox
    and an Exchange Online session; if unavailable the step is logged as a warning, not failed.

.PARAMETER PreserveGroups
    Skip group removal (some orgs retain membership for legal-hold/audit and strip later).
    The current membership is still captured to the audit record either way.

.PARAMETER SkipCloud
    On-prem actions only. Use when Graph isn't connected; cloud revocation is deferred.

.PARAMETER AuditLogPath
    Path for the JSON audit record. Default: ./Reports/output/termination-audit.jsonl

.EXAMPLE
    Disable-TerminatedUser -SamAccountName jsmith -Reason 'Voluntary resignation 2026-07-25' -MailboxAction ConvertToShared

.EXAMPLE
    # Incident-driven: revoke everything immediately, keep groups for investigation
    Disable-TerminatedUser -SamAccountName adm.orphan1 -Reason 'Security incident INC-4471' -PreserveGroups

.NOTES
    Requires: ActiveDirectory module. Cloud phase: Microsoft.Graph.Users
    (Revoke-MgUserSignInSession, Update-MgUser). ConvertToShared additionally needs
    ExchangeOnlineManagement (Set-Mailbox). Connect Graph with:
    Connect-MgGraph -Scopes 'User.ReadWrite.All'

    WHY REVOKE BEFORE DISABLE: disabling AD stops *new* authentication, but existing Entra
    refresh/access tokens remain valid until expiry (access tokens ~60-90 min). Revoking
    sessions first invalidates them immediately, closing the window an attacker or departing
    insider could use. This ordering is the whole point of the function.
#>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)]
        [string]$SamAccountName,

        [Parameter(Mandatory)]
        [string]$Reason,

        [ValidateSet('None','HideFromGAL','ConvertToShared')]
        [string]$MailboxAction = 'None',

        [switch]$PreserveGroups,
        [switch]$SkipCloud,

        [string]$AuditLogPath = './Reports/output/termination-audit.jsonl'
    )

    begin {
        Import-Module ActiveDirectory -ErrorAction Stop
        $domain = Get-ADDomain
        $rootOU = "OU=Northwind,$($domain.DistinguishedName)"
        $disabledOU = "OU=Disabled,$rootOU"
    }

    process {
        $user = Get-ADUser -Filter "SamAccountName -eq '$SamAccountName'" -Properties MemberOf, UserPrincipalName, Enabled -ErrorAction SilentlyContinue
        if (-not $user) { Write-Error "User '$SamAccountName' not found."; return }
        $upn = $user.UserPrincipalName

        $audit = [ordered]@{
            timestamp = (Get-Date).ToString('o')
            action    = 'Disable-TerminatedUser'
            actor     = "$env:USERDOMAIN\$env:USERNAME"
            target    = $upn
            reason    = $Reason
            steps     = [System.Collections.Generic.List[object]]::new()
            groupsRemoved = @()
            result    = 'incomplete'
        }
        function Add-Step($name,$status,$detail){
            $audit.steps.Add([ordered]@{ step=$name; status=$status; detail="$detail" })
            $c = switch($status){'ok'{'Green'}'skip'{'DarkGray'}'fail'{'Red'}default{'Yellow'}}
            Write-Host ("  [{0,-4}] {1} {2}" -f $status.ToUpper(),$name,$detail) -ForegroundColor $c
        }

        if (-not $PSCmdlet.ShouldProcess($upn, "Offboard terminated user")) { return }
        Write-Host "Offboarding $upn — $Reason" -ForegroundColor Cyan

        # --- 1. Revoke cloud sessions FIRST (this is the point of the ordering) ---
        if ($SkipCloud) {
            Add-Step 'revoke-sessions' 'skip' 'SkipCloud set — revoke in Entra manually/later'
        } else {
            try {
                $mgUser = Get-MgUser -UserId $upn -ErrorAction Stop
                Revoke-MgUserSignInSession -UserId $mgUser.Id -ErrorAction Stop | Out-Null
                Add-Step 'revoke-sessions' 'ok' 'Refresh/session tokens invalidated in Entra ID'
            } catch {
                Add-Step 'revoke-sessions' 'fail' $_.Exception.Message
            }
        }

        # --- 2. Disable AD account ---
        try { Disable-ADAccount -Identity $user; Add-Step 'disable-ad' 'ok' 'AD account disabled' }
        catch { Add-Step 'disable-ad' 'fail' $_.Exception.Message }

        # --- 3. Reset password to random (defeat cached-cred reuse) ---
        try {
            $pw = ConvertTo-SecureString ([System.Web.Security.Membership]::GeneratePassword(24,6)) -AsPlainText -Force
            Set-ADAccountPassword -Identity $user -Reset -NewPassword $pw
            Add-Step 'reset-password' 'ok' 'Randomized (not recorded)'
        } catch { Add-Step 'reset-password' 'warn' $_.Exception.Message }

        # --- 4. Capture then remove group memberships ---
        $groupNames = @($user.MemberOf | ForEach-Object { (Get-ADGroup $_).Name })
        $audit.groupsRemoved = $groupNames
        if ($PreserveGroups) {
            Add-Step 'remove-groups' 'skip' "Preserved $($groupNames.Count) groups (captured to audit)"
        } else {
            foreach ($dn in $user.MemberOf) {
                try { Remove-ADGroupMember -Identity $dn -Members $user -Confirm:$false -ErrorAction Stop }
                catch { Add-Step 'remove-group' 'warn' "$((Get-ADGroup $dn).Name) — $($_.Exception.Message)" }
            }
            Add-Step 'remove-groups' 'ok' "Removed $($groupNames.Count) group(s)"
        }

        # --- 5. Mailbox action (optional) ---
        switch ($MailboxAction) {
            'None' { Add-Step 'mailbox' 'skip' 'No mailbox action requested' }
            'HideFromGAL' {
                if ($SkipCloud) { Add-Step 'mailbox' 'skip' 'SkipCloud'; break }
                try {
                    Set-ADUser -Identity $user -Replace @{ msExchHideFromAddressLists = $true } -ErrorAction Stop
                    Add-Step 'mailbox' 'ok' 'Hidden from GAL (on-prem attribute; syncs to EXO)'
                } catch { Add-Step 'mailbox' 'warn' "Hide-from-GAL attribute not present — $($_.Exception.Message)" }
            }
            'ConvertToShared' {
                if ($SkipCloud) { Add-Step 'mailbox' 'skip' 'SkipCloud'; break }
                if (Get-Command Set-Mailbox -ErrorAction SilentlyContinue) {
                    try { Set-Mailbox -Identity $upn -Type Shared -ErrorAction Stop
                          Add-Step 'mailbox' 'ok' 'Converted to shared (license can be reclaimed)' }
                    catch { Add-Step 'mailbox' 'warn' $_.Exception.Message }
                } else {
                    Add-Step 'mailbox' 'warn' 'ExchangeOnlineManagement not connected — convert manually'
                }
            }
        }

        # --- 6. Tombstone description + move to Disabled OU ---
        try {
            Set-ADUser -Identity $user -Description "TERMINATED $((Get-Date).ToString('yyyy-MM-dd')) — $Reason"
            if (($user.DistinguishedName -notlike "*$disabledOU") ) {
                Move-ADObject -Identity $user.DistinguishedName -TargetPath $disabledOU -ErrorAction Stop
            }
            Add-Step 'move-ou' 'ok' 'Tombstoned and moved to Disabled OU'
        } catch { Add-Step 'move-ou' 'warn' $_.Exception.Message }

        $audit.result = if ($audit.steps.status -contains 'fail') { 'completed-with-errors' } else { 'success' }
        Write-AuditRecord $audit $AuditLogPath

        [PSCustomObject]@{
            SamAccountName = $SamAccountName
            UserPrincipalName = $upn
            GroupsRemoved  = if ($PreserveGroups) { 0 } else { $groupNames.Count }
            MailboxAction  = $MailboxAction
            Result         = $audit.result
        }
    }
}
