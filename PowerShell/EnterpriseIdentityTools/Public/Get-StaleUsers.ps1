function Get-StaleUsers {
<#
.SYNOPSIS
    Finds stale Active Directory user accounts.

.DESCRIPTION
    Identifies accounts that are candidates for review or disablement:
      - No logon within -DaysInactive days (lastLogonTimestamp)
      - Never logged on and older than -DaysInactive (whenCreated)
      - Currently locked out (optional, -IncludeLockedOut)

    LAB NOTE: lastLogonTimestamp cannot be backdated, so in a freshly seeded lab
    "stale" surfaces primarily via the never-logged-on path. In production the
    lastLogonTimestamp path dominates. Both are implemented; both are real patterns.

    lastLogonTimestamp is replicated with up to ~14 days of slack by design — this
    tool is for hygiene reporting, not forensic timelines.

.PARAMETER DaysInactive
    Inactivity threshold in days. Default: 90.

.PARAMETER SearchBase
    OU distinguished name to scope the search. Default: entire domain.

.PARAMETER IncludeDisabled
    Include already-disabled accounts (excluded by default).

.PARAMETER IncludeLockedOut
    Also return currently locked-out accounts, flagged as such.

.EXAMPLE
    Get-StaleUsers -DaysInactive 90 -SearchBase "OU=Northwind,DC=northwind,DC=local"

.EXAMPLE
    Get-StaleUsers | Export-Csv StaleUsers.csv -NoTypeInformation

.OUTPUTS
    PSCustomObject: SamAccountName, Name, Department, Enabled, LastLogonDate,
    WhenCreated, DaysSinceLogon, Reason
#>
    [CmdletBinding()]
    param(
        [ValidateRange(1, 3650)]
        [int]$DaysInactive = 90,

        [string]$SearchBase,

        [switch]$IncludeDisabled,

        [switch]$IncludeLockedOut
    )

    begin {
        Import-Module ActiveDirectory -ErrorAction Stop
        $cutoff = (Get-Date).AddDays(-$DaysInactive)
        $props  = 'lastLogonTimestamp', 'whenCreated', 'Department', 'Enabled', 'Description'
        $adParams = @{ Filter = '*'; Properties = $props }
        if ($SearchBase) { $adParams.SearchBase = $SearchBase }
    }

    process {
        $users = Get-ADUser @adParams
        if (-not $IncludeDisabled) { $users = $users | Where-Object Enabled }

        $results = foreach ($u in $users) {
            $lastLogon = if ($u.lastLogonTimestamp) {
                [datetime]::FromFileTime($u.lastLogonTimestamp)
            } else { $null }

            $reason = $null
            if ($lastLogon -and $lastLogon -lt $cutoff) {
                $reason = "No logon in $DaysInactive+ days"
            }
            elseif (-not $lastLogon -and $u.whenCreated -lt $cutoff) {
                $reason = "Never logged on (created $($u.whenCreated.ToString('yyyy-MM-dd')))"
            }

            if ($reason) {
                [PSCustomObject]@{
                    SamAccountName = $u.SamAccountName
                    Name           = $u.Name
                    Department     = $u.Department
                    Enabled        = $u.Enabled
                    LastLogonDate  = $lastLogon
                    WhenCreated    = $u.whenCreated
                    DaysSinceLogon = if ($lastLogon) { [int]((Get-Date) - $lastLogon).TotalDays } else { $null }
                    Reason         = $reason
                }
            }
        }

        if ($IncludeLockedOut) {
            $lockedParams = @{ LockedOut = $true; UsersOnly = $true }
            if ($SearchBase) { $lockedParams.SearchBase = $SearchBase }
            $locked = Search-ADAccount @lockedParams | ForEach-Object {
                [PSCustomObject]@{
                    SamAccountName = $_.SamAccountName
                    Name           = $_.Name
                    Department     = $null
                    Enabled        = $_.Enabled
                    LastLogonDate  = $_.LastLogonDate
                    WhenCreated    = $null
                    DaysSinceLogon = $null
                    Reason         = 'Currently locked out'
                }
            }
            $results = @($results) + @($locked)
        }

        $results | Sort-Object Reason, SamAccountName
    }
}
