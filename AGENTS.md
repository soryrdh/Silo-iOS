# Project instructions

## Always update Google Drive after a build

The user has given a standing instruction: **every time an iOS build is produced, copy the new
IPA over the Drive copies.** Do it as the last step of the work, without waiting to be asked.

Source: the newest build, which is always the "Latest" GitHub release:

```
https://github.com/aloayeigueh-stack/Silo-iOS/releases/latest/download/Silo-unsigned.ipa
```

The repository is private, so fetch it with an authenticated request (the git credential token
works) rather than a plain browser URL:

```bash
TOKEN=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill | sed -n 's/^password=//p')
ASSET=$(curl -s -H "Authorization: Bearer $TOKEN" \
  https://api.github.com/repos/aloayeigueh-stack/Silo-iOS/releases/latest \
  | node -e "let s='';process.stdin.on('data',d=>s+=d).on('end',()=>console.log(JSON.parse(s).assets[0].id))")
curl -sL -H "Authorization: Bearer $TOKEN" -H "Accept: application/octet-stream" \
  "https://api.github.com/repos/aloayeigueh-stack/Silo-iOS/releases/assets/$ASSET" \
  -o Silo-unsigned.ipa
```

(Any JSON reader will do in place of the `node` line — `jq '.assets[0].id'` or a short Python
script — and the release page itself works too when someone is signed in.)

Destinations, all three of them, every time:

1. `silo-ios/artifacts/Silo-unsigned.ipa` in the working folder (the local reference copy, alongside the
   same bytes named `Silo.ipa`).
2. `G:\My Drive\Cellu.ipa` — the Drive keeps one `<App>.ipa` per app at its root (`Cellu.ipa`,
   `Nook.ipa`, `TradeDesk.ipa`). The `myapp\Silo iOS\` folder this rule used to name no longer exists.
3. If that Drive folder tree is ever recreated, mirror there too; report the Drive path actually written.

Then verify with `md5sum` that all copies are identical to the downloaded file, and report the
size and the md5 in the final message.

If the Drive folder is not reachable — a different PC, Drive client signed out — say so
plainly instead of skipping silently. The GitHub release is still the fallback the user
downloads from, so nothing is lost; only the Drive mirror is stale.

This covers iOS only. There is no Android build in this project.

## Every change and release also goes to `aloayeigueh-stack`

The user's standing instruction (2026-12-11): the `aloayeigueh-stack` copies must not fall behind. After a
push to `n2dckjj6nn-arch` or `ALoayye`, push the same commit to `aloayeigueh-stack/Silo-iOS` `main`, and
publish the build there as a release with the IPA asset named `Silo-unsigned.ipa` — that is the download
link the notes above use.

This needs a token for `aloayeigueh-stack` in `.secrets/`. The connected GitHub app can read that account
and can create a release, but it cannot push a branch. If the token is missing, say so in the final
message instead of skipping the step silently.

## The injected JavaScript is parsed on every build

`Silo/Web/Fingerprint.swift` builds the script a page receives out of Swift string literals, so a typo
in one of them compiles and ships, and only shows up as a broken patch on a page.
`Tools/check-injected-js.mjs` reads that file, fills the Swift interpolations with a number, closes the
helper function the way `Fingerprint.assemble` does, and parses every literal. CI runs it before
XcodeGen, so a syntax error fails the build. Run it by hand with
`node Tools/check-injected-js.mjs` after touching the file.

A new literal must be complete JavaScript (the helper in `header()` is the one that `assemble` closes).
Any literal the reader cannot find is reported as a failure, never skipped.
