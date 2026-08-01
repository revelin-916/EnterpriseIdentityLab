function New-NewHire {
<#
.SYNOPSIS
    Provisions a new hire end-to-end in a hybrid AD / Entra ID / Microsoft 365 environment.

.DESCRIPTION
    Flagship lifecycle automation for the Enterprise Identity Lab. Mirrors real federal
    onboarding: create the on-prem AD account to standard, place it correctly, stamp the
    intended license, add role/department/office groups, link the manager, then — once the
    object has synced to Entra ID — set usage location, assign the M365 license (which
    provisions the Exchange Online mailbox), and write a structured audit record.

    HYBRID REALITY (documented on purpose, not hidden):
    In a hybrid environment you cannot cloud-license a user that hasn't synced yet. The
    on-prem object must replicate to Entra ID via Entra Connect before Graph can act on it.
    This function reflects that in two ways:
      - It stamps the intended SKU into extensionAttribute1 at creation (single source of
        truth, consumed here and by Export-LicenseReport).
      - The cloud phase either waits for sync (-WaitForSync) or is skipped and can be run
        later against the synced object (-SkipCloud). There is no honest way to "instantly"
        mailbox-enable a brand-new synced user; pretending otherwise would misrepresent how
        hybrid identity works.

.PARAMETER FirstName
    Given name.

.PARAMETER LastName
    Surname.

.PARAMETER Department
    One of the Northwind departments. Determines OU placement and SEC-<Dept> group.

.PARAMETER Office
    Office location. Determines SEC-Office-<Office> group.

.PARAMETER Title
    Job title.

.PARAMETER ManagerSam
    SamAccountName of the manager (must already exist).

.PARAMETER LicenseSku
    Friendly SKU name: E5, E3, F3, BusinessPremium. Stamped to extensionAttribute1 and
    resolved to a tenant SkuId during the cloud phase.

.PARAMETER AdditionalGroups
    Extra security groups to add beyond the automatic department/office groups.

.PARAMETER UsageLocation
    ISO 3166 country code for license assignment. Default: US.

.PARAMETER WaitForSync
    After creating the AD object, trigger an Entra Connect delta sync and poll Graph until
    the user appears (or -SyncTimeoutMinutes elapses), then run the cloud phase.

.PARAMETER SkipCloud
    Create the on-prem object only. Cloud licensing/mailbox is left for a later run.

.PARAMETER SyncTimeoutMinutes
    Max minutes to wait for the object to appear in Entra ID. Default: 15.

.PARAMETER AuditLogPath
    Path for the JSON audit record. Default: ./Reports/output/newhire-audit.jsonl

.EXAMPLE
    New-NewHire -FirstName Ada -LastName Nkemelu -Department Engineering -Office 'Baltimore' `
        -Title 'Process Engineer' -ManagerSam jsmith -LicenseSku E5 -WaitForSync

.EXAMPLE
    # On-prem only; license later once sync completes
    New-NewHire -FirstName Ravi -LastName Patel -Department Finance -Office 'Pittsburgh' `
        -Title Accountant -ManagerSam kwatson -LicenseSku BusinessPremium -SkipCloud

.NOTES
    Requires: ActiveDirectory module (creation) and Microsoft.Graph.Users +
    Microsoft.Graph.Identity.DirectoryManagement (cloud phase, connect first with
    Connect-MgGraph -Scopes 'User.ReadWrite.All','Organization.Read.All').
    Entra Connect sync trigger uses the ADSync module on the sync server; if unavailable,
    the function falls back to waiting for the next scheduled sync cycle.
#>
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][string]$FirstName,
        [Parameter(Mandatory)][string]$LastName,
        [Parameter(Mandatory)]
        [ValidateSet('IT','Engineering','Finance','HR','Sales','Operations','Legal','HelpDesk','Executive')]
        [string]$Department,
        [Parameter(Mandatory)][string]$Office,
        [Parameter(Mandatory)][string]$Title,
        [Parameter(Mandatory)][string]$ManagerSam,

        [ValidateSet('E5','E3','F3','BusinessPremium')]
        [string]$LicenseSku = 'E3',

        [string[]]$AdditionalGroups,
        [string]$UsageLocation = 'US',

        [switch]$WaitForSync,
        [switch]$SkipCloud,
        [ValidateRange(1,60)][int]$SyncTimeoutMinutes = 15,

        [string]$AuditLogPath = './Reports/output/newhire-audit.jsonl'
    )

    begin {
        Import-Module ActiveDirectory -ErrorAction Stop
        $domain    = Get-ADDomain
        $domainDNS = $domain.DNSRoot
        $rootOU    = "OU=Northwind,$($domain.DistinguishedName)"

        # Friendly SKU -> SkuPartNumber (GUID resolved at runtime per tenant)
        $skuMap = @{
            E5              = 'SPE_E5'
            E3              = 'SPE_E3'
            F3              = 'SPE_F1'          # Microsoft 365 F3
            BusinessPremium = 'SPB'
        }

        # Structured audit trail — every step recorded, success or failure
        $audit = [ordered]@{
            timestamp = (Get-Date).ToString('o')
            action    = 'New-NewHire'
            actor     = "$env:USERDOMAIN\$env:USERNAME"
            target    = $null
            steps     = [System.Collections.Generic.List[object]]::new()
            result    = 'incomplete'
        }
        function Add-Step($name, $status, $detail) {
            $audit.steps.Add([ordered]@{ step = $name; status = $status; detail = "$detail" })
            $color = switch ($status) { 'ok' {'Green'} 'skip' {'DarkGray'} default {'Yellow'} }
            Write-Host ("  [{0,-4}] {1} {2}" -f $status.ToUpper(), $name, $detail) -ForegroundColor $color
        }
    }

    process {
        # --- Resolve unique SamAccountName per naming standard: first initial + surname ---
        $base = ("{0}{1}" -f $FirstName.Substring(0,1), $LastName).ToLower() -replace '[^a-z0-9]'
        $sam = $base; $i = 1
        while (Get-ADUser -Filter "SamAccountName -eq '$sam'" -ErrorAction SilentlyContinue) {
            $sam = "$base$i"; $i++
        }
        $upn = "$sam@$domainDNS"
        $audit.target = $upn

        Write-Host "Provisioning $FirstName $LastName ($sam)" -ForegroundColor Cyan

        # --- Validate manager exists before we create anything ---
        $mgr = Get-ADUser -Filter "SamAccountName -eq '$ManagerSam'" -ErrorAction SilentlyContinue
        if (-not $mgr) {
            Add-Step 'validate-manager' 'fail' "Manager '$ManagerSam' not found — aborting"
            $audit.result = 'failed'
            Write-AuditRecord $audit $AuditLogPath
            throw "Manager '$ManagerSam' not found."
        }

        if (-not $PSCmdlet.ShouldProcess($upn, "Create hybrid new hire ($Department / $LicenseSku)")) {
            return
        }

        # --- 1. Create AD user ---
        $deptOU = "OU=$Department,OU=Users,$rootOU"
        $pw = ConvertTo-SecureString ([System.Web.Security.Membership]::GeneratePassword(16,4)) -AsPlainText -Force
        try {
            New-ADUser -Name "$FirstName $LastName" -GivenName $FirstName -Surname $LastName `
                -SamAccountName $sam -UserPrincipalName $upn -Path $deptOU `
                -Department $Department -Title $Title -Company 'Northwind Manufacturing' `
                -Office $Office -Manager $mgr `
                -OtherAttributes @{ extensionAttribute1 = $skuMap[$LicenseSku] } `
                -AccountPassword $pw -Enabled $true -ChangePasswordAtLogon $true
            Add-Step 'create-aduser' 'ok' $upn
        } catch {
            Add-Step 'create-aduser' 'fail' $_.Exception.Message
            $audit.result = 'failed'; Write-AuditRecord $audit $AuditLogPath; throw
        }

        # --- 2. Group assignment (department + office automatic, plus any extras) ---
        $groups = @("SEC-$Department", "SEC-Office-$($Office -replace ' ','')") + ($AdditionalGroups ?? @())
        foreach ($g in $groups) {
            try {
                Add-ADGroupMember -Identity $g -Members $sam -ErrorAction Stop
                Add-Step 'add-group' 'ok' $g
            } catch {
                Add-Step 'add-group' 'warn' "$g — $($_.Exception.Message)"
            }
        }

        # --- 3. Cloud phase (license + mailbox) ---
        if ($SkipCloud) {
            Add-Step 'cloud-phase' 'skip' 'SkipCloud set — license/mailbox deferred until after sync'
            $audit.result = 'onprem-only'
            Write-AuditRecord $audit $AuditLogPath
            Write-Host "On-prem provisioning complete. Run the cloud phase after Entra sync." -ForegroundColor Cyan
            return [PSCustomObject]@{ SamAccountName=$sam; UserPrincipalName=$upn; Stage='OnPremOnly' }
        }

        # 3a. Get the object into Entra ID
        if ($WaitForSync) {
            try {
                if (Get-Module -ListAvailable ADSync) {
                    Import-Module ADSync
                    Start-ADSyncSyncCycle -PolicyType Delta | Out-Null
                    Add-Step 'trigger-sync' 'ok' 'Delta sync started'
                } else {
                    Add-Step 'trigger-sync' 'warn' 'ADSync module not on this host — waiting for scheduled cycle'
                }
            } catch { Add-Step 'trigger-sync' 'warn' $_.Exception.Message }
        }

        # 3b. Poll Graph for the synced user
        $mgUser = $null
        $deadline = (Get-Date).AddMinutes($SyncTimeoutMinutes)
        do {
            try { $mgUser = Get-MgUser -UserId $upn -ErrorAction Stop } catch { Start-Sleep 30 }
        } while (-not $mgUser -and (Get-Date) -lt $deadline)

        if (-not $mgUser) {
            Add-Step 'await-sync' 'warn' "Not visible in Entra ID within $SyncTimeoutMinutes min — re-run cloud phase later"
            $audit.result = 'onprem-synced-pending'
            Write-AuditRecord $audit $AuditLogPath
            return [PSCustomObject]@{ SamAccountName=$sam; UserPrincipalName=$upn; Stage='SyncPending' }
        }
        Add-Step 'await-sync' 'ok' "Object present in Entra ID ($($mgUser.Id))"

        # 3c. Usage location (required before licensing)
        try {
            Update-MgUser -UserId $mgUser.Id -UsageLocation $UsageLocation
            Add-Step 'usage-location' 'ok' $UsageLocation
        } catch { Add-Step 'usage-location' 'fail' $_.Exception.Message }

        # 3d. Resolve SKU GUID from the tenant and assign (mailbox provisions from the EXO plan)
        try {
            $part = $skuMap[$LicenseSku]
            $tenantSku = Get-MgSubscribedSku -All | Where-Object SkuPartNumber -eq $part
            if (-not $tenantSku) { throw "SKU $part not present/available in tenant" }
            $avail = $tenantSku.PrepaidUnits.Enabled - $tenantSku.ConsumedUnits
            if ($avail -le 0) { throw "No available seats for $part ($($tenantSku.ConsumedUnits)/$($tenantSku.PrepaidUnits.Enabled) used)" }

            Set-MgUserLicense -UserId $mgUser.Id -AddLicenses @(@{ SkuId = $tenantSku.SkuId }) -RemoveLicenses @()
            Add-Step 'assign-license' 'ok' "$LicenseSku ($part), $($avail-1) seats remaining"
            Add-Step 'mailbox' 'ok' 'Exchange Online mailbox provisions from license (async, minutes)'
        } catch {
            Add-Step 'assign-license' 'fail' $_.Exception.Message
        }

        $audit.result = if ($audit.steps.status -contains 'fail') { 'completed-with-errors' } else { 'success' }
        Write-AuditRecord $audit $AuditLogPath

        [PSCustomObject]@{
            SamAccountName    = $sam
            UserPrincipalName = $upn
            EntraId           = $mgUser.Id
            License           = $LicenseSku
            Groups            = $groups
            Stage             = 'Complete'
            Result            = $audit.result
        }
    }
}

