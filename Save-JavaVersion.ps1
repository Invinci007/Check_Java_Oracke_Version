[CmdletBinding()]
param (
    # This script now uses an interactive prompt instead of command-line parameters.
)

<#
.SYNOPSIS
    Finds local Java and Oracle client information, saves the Java version to a file,
    and optionally checks the Oracle server version interactively.
.DESCRIPTION
    This script performs several tasks:
    1. Captures the output of 'java -version' and saves it to a timestamped file in C:\script.
    2. Displays the local Java version, Oracle Client location, and Oracle Client version.
    3. If the -CheckServerVersion switch is used, it interactively prompts the user for
       database connection details (hostname, port, DB name, username, password) to find
       the Oracle server version.
.AUTHOR
    Jules
#>

# --- Function Definitions ---

function Get-JavaVersion {
    <#
    .SYNOPSIS
        Retrieves the installed Java version.
    #>
    try {
        # Redirect stderr to stdout to correctly capture the output of 'java -version'.
        $javaOutput = java -version 2>&1
        if ($javaOutput -match 'version "([^"]+)"') {
            return $Matches[1]
        } else {
            return "Java version not found in output: $javaOutput"
        }
    } catch {
        return "Java not found or error executing 'java -version'. Ensure Java is in your system's PATH."
    }
}

function Get-OracleClientLocation {
    <#
    .SYNOPSIS
        Finds the Oracle Client installation directory.
    #>
    # Check for ORACLE_HOME environment variable
    if (Test-Path Env:ORACLE_HOME) {
        return $env:ORACLE_HOME
    }

    # If not found, check the registry
    $oracleRegistryKey = "HKLM:\SOFTWARE\ORACLE"
    if (Test-Path $oracleRegistryKey) {
        $key = Get-Item -Path $oracleRegistryKey
        $oracleHome = (Get-ItemProperty -Path $key.PSPath).ORACLE_HOME
        if ($oracleHome) {
            return $oracleHome
        }
    }

    return "Oracle Client location not found."
}

function Get-OracleClientVersion {
    <#
    .SYNOPSIS
        Determines the Oracle client software version from the installation.
    #>
    param (
        [string]$OracleHome
    )

    if (-not $OracleHome -or $OracleHome -eq "Oracle Client location not found.") {
        return "Oracle client version could not be determined because Oracle Home was not found."
    }

    $sqlplusPath = Join-Path $OracleHome "bin\sqlplus.exe"

    if (-not (Test-Path $sqlplusPath)) {
        return "sqlplus.exe not found at the expected path: $sqlplusPath"
    }

    try {
        $sqlplusOutput = & $sqlplusPath -v 2>&1
        if ($sqlplusOutput -match "Release ((\d+\.)?(\d+\.)?(\d+\.)?(\*|\d+))") {
            return $Matches[1]
        } else {
            return "Could not parse version from sqlplus.exe. Raw output: $sqlplusOutput"
        }
    } catch {
        return "Failed to execute sqlplus.exe. Error: $($_.Exception.Message)"
    }
}

function Get-OracleServerVersion {
    <#
    .SYNOPSIS
        Connects to the Oracle database to retrieve the server version using user-provided credentials.
    #>
    param (
        [string]$OracleHome,
        [string]$DatabaseName,
        [int]$Port,
        [string]$Hostname,
        [string]$Username,
        [System.Security.SecureString]$Password
    )

    $sqlplusPath = Join-Path $OracleHome "bin\sqlplus.exe"
    if (-not (Test-Path $sqlplusPath)) {
        return "sqlplus.exe not found in Oracle Home. Cannot check server version."
    }

    $bstr = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
    $plainTextPassword = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
    [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)

    $connectionString = "$Username/""$plainTextPassword""@//$Hostname`:$Port/$DatabaseName"

    try {
        $command = @"
SET HEADING OFF
SET FEEDBACK OFF
SET PAGESIZE 0
SELECT banner FROM v`$version;
EXIT;
"@
        $output = $command | & $sqlplusPath -S -L $connectionString 2>&1

        if ($output -match "ORA-12541" -or $output -match "ORA-12154") {
            return "Connection Error: TNS Listener could not resolve the service name. Check the database name, hostname, and port."
        }
        if ($output -match "ORA-01017") {
            return "Connection Error: Invalid username or password."
        }

        $versionLine = $output | Select-String -Pattern "Oracle Database|TNS for"
        if ($versionLine) {
            return ($versionLine | Select-Object -First 1).ToString().Trim()
        } else {
            return "Could not retrieve version information. Output: $output"
        }

    } catch {
        return "An unexpected error occurred while running sqlplus.exe: $($_.Exception.Message)"
    }
}

# --- Script Body ---

# Initialize an array to hold all output for the log file
$outputLog = @()

# 1. Gather and display Java information
Write-Host "`n--- Java Information ---"
$outputLog += "--- Java Information ---"

# Get Java version from the function (which handles errors)
$javaVersion = Get-JavaVersion
Write-Host "Java Version: $javaVersion"
$outputLog += "Java Version: $javaVersion"

# Also get the raw output for the log file
$rawJavaOutput = (java -version 2>&1)
$outputLog += "`n--- Raw Java Version Output ---"
$outputLog += $rawJavaOutput

# Search for java.exe locations
Write-Host "Searching for java.exe on C: drive... (This may take a few moments)"
$outputLog += "`n--- Java Executable Locations on C: ---"
$javaLocations = Get-ChildItem -Path "C:\" -Include java.exe -File -Recurse -ErrorAction SilentlyContinue | Select-Object -ExpandProperty FullName
if ($javaLocations) {
    $javaLocations | ForEach-Object { Write-Host $_; $outputLog += $_ }
} else {
    $noJavaMsg = "No 'java.exe' found on C: drive."
    Write-Host $noJavaMsg
    $outputLog += $noJavaMsg
}

# 2. Gather and display Oracle information
Write-Host "`n--- Oracle Information ---"
$outputLog += "`n--- Oracle Information ---"

$oracleLocation = Get-OracleClientLocation
Write-Host "Oracle Client Location: $oracleLocation"
$outputLog += "Oracle Client Location: $oracleLocation"

$oracleClientVersion = Get-OracleClientVersion -OracleHome $oracleLocation
Write-Host "Oracle Client Version: $oracleClientVersion"
$outputLog += "Oracle Client Version: $oracleClientVersion"

# 3. Interactively ask to check server version
$choice = Read-Host -Prompt "`nWould you like to check the Oracle Server version now? (y/n)"

if ($choice -eq 'y') {
    Write-Host "`n--- Oracle Server Version Check ---"
    $outputLog += "`n--- Oracle Server Version Check ---"

    $dbHostname = Read-Host "Enter the Database Hostname or IP Address"
    $dbPort = Read-Host "Enter the Database Port (default: 1521)"
    if ([string]::IsNullOrWhiteSpace($dbPort)) { $dbPort = 1521 }
    $dbName = Read-Host "Enter the Database Name (SID or Service Name)"
    $dbUsername = Read-Host "Enter the Database Username"
    $dbPassword = Read-Host "Enter the Database Password" -AsSecureString

    Write-Host "Checking... please wait."
    $serverVersion = Get-OracleServerVersion -OracleHome $oracleLocation -DatabaseName $dbName -Port $dbPort -Hostname $dbHostname -Username $dbUsername -Password $dbPassword
    Write-Host "Oracle Server Version: $serverVersion"
    $outputLog += "Oracle Server Version: $serverVersion"
}

# 4. Save the complete log to a file
$outputDir = "C:\script"
if (-not (Test-Path -Path $outputDir)) {
    try {
        New-Item -Path $outputDir -ItemType Directory -Force | Out-Null
        Write-Host "`nCreated directory: $outputDir"
    } catch {
        Write-Error "Failed to create directory '$outputDir'. Please check permissions. Error: $($_.Exception.Message)"
    }
}

if (Test-Path -Path $outputDir) {
    $timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
    $hostname = $env:COMPUTERNAME
    $fileName = "${timestamp}_${hostname}.txt"
    $filePath = Join-Path -Path $outputDir -ChildPath $fileName
    try {
        $outputLog | Set-Content -Path $filePath
        Write-Host "`nComplete log saved to: $filePath"
    } catch {
        $errorMessage = "Failed to save the log file. Error: $($_.Exception.Message)"
        Write-Error $errorMessage
    }
}

Write-Host "`n--- Script Complete ---"