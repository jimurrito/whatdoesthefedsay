<#
.SYNOPSIS
    Fetches the current Federal Reserve interest rate and records it as JSON.

.DESCRIPTION
    This script scrapes the Federal Reserve's H.15 release page to retrieve the latest
    effective federal funds rate and its effective date, then writes that data as a JSON
    payload to a file.

    By default the payload is written to -Path on the local filesystem (relative to the
    current directory). Committing and pushing the change is left to the caller; in this
    repository that is the Forgejo Actions workflow at .forgejo/workflows/update-rate.yml,
    and Forgejo's push mirror carries the commit on to GitHub.

    DEPRECATED: when -TokenPath is given, the script instead commits the payload straight
    to the GitHub repository through the GitHub Git Data API (blob -> tree -> commit -> ref
    update) without a local clone. This mode exists only for the deprecated NixOS systemd
    service and will be removed along with it.

    A random seed is generated per run and included in the payload (and, in API mode, the
    commit message) so every run produces a unique change.

.PARAMETER Path
    The file path to write the rate data to. In local mode it is resolved against the
    current directory; in API mode it is the repository-relative path.
    Defaults to 'rate.html'. Despite the .html extension, the file contains JSON.

.PARAMETER TokenPath
    DEPRECATED. Path to a plain-text file containing a GitHub Personal Access Token (PAT)
    with 'Contents' read/write permission on the repository. When given, the payload is
    committed directly to GitHub's main branch through the API instead of written locally.

.INPUTS
    None. This script does not accept pipeline input.

.OUTPUTS
    None. Writes status messages to the host and writes the payload file
    (or, in API mode, pushes a commit to GitHub).

.EXAMPLE
    .\getrate.ps1

    Fetches the latest Fed rate and writes it to .\rate.html.

.EXAMPLE
    .\getrate.ps1 -Path "data/rate.json"

    Same as above, but writes the payload to data/rate.json.

.EXAMPLE
    .\getrate.ps1 -TokenPath "C:\secrets\github_token.txt"

    Deprecated API mode: commits the payload to 'rate.html' on GitHub's main branch.

.NOTES
    Author   : jimurrito
    Repo     : https://github.com/jimurrito/whatdoesthefedsay
    Data Src : https://www.federalreserve.gov/releases/h15/

    - Requires PowerShell 5.1 or later.
    - API mode targets GitHub API version 2022-11-28.
    - The script stops on the first error ($ErrorActionPreference = "Stop").

.LINK
    https://www.federalreserve.gov/releases/h15/

.LINK
    https://docs.github.com/en/rest/git/commits
#>

param (
    [string]$Path = "rate.html",
    [string]$TokenPath    # DEPRECATED: GitHub PAT file, switches to API mode
)

# Kills script if a func fails
$ErrorActionPreference = "Stop"

# ── 1. Fetch the Fed's H.15 release page ──────────────────────────────────────
$fedUrl = "https://www.federalreserve.gov/releases/h15/"
($date, $rate) = (
    (Invoke-WebRequest $fedUrl -UseBasicParsing).Content -split "`n" -match "col5"
)[0..1]

# ── 2. Parse date and rate out of the raw HTML ────────────────────────────────
$date = (($date -split ">")[1..3] -split "<")[0, 2, 4] -join "-"
$rate = ($rate -split "&nbsp;")[1]

if (-not $date -or -not $rate) {
    throw "Could not parse the rate and date from $fedUrl; the page layout may have changed."
}

write-host ("Effective Rate {0}% as of {1}" -f $rate, $date)

# ── 3. Generate a random seed (used as a nonce/identifier) ───────────────────
$seed = Get-Random -Minimum 100000000 -Maximum 999999999
write-host ("Seed for commit {0}" -f $seed)

# ── 4. Build the JSON payload ────────────────────────────────────────────────
$payload = @{
    rate   = $rate
    date   = $date
    seed   = $seed
    source = $fedUrl
} | ConvertTo-Json

# ── 5a. Local mode: write the payload and let the caller commit it ───────────
if (-not $TokenPath) {
    $fullPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Path)
    [System.IO.File]::WriteAllText($fullPath, $payload, (New-Object System.Text.UTF8Encoding $false))
    write-host ("Wrote {0}" -f $fullPath)
    return
}

# ── 5b. DEPRECATED API mode: commit straight to GitHub ───────────────────────
Write-Warning ("-TokenPath (direct GitHub API commits) is deprecated; " +
    "the rate is now updated by the Forgejo Actions workflow.")

$Token = Get-Content -Path $TokenPath -ErrorAction Stop

$headers = @{
    Authorization          = "Bearer $Token"
    "X-GitHub-Api-Version" = "2022-11-28"
    "User-Agent"           = "WhatDoesTheFedSay"
    "Content-Type"         = "application/json"
}

$branch  = "main"
$apiBase = "https://api.github.com/repos/jimurrito/whatdoesthefedsay"

# Current HEAD commit SHA of the branch
$headSha = (
    (Invoke-WebRequest -UseBasicParsing -Uri "$apiBase/branches/$branch" -Headers $headers).Content |
    ConvertFrom-Json
).commit.sha

# Blob containing the JSON payload
$blobBody = @{
    content  = [System.Convert]::ToBase64String(
                   [System.Text.Encoding]::UTF8.GetBytes($payload))
    encoding = "base64"
} | ConvertTo-Json

$blobSha = (
    (Invoke-WebRequest -UseBasicParsing -Uri "$apiBase/git/blobs" -Headers $headers `
                       -Body $blobBody -Method Post).Content |
    ConvertFrom-Json
).sha

# Tree pointing at that blob
$treeBody = @{
    base_tree = $headSha
    tree      = @(
        @{
            path = $Path
            mode = "100644"
            type = "blob"
            sha  = $blobSha
        }
    )
} | ConvertTo-Json

$treeSha = (
    (Invoke-WebRequest -UseBasicParsing -Uri "$apiBase/git/trees" -Headers $headers `
                       -Body $treeBody -Method Post).Content |
    ConvertFrom-Json
).sha

# Commit on top of that tree
$commitBody = @{
    message = "$date - $seed"
    parents = @($headSha)
    tree    = $treeSha
} | ConvertTo-Json

$commitSha = (
    (Invoke-WebRequest -UseBasicParsing -Uri "$apiBase/git/commits" -Headers $headers `
                       -Body $commitBody -Method Post).Content |
    ConvertFrom-Json
).sha

# Fast-forward the branch ref to the new commit
$refBody = @{ sha = $commitSha } | ConvertTo-Json

Invoke-WebRequest -UseBasicParsing -Uri "$apiBase/git/refs/heads/$branch" -Headers $headers `
                  -Body $refBody -Method Patch | Out-Null
