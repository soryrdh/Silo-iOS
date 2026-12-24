$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$ipa = Join-Path $root 'silo-ios\artifacts\Silo-unsigned.ipa'
$repoName = 'Silo-iOS'
$tag = 'build-112'
$title = 'Cellu 68.5 (build 112)'
$notes = 'Cellu 68.5, build 112. Browser checks are no longer tripped by Cellu itself. Rules no longer block the check vendors that pages load their own checks from (DataDome, PerimeterX, hCaptcha, reCAPTCHA, Arkose, GeeTest, Fingerprint and Cloudflare Turnstile), so a check keeps its script. The quiet hook that closes connections when a Cellu is minimized now has the shape of a native function, so its masking cannot be seen. A check that paints late, changes its title or address in place, or runs embedded in a page is now noticed, answered plainly and watched, and a check that clears after the wait is reported as passed. Cellu 68.0, build 111. A minimized Cellu still sends and receives nothing: before its page is suspended, a quiet hook closes its open WebSockets, event streams, fetch and XHR requests, frames and workers, and the dead proxy stops every new connection. A Cellu whose page died while it was minimized loads its page again when it is opened instead of showing a blank view. Cellu 67.5, build 110. Closing and opening a Cellu no longer refreshes its page: the page stays in memory with its data, scroll and history, and reopening it does not load the same address again. The Cellu still stops its page and cuts its internet while it is minimized. Cellu 67.0, build 109. No retired visitor ID is repeated: when a Cellu takes a new identity its old app visitor ID and its old Trustpilot visitor ID are retired for good, and its Trustpilot block is cleared; a Trustpilot read that returns a retired ID or an ID another Cellu wears makes the Cellu take a new identity and read again, and after three tries the block shows a failure instead of the old ID. Cellu 66.5, build 108. The Trustpilot read leaves by the Cellu''s own proxy, fills the phone''s real screen in its hidden web view, and sends its answer back through a prompt the app answers itself, so the page keeps no app bridge. The Trustpilot block reads the visitor ID that Trustpilot''s own Fingerprint Pro check keeps in sessionStorage["TP.fp"] on the page, with all the values of that result (visitor found, request ID, confidence revision, agent version). The bundled fingerprint agent runs only as the fallback when the page keeps none. The business scores and the profile identity are still not stored. The permanent Cellu record keeps the Cellu fingerprint together with the Trustpilot fingerprint, and every variant detail is compared with every past Cellu. Unsigned IPA for sideloading.'

$accounts = @(
    @('aloayeigueh-stack', 'github-old.txt'),
    @('n2dckjj6nn-arch',   'github-new.txt'),
    @('ALoayyeee',         'github-chat-3-2026-12-12.txt'),
    @('soryrdh',           'github-soryrdh.txt')
)

foreach ($a in $accounts) {
    $owner = $a[0]
    $tok = (Get-Content (Join-Path $root ".secrets\$($a[1])") -Raw).Trim()
    $hdr = @{ Authorization = "Bearer $tok"; Accept = 'application/vnd.github+json' }
    "=== $owner ==="

    $existing = $null
    try {
        $existing = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/tags/$tag" -Headers $hdr
        "  release $tag already exists (id $($existing.id)), reusing"
        # The tag can be left from an older build, so the title and the notes are
        # written again: a release whose name says another version is a lie.
        $patch = @{ name = $title; body = $notes; make_latest = 'true' } | ConvertTo-Json -Compress
        $tmpPatch = Join-Path $env:TEMP "relpatch-$owner.json"
        [IO.File]::WriteAllText($tmpPatch, $patch, [Text.Encoding]::ASCII)
        try {
            $existing = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/$($existing.id)" -Method Patch -Headers $hdr -ContentType 'application/json' -InFile $tmpPatch
            "  title set to $($existing.name)"
        } finally {
            Remove-Item $tmpPatch -ErrorAction SilentlyContinue
        }
    } catch { }

    if (-not $existing) {
        $payload = @{ tag_name = $tag; name = $title; body = $notes; draft = $false; prerelease = $false; make_latest = 'true' } | ConvertTo-Json -Compress
        $tmp = Join-Path $env:TEMP "rel-$owner.json"
        [IO.File]::WriteAllText($tmp, $payload, [Text.Encoding]::ASCII)
        try {
            $existing = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases" -Method Post -Headers $hdr -ContentType 'application/json' -InFile $tmp
            "  created release $($existing.id) -> $($existing.html_url)"
        } finally {
            Remove-Item $tmp -ErrorAction SilentlyContinue
        }
    }

    $assets = Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/$($existing.id)/assets" -Headers $hdr
    $have = $assets | Where-Object { $_.name -eq 'Silo-unsigned.ipa' }
    if ($have) {
        "  asset already present: $($have.size) bytes, deleting and replacing"
        Invoke-RestMethod -Uri "https://api.github.com/repos/$owner/$repoName/releases/assets/$($have.id)" -Method Delete -Headers $hdr
    }

    $uploadUrl = "https://uploads.github.com/repos/$owner/$repoName/releases/$($existing.id)/assets?name=Silo-unsigned.ipa"
    $up = Invoke-RestMethod -Uri $uploadUrl -Method Post -Headers $hdr -ContentType 'application/octet-stream' -InFile $ipa
    "  uploaded $($up.name) $($up.size) bytes state=$($up.state)"
    "  url: $($up.browser_download_url)"
}


