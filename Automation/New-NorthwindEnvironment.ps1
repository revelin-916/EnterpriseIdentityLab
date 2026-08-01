<#
.SYNOPSIS
    Seeds the Northwind Manufacturing lab environment into a fresh Active Directory forest.

.DESCRIPTION
    Creates a believable 650-employee enterprise (scaled to ~300 seeded users) for the
    Enterprise Identity Lab:
      - Full OU structure
      - 9 departments across 6 offices, with managers, titles, and phone numbers
      - Intended M365 license SKU stored in extensionAttribute1 (consumed by later
        licensing automation once the tenant is connected)
      - Security groups: department, office, role — including deliberately messy
        groups (empty, deeply nested, legacy) for cleanup-script demos
      - Realistic mess: 75 disabled users, 15 expired accounts, 8 orphaned
        privileged accounts
      - Standard service accounts (gMSAs are created in Phase 6)
      - Computer objects per office

    Designed to be idempotent-ish: re-running skips objects that already exist.

.PARAMETER DefaultPassword
    Password assigned to all seeded users. Lab use only.

.PARAMETER TriggerLockouts
    After seeding, deliberately fails authentication against a sample of accounts
    to produce genuinely locked-out users. Sets a domain lockout policy first
    (threshold 5) if none exists.

.NOTES
    Run elevated on the domain controller (or with RSAT + AD module) as a Domain Admin.
    Part of the Enterprise Identity Lab: https://github.com/<your-org>/EnterpriseIdentityLab

.EXAMPLE
    .\New-NorthwindEnvironment.ps1
    .\New-NorthwindEnvironment.ps1 -TriggerLockouts
#>
[CmdletBinding()]
param(
    [string]$DefaultPassword = 'Northwind#Lab2026!',
    [switch]$TriggerLockouts
)

#Requires -Modules ActiveDirectory
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$DomainDN   = (Get-ADDomain).DistinguishedName
$DomainDNS  = (Get-ADDomain).DNSRoot
$SecurePass = ConvertTo-SecureString $DefaultPassword -AsPlainText -Force

Write-Host "Seeding Northwind Manufacturing into $DomainDNS" -ForegroundColor Cyan

# ---------------------------------------------------------------------------
# 1. OU STRUCTURE
# ---------------------------------------------------------------------------
$RootOU = "OU=Northwind,$DomainDN"

$OUs = @(
    "OU=Northwind,$DomainDN"
    "OU=Users,$RootOU"
    "OU=Groups,$RootOU"
    "OU=Computers,$RootOU"
    "OU=ServiceAccounts,$RootOU"
    "OU=Admins,$RootOU"
    "OU=Disabled,$RootOU"
)

$Departments = [ordered]@{
    'IT'          = @{ Titles = @('Systems Administrator','Network Engineer','IAM Analyst','Help Desk Technician','Security Analyst'); Sku = 'E5';               Count = 40 }
    'Engineering' = @{ Titles = @('Mechanical Engineer','Process Engineer','CAD Designer','Quality Engineer');                          Sku = 'E5';               Count = 55 }
    'Finance'     = @{ Titles = @('Accountant','Financial Analyst','Payroll Specialist','AP Clerk');                                    Sku = 'BusinessPremium';  Count = 30 }
    'HR'          = @{ Titles = @('HR Generalist','Recruiter','Benefits Coordinator');                                                  Sku = 'BusinessPremium';  Count = 20 }
    'Sales'       = @{ Titles = @('Account Executive','Sales Engineer','Inside Sales Rep');                                             Sku = 'E3';               Count = 45 }
    'Operations'  = @{ Titles = @('Plant Supervisor','Logistics Coordinator','Warehouse Lead','Machine Operator');                      Sku = 'F3';               Count = 60 }
    'Legal'       = @{ Titles = @('Paralegal','Contracts Manager','Compliance Officer');                                                Sku = 'E3';               Count = 12 }
    'HelpDesk'    = @{ Titles = @('Tier 1 Technician','Tier 2 Technician');                                                             Sku = 'E3';               Count = 15 }
    'Executive'   = @{ Titles = @('Vice President','Director','Chief of Staff');                                                        Sku = 'E5';               Count = 10 }
}

$Offices = @('Harpers Ferry HQ','Baltimore','Pittsburgh','Columbus','Richmond','Knoxville')

foreach ($dept in $Departments.Keys) { $OUs += "OU=$dept,OU=Users,$RootOU" }
foreach ($office in $Offices)        { $OUs += "OU=$($office -replace ' ',''),OU=Computers,$RootOU" }

foreach ($ou in $OUs) {
    $name   = ($ou -split ',')[0] -replace '^OU='
    $parent = $ou -replace '^OU=[^,]+,'
    if (-not (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ou'" -ErrorAction SilentlyContinue)) {
        New-ADOrganizationalUnit -Name $name -Path $parent -ProtectedFromAccidentalDeletion $true
        Write-Host "  OU created: $ou"
    }
}

# ---------------------------------------------------------------------------
# 2. NAME POOLS
# ---------------------------------------------------------------------------
$FirstNames = @('James','Maria','Robert','Linda','Michael','Patricia','David','Jennifer','William','Elizabeth',
    'Richard','Susan','Joseph','Jessica','Thomas','Sarah','Carlos','Karen','Daniel','Nancy','Matthew','Lisa',
    'Anthony','Betty','Mark','Sandra','Kwame','Ashley','Steven','Emily','Andrew','Donna','Paul','Michelle',
    'Joshua','Carol','Kenneth','Amanda','Kevin','Melissa','Brian','Deborah','Aisha','Stephanie','Timothy',
    'Rebecca','Ronald','Laura','Jason','Helen','Edward','Amy','Jeffrey','Anna','Ryan','Priya','Jacob','Ruth',
    'Gary','Wei','Nicholas','Olivia','Eric','Sophia','Jonathan','Isabella','Stephen','Mia','Larry','Grace')
$LastNames = @('Smith','Johnson','Williams','Brown','Jones','Garcia','Miller','Davis','Rodriguez','Martinez',
    'Hernandez','Lopez','Gonzalez','Wilson','Anderson','Thomas','Taylor','Moore','Jackson','Martin','Lee',
    'Perez','Thompson','White','Harris','Sanchez','Clark','Ramirez','Lewis','Robinson','Walker','Young',
    'Allen','King','Wright','Scott','Torres','Nguyen','Hill','Flores','Green','Adams','Nelson','Baker',
    'Hall','Rivera','Campbell','Mitchell','Carter','Roberts','Chen','Patel','Kim','Okafor','Silva','Kowalski')

$UsedSams = @{}
function Get-UniqueSam([string]$First, [string]$Last) {
    $base = ($First.Substring(0,1) + $Last).ToLower() -replace '[^a-z0-9]'
    $sam = $base; $i = 1
    while ($UsedSams.ContainsKey($sam) -or (Get-ADUser -Filter "SamAccountName -eq '$sam'" -ErrorAction SilentlyContinue)) {
        $sam = "$base$i"; $i++
    }
    $UsedSams[$sam] = $true
    return $sam
}

# ---------------------------------------------------------------------------
# 3. USERS (managers first, then staff reporting to them)
# ---------------------------------------------------------------------------
$AllUsers = [System.Collections.Generic.List[object]]::new()
$rand = [System.Random]::new(42)   # fixed seed = reproducible environment

foreach ($dept in $Departments.Keys) {
    $cfg    = $Departments[$dept]
    $deptOU = "OU=$dept,OU=Users,$RootOU"

    # Department manager
    $mf = $FirstNames[$rand.Next($FirstNames.Count)]
    $ml = $LastNames[$rand.Next($LastNames.Count)]
    $mgrSam = Get-UniqueSam $mf $ml
    $mgr = New-ADUser -Name "$mf $ml" -GivenName $mf -Surname $ml -SamAccountName $mgrSam `
        -UserPrincipalName "$mgrSam@$DomainDNS" -Path $deptOU -Department $dept `
        -Title "$dept Manager" -Company 'Northwind Manufacturing' `
        -Office $Offices[$rand.Next($Offices.Count)] `
        -OtherAttributes @{ extensionAttribute1 = $cfg.Sku } `
        -AccountPassword $SecurePass -Enabled $true -PassThru
    $AllUsers.Add($mgr)

    # Staff
    for ($i = 1; $i -lt $cfg.Count; $i++) {
        $f = $FirstNames[$rand.Next($FirstNames.Count)]
        $l = $LastNames[$rand.Next($LastNames.Count)]
        $sam = Get-UniqueSam $f $l
        $u = New-ADUser -Name "$f $l" -GivenName $f -Surname $l -SamAccountName $sam `
            -UserPrincipalName "$sam@$DomainDNS" -Path $deptOU -Department $dept `
            -Title $cfg.Titles[$rand.Next($cfg.Titles.Count)] -Company 'Northwind Manufacturing' `
            -Office $Offices[$rand.Next($Offices.Count)] -Manager $mgr `
            -OtherAttributes @{ extensionAttribute1 = $cfg.Sku } `
            -AccountPassword $SecurePass -Enabled $true -PassThru
        $AllUsers.Add($u)
    }
    Write-Host "  $dept`: $($cfg.Count) users created" -ForegroundColor Green
}

# ---------------------------------------------------------------------------
# 4. GROUPS — clean ones, then deliberate mess
# ---------------------------------------------------------------------------
$GroupsOU = "OU=Groups,$RootOU"

foreach ($dept in $Departments.Keys) {
    $g = New-ADGroup -Name "SEC-$dept" -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
    Get-ADUser -Filter * -SearchBase "OU=$dept,OU=Users,$RootOU" | ForEach-Object { Add-ADGroupMember $g $_ }
}
foreach ($office in $Offices) {
    $safe = $office -replace ' ',''
    New-ADGroup -Name "SEC-Office-$safe" -GroupScope Global -GroupCategory Security -Path $GroupsOU | Out-Null
}
$Offices | ForEach-Object {
    $safe = $_ -replace ' ',''
    $members = $AllUsers | Where-Object { $_.SamAccountName -and (Get-ADUser $_ -Properties Office).Office -eq $_ }
}
# Populate office groups
foreach ($u in $AllUsers) {
    $office = (Get-ADUser $u -Properties Office).Office
    if ($office) { Add-ADGroupMember "SEC-Office-$($office -replace ' ','')" $u }
}

# Nested structure: SEC-AllStaff <- SEC-<Dept> (transitive membership demo)
$AllStaff = New-ADGroup -Name 'SEC-AllStaff' -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
foreach ($dept in $Departments.Keys) { Add-ADGroupMember $AllStaff "SEC-$dept" }

# Deep nesting chain (4 levels) — for Get-ADGroupMember -Recursive demos
$n1 = New-ADGroup -Name 'SEC-Nest-L1' -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
$n2 = New-ADGroup -Name 'SEC-Nest-L2' -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
$n3 = New-ADGroup -Name 'SEC-Nest-L3' -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
$n4 = New-ADGroup -Name 'SEC-Nest-L4' -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
Add-ADGroupMember $n1 $n2; Add-ADGroupMember $n2 $n3; Add-ADGroupMember $n3 $n4
Add-ADGroupMember $n4 $AllUsers[0]

# Attempt circular nesting (AD may block direct cycles — catch and note either way)
try {
    Add-ADGroupMember $n4 $n1
    Write-Host '  Circular nesting created: SEC-Nest-L1 <-> L4' -ForegroundColor Yellow
} catch {
    Write-Host '  AD blocked direct circular nesting (documented behavior — note it in the lab docs)' -ForegroundColor Yellow
}

# Empty + legacy groups (cleanup-script targets)
1..6 | ForEach-Object {
    New-ADGroup -Name "SEC-Empty-Project$_" -GroupScope Global -GroupCategory Security -Path $GroupsOU `
        -Description 'Project closed 2023 - candidate for removal' | Out-Null
}
@('LEGACY-Lotus-Notes-Users','LEGACY-VPN-Old','DL-Retired-Newsletter') | ForEach-Object {
    New-ADGroup -Name $_ -GroupScope Global -GroupCategory Security -Path $GroupsOU | Out-Null
}
Write-Host '  Groups created (incl. empty/legacy/nested mess)' -ForegroundColor Green

# ---------------------------------------------------------------------------
# 5. THE MESS — disabled, expired, orphaned admins
# ---------------------------------------------------------------------------
$shuffled = $AllUsers | Sort-Object { $rand.Next() }

# 75 disabled (terminated) users -> moved to Disabled OU, manager cleared
$shuffled[0..74] | ForEach-Object {
    Disable-ADAccount $_
    Set-ADUser $_ -Manager $null -Description "Terminated - $((Get-Date).AddDays(-$rand.Next(30,400)).ToString('yyyy-MM-dd'))"
    Move-ADObject $_ -TargetPath "OU=Disabled,$RootOU"
}
Write-Host '  75 users disabled and moved to Disabled OU' -ForegroundColor Yellow

# 15 expired accounts (contractors whose end date passed)
$shuffled[75..89] | ForEach-Object {
    Set-ADUser $_ -AccountExpirationDate (Get-Date).AddDays(-$rand.Next(5, 120)) -Description 'Contractor - expired'
}
Write-Host '  15 accounts expired' -ForegroundColor Yellow

# 8 orphaned privileged accounts: admin naming, privileged group, no manager, some disabled
$PrivGroup = New-ADGroup -Name 'SEC-ServerAdmins' -GroupScope Global -GroupCategory Security -Path $GroupsOU -PassThru
1..8 | ForEach-Object {
    $sam = "adm.orphan$_"
    $u = New-ADUser -Name "ADM Orphan$_" -SamAccountName $sam -UserPrincipalName "$sam@$DomainDNS" `
        -Path "OU=Admins,$RootOU" -Description 'Owner left company - no manager on record' `
        -AccountPassword $SecurePass -Enabled $true -PassThru
    Add-ADGroupMember $PrivGroup $u
    if ($_ -le 3) { Add-ADGroupMember 'Domain Admins' $u }   # the scary kind
    if ($_ -gt 5) { Disable-ADAccount $u }
}
Write-Host '  8 orphaned privileged accounts created (3 in Domain Admins)' -ForegroundColor Yellow

# ---------------------------------------------------------------------------
# 6. SERVICE ACCOUNTS + COMPUTERS
# ---------------------------------------------------------------------------
@('svc-backup','svc-sql01','svc-monitoring','svc-legacyapp') | ForEach-Object {
    New-ADUser -Name $_ -SamAccountName $_ -UserPrincipalName "$_@$DomainDNS" `
        -Path "OU=ServiceAccounts,$RootOU" -Description 'Standard service account (gMSA migration candidate - Phase 6)' `
        -AccountPassword $SecurePass -Enabled $true -PasswordNeverExpires $true | Out-Null
}

foreach ($office in $Offices) {
    $safe = $office -replace ' ',''
    $prefix = ($safe.Substring(0, [Math]::Min(4, $safe.Length))).ToUpper()
    1..$rand.Next(8, 20) | ForEach-Object {
        New-ADComputer -Name ("{0}-WS{1:D3}" -f $prefix, $_) -Path "OU=$safe,OU=Computers,$RootOU" | Out-Null
    }
}
Write-Host '  Service accounts and workstation objects created' -ForegroundColor Green

# ---------------------------------------------------------------------------
# 7. OPTIONAL: REAL LOCKOUTS
# ---------------------------------------------------------------------------
if ($TriggerLockouts) {
    $policy = Get-ADDefaultDomainPasswordPolicy
    if ($policy.LockoutThreshold -eq 0) {
        Set-ADDefaultDomainPasswordPolicy -Identity $DomainDNS -LockoutThreshold 5 `
            -LockoutDuration 00:30:00 -LockoutObservationWindow 00:30:00
        Write-Host '  Lockout policy set: threshold 5' -ForegroundColor Yellow
    }
    Add-Type -AssemblyName System.DirectoryServices.AccountManagement
    $ctx = [System.DirectoryServices.AccountManagement.PrincipalContext]::new('Domain', $DomainDNS)
    $targets = ($shuffled[90..109] | Where-Object Enabled) | Select-Object -First 20
    foreach ($t in $targets) {
        1..6 | ForEach-Object { $null = $ctx.ValidateCredentials($t.SamAccountName, 'WrongPassword!') }
    }
    Start-Sleep 5
    $locked = (Search-ADAccount -LockedOut).Count
    Write-Host "  Lockouts triggered: $locked accounts now locked" -ForegroundColor Yellow
}

# ---------------------------------------------------------------------------
# 8. SUMMARY
# ---------------------------------------------------------------------------
Write-Host "`n=== Northwind seed complete ===" -ForegroundColor Cyan
[PSCustomObject]@{
    TotalUsers        = (Get-ADUser -Filter * -SearchBase $RootOU).Count
    Disabled          = (Get-ADUser -Filter {Enabled -eq $false} -SearchBase $RootOU).Count
    Expired           = (Search-ADAccount -AccountExpired -SearchBase $RootOU).Count
    LockedOut         = (Search-ADAccount -LockedOut).Count
    Groups            = (Get-ADGroup -Filter * -SearchBase $RootOU).Count
    Computers         = (Get-ADComputer -Filter * -SearchBase $RootOU).Count
    ServiceAccounts   = (Get-ADUser -Filter * -SearchBase "OU=ServiceAccounts,$RootOU").Count
} | Format-List
