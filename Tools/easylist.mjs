// EasyList into the compact rule file Silo bundles. Since build #53 the file is
// built by Tools/lists.mjs from three lists; this converter is kept because the
// two share the same translation and the same promise.
//
// A WebKit content blocker can only express blocks keyed on a URL pattern and a
// resource type. It cannot hide elements, cannot tell first-party from
// third-party, cannot apply a rule to one host only, and cannot redirect or
// rewrite. So this keeps only the part of EasyList that survives that
// translation unchanged: ||domain^ rules, with the modifiers that map cleanly
// onto a resource type. Everything else is dropped rather than approximated,
// because an approximated rule blocks MORE than EasyList asked for.
//
// That promise is why `||host/path` is dropped and not shortened to `host`: a
// content blocker cannot name a path, and the host alone would block every
// request to it. Build #53 shipped that widening (4,912 whole-host blocks,
// github.com and jsdelivr.net among them) and pages stopped loading fully;
// build #54 keeps a rule only when nothing follows the host but the `^`.
//
// Usage: node Tools/easylist.mjs <easylist.txt> <out.txt> [maxDomains]

import { readFileSync, writeFileSync } from 'node:fs'

const [, , input, output, maxArg] = process.argv
if (!input || !output) {
  console.error('usage: node Tools/easylist.mjs <easylist.txt> <out.txt> [maxDomains]')
  process.exit(1)
}
const maxDomains = Number(maxArg ?? 20000)

// EasyList modifier -> WebKit resource type. Modifiers missing from this map
// either cannot be expressed or block more than intended, so the rule is dropped.
const TYPE_MAP = {
  script: 's',
  image: 'i',
  stylesheet: 'c',
  media: 'm',
  popup: 'p',
  font: 'f',
  xmlhttprequest: 'r',
}

// Modifiers that constrain WHERE a rule applies. Without them the rule would
// fire in contexts EasyList excluded, so a rule carrying one is dropped.
const CONSTRAINING = /^(domain=|~domain=|~third-party|third-party$)/

// Modifiers that describe behaviour WebKit cannot do at all.
const UNSUPPORTED = new Set([
  'document', 'subdocument', 'csp', 'rewrite', 'redirect', 'redirect-rule',
  'generichide', 'elemhide', 'specifichide', 'genericblock', 'badfilter',
  'websocket', 'webrtc', 'object', 'object-subrequest', 'other', 'important',
  'match-case', 'collapse', 'removeparam', 'inline-script', 'inline-font',
  'empty', 'mp4', 'permissions', 'urltransform', 'header', 'method',
])

const HOST = /^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$/
const IPV4 = /^\d{1,3}(\.\d{1,3}){3}$/

/** @returns {{domain: string, types: string} | null} */
function convert(line) {
  if (!line.startsWith('||')) return null
  if (line.startsWith('@@')) return null
  if (line.includes('#') || line.includes('|', 2)) return null

  let body = line.slice(2)
  let modifiers = ''
  const dollar = body.indexOf('$')
  if (dollar !== -1) {
    modifiers = body.slice(dollar + 1)
    body = body.slice(0, dollar)
  }

  // Keep only a rule that names nothing beyond its host: ||host or ||host^.
  // A path is dropped, because `||host/path` shortened to `host` blocks every
  // request to that host, which EasyList did not ask for (build #54).
  const cut = body.search(/[\^/]/)
  const host = (cut === -1 ? body : body.slice(0, cut)).toLowerCase()
  const rest = cut === -1 ? '' : body.slice(cut)
  if (rest !== '' && rest !== '^') return null
  if (!host || host.includes('*')) return null
  if (!HOST.test(host) && !IPV4.test(host)) return null

  if (!modifiers) return { domain: host, types: '*' }

  const parts = modifiers.split(',').map(p => p.trim()).filter(Boolean)
  const types = new Set()
  for (const part of parts) {
    if (part === 'third-party') continue // every || rule is already third-party by intent
    if (CONSTRAINING.test(part)) return null
    if (part.startsWith('~')) return null // negations can't be expressed
    if (UNSUPPORTED.has(part)) return null
    const mapped = TYPE_MAP[part]
    if (!mapped) return null
    types.add(mapped)
  }
  if (parts.some(p => p === 'document')) return null
  return { domain: host, types: [...types].sort().join('') || '*' }
}

const source = readFileSync(input, 'utf8').split(/\r?\n/)
const seen = new Map() // domain -> types
let scanned = 0
let rejected = 0

for (const rawLine of source) {
  const line = rawLine.trim()
  if (!line || line.startsWith('!') || line.startsWith('[')) continue
  if (!line.startsWith('||')) { if (!line.includes('##')) scanned++; continue }
  scanned++
  const rule = convert(line)
  if (!rule) { rejected++; continue }
  // a blanket rule outranks a typed one for the same host
  const prior = seen.get(rule.domain)
  if (prior === undefined) { seen.set(rule.domain, rule.types); continue }
  if (prior === '*') continue
  if (rule.types === '*') { seen.set(rule.domain, '*'); continue }
  const union = new Set([...prior, ...rule.types])
  seen.set(rule.domain, [...union].sort().join(''))
}

// Blanket rules first: they are the rules EasyList is most confident about.
const entries = [...seen.entries()]
entries.sort((a, b) => {
  const ab = a[1] === '*' ? 0 : 1
  const bb = b[1] === '*' ? 0 : 1
  return ab - bb || a[0].localeCompare(b[0])
})
const kept = maxDomains > 0 ? entries.slice(0, maxDomains) : entries

const groups = new Map()
for (const [domain, types] of kept) {
  if (!groups.has(types)) groups.set(types, [])
  groups.get(types).push(domain)
}

const stamp = new Date().toISOString().slice(0, 10)
const out = []
out.push('# EasyList subset for Silo - generated by Tools/easylist.mjs, do not edit by hand.')
out.push('# Rules: ||host^ with only modifiers a WebKit content blocker can honour.')
out.push(`!version ${stamp}`)
out.push(`!domains ${kept.length}`)
for (const [types, domains] of [...groups.entries()].sort((a, b) => b[1].length - a[1].length)) {
  out.push(`${types}|${domains.join(' ')}`)
}
writeFileSync(output, out.join('\n') + '\n', 'utf8')

const blanket = kept.filter(([, t]) => t === '*').length
console.log(`scanned ${scanned} filters, dropped ${rejected} unconvertible`)
console.log(`kept ${kept.length} domains (${blanket} blanket, ${kept.length - blanket} typed) in ${groups.size} type groups`)