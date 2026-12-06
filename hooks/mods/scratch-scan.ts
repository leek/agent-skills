// Reads .scratch/ into a board: the deterministic half of the scratch-status skill.
// A port of skills/scratch-status/scripts/scratch-state.sh: the same state, frontier, and
// `next` on every case, and the same last-change time when the reader supplies commit times.
// Skill-only, never checked here: whether a closed ticket's cited commits are on the default
// branch (a `mismatched` cause the board cannot see), and the `also` alternatives.

import type { ScratchBoard, ScratchEffort, ScratchFile, ScratchKind } from '../../types'

export type Entry = { name: string; kind: 'file' | 'dir' | 'other'; mtimeMs: number }

export type Reader = {
  list: (path: string) => Promise<readonly Entry[]>
  read: (path: string) => Promise<string>
  /**
   * Last commit time in ms of each git-tracked path, keyed by the path given
   * (`.scratch/<slug>/<file>`, relative to the repository). A path left out is untracked or
   * unknown and falls back to its mtime, as scratch-state.sh does. Absent: mtimes only.
   */
  commitTimes?: (paths: readonly string[]) => Promise<ReadonlyMap<string, number>>
}

// Mirrors load_closed_vocabulary in skills/scratch-status/scripts/scratch-state.sh.
const WONTFIX = ['wontfix', 'declined', 'duplicate']
const CLOSED = new Set(['closed', 'done', 'resolved', ...WONTFIX])
const TRIAGE_ROLES = ['needs-triage', 'needs-info', 'ready-for-agent', 'ready-for-human', 'wontfix']
// The roles that wait on a person (HUMAN_STATUSES in scratch-state.sh): never `/implement` work.
const HUMAN_ROLES = ['ready-for-human', 'needs-info', 'needs-triage']

export type Vocabulary = {
  /** Each triage role's status string in this repo; a role the table leaves out keeps its name. */
  roles: Record<string, string>
  /** The repo's own wontfix strings, closed like the built-in words. */
  wontfix: string[]
}

export const DEFAULT_VOCABULARY: Vocabulary = { roles: Object.fromEntries(TRIAGE_ROLES.map(r => [r, r])), wontfix: [] }

const STALE_MS = 30 * 24 * 60 * 60 * 1000
const TICKET_DIRS: Record<string, ScratchKind> = {
  decisions: 'decision',
  tickets: 'ticket',
  issues: 'ticket',
}
const NO_VALUE = ['none', 'null', '-']
// `.scratch` as a whole path segment, whatever sits beside it (`>.scratch/`, `$(cat .scratch/x)`,
// `` `ls .scratch` ``), but not inside a longer name (`foo.scratchpad`, `my.scratch`).
const SCRATCH_PATH_RE = /(?<![\w.-])\.scratch(?![\w.-])/
const START_BRANCH_RE = /(?<![\w.-])start-branch\.sh(?![\w.-])/

export const isClosed = (file: ScratchFile, extraClosed: readonly string[] = []) =>
  CLOSED.has(file.status) || extraClosed.includes(file.status)

/** Whether a non-Read tool call may have changed `.scratch/` (including `start-branch.sh`). */
export function isScratchWriteTool(tool: string, input: Record<string, unknown>): boolean {
  if (tool === 'Read') return false
  const filePath = typeof input.file_path === 'string' ? input.file_path : ''
  const command = typeof input.command === 'string' ? input.command : ''

  return SCRATCH_PATH_RE.test(filePath) || SCRATCH_PATH_RE.test(command) || START_BRANCH_RE.test(command)
}

// Code-point order, as Python sorts strings; localeCompare would order by locale.
const byText = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0)

const unquote = (s: string) => s.replace(/^["']+|["']+$/g, '')

// Lowest number first, as number_key in scratch-state.sh: 9 before 10, no number last.
export const byNumber = (a: string, b: string) => {
  const rank = (n: string) => (/^\d+$/.test(n) ? Number(n) : Infinity)

  return rank(a) - rank(b) || byText(a, b)
}

// A frontmatter value without its quotes or an unquoted trailing ` # comment`: clean_value
// in scratch-state.sh.
function cleanValue(raw: string): string {
  const val = raw.trim()
  const quote = val[0]
  if (quote === '"' || quote === "'") {
    const end = val.indexOf(quote, 1)
    const rest = end > 0 ? val.slice(end + 1).trim() : 'x'
    if (rest === '' || rest.startsWith('#')) {
      return val.slice(1, end)
    }
  }
  const comment = val.search(/(?:^|\s)#/)

  return unquote((comment === -1 ? val : val.slice(0, comment)).trim())
}

const escape = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')

/** `/scratch`'s argument as a slug: `.scratch/auth/`, `/auth/`, and `auth` all name `auth`. */
export function normalizeSlug(arg: string): string {
  const slug = arg.trim().replace(/^\/+|\/+$/g, '')

  return slug.startsWith('.scratch/') ? slug.slice('.scratch/'.length).replace(/^\/+|\/+$/g, '') : slug
}

function section(body: string, heading: string): string {
  const match = body.match(new RegExp(`^##\\s+(?:${heading})\\s*$([\\s\\S]*?)(?=^##\\s+|(?![\\s\\S]))`, 'mi'))

  return match?.[1]?.trim() ?? ''
}

// A blocker id is the first run of digits in the token: `01-login` and `[01-a]` both mean 01.
const blockerId = (token: string) => token.match(/\d+/)?.[0] ?? token.trim()

export function parseFile(path: string, kind: ScratchKind, text: string): ScratchFile {
  const name = path.split('/').pop() ?? path
  const number = kind === 'decision' || kind === 'ticket' ? (name.match(/^(\d+)/)?.[1] ?? '') : ''
  const split = text.match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n?([\s\S]*)$/)
  const front = split?.[1] ?? ''
  const body = split ? (split[2] ?? '') : text
  const field = (key: string) => cleanValue(front.match(new RegExp(`^${escape(key)}:[ \\t]*(.*)$`, 'm'))?.[1] ?? '')

  let status = field('status')
  if (status === '') {
    // `[^\n]+`, not `\S.*`: as in scratch-state.sh, the first `**Status:**` line holding anything
    // (even only spaces) decides, and a later line is not read in its place.
    const head = text.split(/\r?\n/).slice(0, 30).join('\n')
    status = (head.match(/^\*\*Status:\*\*[ \t]*([^\n]+)$/m)?.[1] ?? head.match(/^Status:[ \t]*([^\n]+)$/m)?.[1] ?? '').trim()
  }

  // Older files carry the claim and the blockers as body lines, not frontmatter.
  let claimedBy = field('claimed-by')
  if (claimedBy === '') {
    // The value sits on the line itself: an emptied `**Claimed by:**` names nobody.
    const legacy = body.match(/^(?:\*\*Claimed by:\*\*|Claimed by:)[ \t]*(\S.*)$/im)?.[1]?.trim() ?? ''
    claimedBy = NO_VALUE.includes(legacy.toLowerCase()) ? '' : legacy
  }
  const hasBlockedByFrontmatter = /^blocked-by:[ \t]*/m.test(front)
  let blockedBy = parseList(front, 'blocked-by').map(blockerId)
  if (!hasBlockedByFrontmatter) {
    const legacy = body.match(/^(?:\*\*Blocked by:\*\*|Blocked by:)[ \t]*([^\n]+)$/im)?.[1]?.trim() ?? ''
    blockedBy = NO_VALUE.includes(legacy.toLowerCase()) ? [] : (legacy.match(/\b\d+\b/g) ?? [])
  }

  // One question per list item; a wrapped item's continuation lines are not more questions.
  // A section written as plain paragraphs counts one per paragraph.
  const questions =
    kind === 'spec'
      ? (() => {
          const lines = section(body, 'Open Questions')
            .split(/\r?\n/)
            .map(line => line.trim())
            .filter(line => !/^[-*]*\s*(?:none\.?|n\/a)\s*$/i.test(line))
          const items = lines.filter(line => /^(?:[-*+]|\d+[.)])\s/.test(line))

          return items.length > 0 ? items : lines.join('\n').split(/\n{2,}/).filter(p => p.trim() !== '')
        })()
      : []

  return {
    path,
    kind,
    number,
    title: field('title') || body.match(/^#\s+(.+)$/m)?.[1]?.trim() || name.replace(/\.md$/, ''),
    status: (status.trim().replace(/[`*]/g, '').trim().split(/\s+/)[0] ?? '').toLowerCase(),
    claimedBy,
    blockedBy,
    delivery: field('delivery').toLowerCase() === 'true',
    openQuestions: questions.length,
  }
}

function parseList(front: string, key: string): string[] {
  const name = escape(key)
  const items = (raw: string) => raw.split(',').map(s => unquote(s.trim())).filter(Boolean)
  const inline = front.match(new RegExp(`^${name}:[ \\t]*\\[([^\\]]*)\\]`, 'm'))
  if (inline) {
    return items(inline[1] ?? '')
  }
  const block = front.match(new RegExp(`^${name}:[ \\t]*(?:#[^\\r\\n]*)?\\r?\\n((?:[ \\t]*-.*\\r?\\n?)+)`, 'm'))
  if (block) {
    return (block[1] ?? '')
      .split(/\r?\n/)
      .map(line => cleanValue(line.replace(/^\s*-\s*/, '')))
      .filter(Boolean)
  }
  const bare = cleanValue(front.match(new RegExp(`^${name}:[ \\t]*(\\S.*)$`, 'm'))?.[1] ?? '')

  return ['none', 'null', '~', '[]'].includes(bare.toLowerCase()) ? [] : items(bare)
}

type Derived = 'unreadable' | 'closed' | 'in progress' | 'blocked' | 'ready'

/**
 * The files that still keep an effort open. A spec built through tickets is complete when
 * every ticket is closed: nothing writes `closed` onto it, so its own status is not asked.
 * A spec with no tickets was implemented directly and needs its own closed status.
 */
export function openFiles(files: readonly ScratchFile[], extraClosed: readonly string[] = []): ScratchFile[] {
  const closed = (f: ScratchFile) => isClosed(f, extraClosed)
  const tickets = files.filter(f => f.kind === 'ticket')
  const isSpecComplete = tickets.length > 0 && tickets.every(closed)

  return files.filter(f => !closed(f) && !(f.kind === 'spec' && isSpecComplete))
}

export function classify(
  slug: string,
  files: ScratchFile[],
  lastChangeMs: number,
  now: number,
  roles: Record<string, string> = DEFAULT_VOCABULARY.roles,
  extraClosed: readonly string[] = [],
): ScratchEffort {
  const closed = (file: ScratchFile) => isClosed(file, extraClosed)
  const human = new Set(HUMAN_ROLES.map(role => roles[role] ?? role))
  const deployHold = roles['ready-for-human'] ?? 'ready-for-human'
  const at = (path: string) => `.scratch/${slug}/${path}`
  const isWork = (file: ScratchFile) => file.kind === 'decision' || file.kind === 'ticket'

  // Each open decision or ticket's blockers that are not closed, zero-padded to its own width.
  const openBlockers = (file: ScratchFile) =>
    !isWork(file) || closed(file) || file.status === ''
      ? []
      : file.blockedBy.flatMap(raw => {
          const id = /^\d+$/.test(raw) ? raw.padStart(file.number.length || 2, '0') : raw
          const blocker = files.find(f => f.kind === file.kind && (f.number === id || f.number === raw))

          return blocker === undefined || !closed(blocker) ? [id] : []
        })
  const blockers = new Map(files.map(f => [f, openBlockers(f)]))
  const byKind = (kind: ScratchKind) => files.filter(f => f.kind === kind)
  const derived = (file: ScratchFile): Derived => {
    if (file.status === '') return 'unreadable'
    if (closed(file)) return 'closed'
    if (file.claimedBy !== '' || file.status === 'in-progress') return 'in progress'

    return (blockers.get(file) ?? []).length > 0 ? 'blocked' : 'ready'
  }
  const isReady = (file: ScratchFile) => derived(file) === 'ready'

  const frontier = files
    .filter(f => isWork(f) && isReady(f))
    .sort((a, b) => byNumber(a.number, b.number))
    .map(f => f.path)

  // The pane shows these, not the raw `blockedBy`: a closed blocker no longer holds anything.
  const stillOpen = [...blockers].filter(([, ids]) => ids.length > 0).map(([f, ids]) => [f.path, ids])
  const base = { slug, files, lastChangeMs, frontier, openBlockers: Object.fromEntries(stillOpen), isStale: false }
  const mismatch = findMismatch(files, extraClosed)
  if (mismatch !== '') {
    return { ...base, state: 'mismatched', next: mismatch }
  }
  const open = openFiles(files, extraClosed)
  if (open.length === 0) {
    return { ...base, state: 'done', next: '/scratch-cleanup' }
  }

  const map = byKind('map')[0]
  const spec = byKind('spec')[0]
  const tickets = byKind('ticket')
  const decisions = byKind('decision')
  const isMapOpen = map !== undefined && !closed(map)
  const isSpecOpen = spec !== undefined && !closed(spec)
  const readyDecision = decisions.filter(isReady).sort((a, b) => byNumber(a.number, b.number))[0]
  const isWaitingOnDeploy = (t: ScratchFile) => t.delivery && t.status === deployHold
  // Lowest number first, the tracker's Frontier rule (scratch-state.sh adds the unblock count
  // to `next_why`, which the board does not show). A ticket at a human-gate status stays on
  // the frontier, a status view, but is never the next thing to `/implement`.
  const buildable = tickets.filter(t => isReady(t) && !human.has(t.status)).sort((a, b) => byNumber(a.number, b.number))
  const waiting = tickets.find(t => isReady(t) && isWaitingOnDeploy(t))
  const held = tickets
    .filter(t => isReady(t) && human.has(t.status) && !isWaitingOnDeploy(t))
    .sort((a, b) => byNumber(a.number, b.number))[0]

  // The same order as scratch-state.sh's `next` chain; change both together.
  let next = ''
  if (readyDecision) {
    // An open map's decisions are worked through wayfinder, which picks the frontier ticket.
    next = isMapOpen ? `/wayfinder ${at(map.path)}` : `/grill-me ${at(readyDecision.path)}`
  } else if (isMapOpen && decisions.length === 0) {
    next = `/wayfinder ${at(map.path)}`
  } else if (isMapOpen && decisions.every(closed) && !spec) {
    next = `/to-spec ${at(map.path)}`
  } else if (isSpecOpen && spec.openQuestions > 0 && tickets.length === 0) {
    // Once tickets exist, to-tickets has run its decision pass: a question still listed is
    // carried by the tickets it gates (blocked or at a human-gate status), not by the spec.
    next = `/grill-me ${at(spec.path)}`
  } else if (isSpecOpen && tickets.length === 0) {
    next = `/to-tickets ${at(spec.path)}`
  } else if (buildable[0]) {
    next = `/implement ${at(buildable[0].path)}`
  } else if (waiting) {
    // The delivery ticket waits at ready-for-human for its after-deploy pass.
    next = `after deploy: /implement ${at(waiting.path)}`
  } else if (held) {
    next = `waiting on a human: ${at(held.path)} (${held.status})`
  } else if (byKind('request').some(f => !closed(f))) {
    next = '/triage'
  } else {
    const claimed = open.filter(f => f.claimedBy !== '').map(f => `${f.number || f.path} by ${f.claimedBy}`)
    next = claimed.length > 0 ? `waiting on ${claimed.join(', ')}` : 'everything open is blocked'
  }

  return { ...base, state: 'open', isStale: now - lastChangeMs > STALE_MS, next }
}

function findMismatch(files: ScratchFile[], extraClosed: readonly string[] = []): string {
  const unread = files.find(f => f.status === '')
  if (unread) {
    return `no readable status: ${unread.path}`
  }
  const map = files.find(f => f.kind === 'map')
  if (map && !isClosed(map, extraClosed) && files.some(f => f.kind === 'spec')) {
    return 'map still open though spec.md exists'
  }

  return ''
}

const RANK = { open: 0, mismatched: 3, done: 4 } as const

function rank(effort: ScratchEffort): number {
  if (effort.state !== 'open') {
    return RANK[effort.state]
  }
  if (effort.isStale) {
    return 2
  }

  return effort.frontier.length > 0 ? 0 : 1
}

// The repo's status strings, from the setup table's rows | `<role>` | `<status string>` | … |:
// load_closed_vocabulary in scratch-state.sh.
export function vocabulary(labelsText: string): Vocabulary {
  const roles = { ...DEFAULT_VOCABULARY.roles }
  const wontfix: string[] = []
  for (const m of labelsText.matchAll(/^\|\s*`([a-z-]+)`\s*\|\s*`([^`]+)`/gim)) {
    const role = (m[1] ?? '').toLowerCase()
    const label = (m[2] ?? '').trim().toLowerCase()
    if (role in roles) {
      roles[role] = label
    }
    if (role === 'wontfix') {
      wontfix.push(label)
    }
  }

  return { roles, wontfix }
}

async function readVocabulary(fs: Reader, root: string): Promise<Vocabulary> {
  const repo = root.replace(/\/\.scratch\/?$/, '')
  for (const candidate of ['.agents/triage-labels.md', 'docs/agents/triage-labels.md']) {
    try {
      const text = await fs.read(`${repo}/${candidate}`)
      if (text !== '') {
        return vocabulary(text)
      }
    } catch {
      // Missing file: try the next location.
    }
  }

  return DEFAULT_VOCABULARY
}

// A directory that cannot be listed (removed mid-scan, no permission) reads as empty, and the
// entries come back in name order, the order scratch-state.sh walks them in.
async function listSorted(fs: Reader, path: string): Promise<Entry[]> {
  try {
    return [...(await fs.list(path))].sort((a, b) => byText(a.name, b.name))
  } catch {
    return []
  }
}

// A file that cannot be read has no readable status: a note when loose, a mismatch otherwise.
async function readText(fs: Reader, path: string): Promise<string> {
  try {
    return await fs.read(path)
  } catch {
    return ''
  }
}

export async function scan(fs: Reader, root: string, now: number, only = ''): Promise<ScratchBoard> {
  const efforts: ScratchEffort[] = []
  const vocab = await readVocabulary(fs, root)
  const dirs = (await listSorted(fs, root)).filter(
    d => d.kind === 'dir' && d.name !== 'research' && !d.name.startsWith('.') && (only === '' || d.name === only),
  )

  for (const dir of dirs) {
    const base = `${root}/${dir.name}`
    const found: { path: string; kind: ScratchKind; mtimeMs: number }[] = []
    for (const entry of await listSorted(fs, base)) {
      if (entry.name.startsWith('.')) {
        continue
      }
      if (entry.kind === 'file' && entry.name.endsWith('.md')) {
        const kind: ScratchKind = entry.name === 'map.md' ? 'map' : entry.name === 'spec.md' ? 'spec' : 'request'
        found.push({ path: entry.name, kind, mtimeMs: entry.mtimeMs })
      } else if (entry.kind === 'dir' && TICKET_DIRS[entry.name] !== undefined) {
        const kind = TICKET_DIRS[entry.name] as ScratchKind
        for (const inner of await listSorted(fs, `${base}/${entry.name}`)) {
          if (inner.kind === 'file' && inner.name.endsWith('.md') && !inner.name.startsWith('.')) {
            found.push({ path: `${entry.name}/${inner.name}`, kind, mtimeMs: inner.mtimeMs })
          }
        }
      }
    }

    const files: ScratchFile[] = []
    const kept: { rel: string; mtimeMs: number }[] = []
    for (const f of found) {
      // The status stays as the file has it (`not-planned`), as scratch-state.sh prints it.
      const parsed = parseFile(f.path, f.kind, await readText(fs, `${base}/${f.path}`))
      // A loose markdown file with no status is a note, not a triage request: it is dropped,
      // and its age does not count toward the effort's last change.
      if (f.kind !== 'request' || parsed.status !== '') {
        files.push(parsed)
        kept.push({ rel: `.scratch/${dir.name}/${f.path}`, mtimeMs: f.mtimeMs })
      }
    }
    if (files.length > 0) {
      efforts.push(classify(dir.name, files, await lastChange(fs, kept), now, vocab.roles, vocab.wontfix))
    }
  }

  efforts.sort((a, b) => rank(a) - rank(b) || b.lastChangeMs - a.lastChangeMs)

  return { root, scannedAt: now, closedStatuses: vocab.wontfix, efforts }
}

// The newest kept file: a tracked file's last commit time, an untracked file's mtime.
async function lastChange(fs: Reader, kept: readonly { rel: string; mtimeMs: number }[]): Promise<number> {
  let commits: ReadonlyMap<string, number> = new Map()
  try {
    commits = (await fs.commitTimes?.(kept.map(k => k.rel))) ?? commits
  } catch {
    // No git, or not a repository: mtimes only.
  }

  return Math.max(...kept.map(k => commits.get(k.rel) ?? k.mtimeMs))
}

// One line of counts: the /scratch reply when the pane is drawn.
export function tally(board: ScratchBoard): string {
  if (board.efforts.length === 0) {
    return 'No efforts in .scratch/.'
  }
  const count = (fn: (e: ScratchEffort) => boolean) => board.efforts.filter(fn).length

  return (
    `${count(e => e.state === 'open')} open, ${count(e => e.isStale)} stale, ` +
    `${count(e => e.state === 'mismatched')} mismatched, ${count(e => e.state === 'done')} done. ` +
    'Commit checks: /scratch-status.'
  )
}

// The whole board as a Markdown table: the /scratch reply where no pane is drawn.
export function summary(board: ScratchBoard): string {
  if (board.efforts.length === 0) {
    return 'No efforts in .scratch/.'
  }
  const closedStatuses = board.closedStatuses ?? []
  const rows = board.efforts.map(e => {
    const open = openFiles(e.files, closedStatuses).map(f => f.number || f.path).join(', ')
    return `| \`${e.slug}\` | ${e.state}${e.isStale ? ' (stale)' : ''} | ${open} | ${e.next} |`
  })

  return [
    '| Effort | State | Open | Next |',
    '|---|---|---|---|',
    ...rows,
    '',
    tally(board),
  ].join('\n')
}
