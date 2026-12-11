// Companion pane and MCP stdio server. Claude's pure models own every board transition.
import { Database } from 'bun:sqlite'
import { mkdirSync, realpathSync } from 'node:fs'
import { readdir, readFile, lstat } from 'node:fs/promises'
import { homedir } from 'node:os'
import { join } from 'node:path'
import { createInterface } from 'node:readline'
import * as tickets from '../hooks/mods/ticket-board'
import * as scratch from '../hooks/mods/scratch-scan'
import { duration } from '../hooks/mods/workers-model'
import type { TicketBoard } from '../types'

process.umask(0o077)
const home = join(process.env.CODEX_HOME || join(homedir(), '.codex'), 'leek-skills')
mkdirSync(home, { recursive: true })
const db = new Database(join(home, 'state.db'))
db.exec(`PRAGMA busy_timeout=5000;
  CREATE TABLE IF NOT EXISTS viewers(project TEXT, slug TEXT, seen INTEGER, PRIMARY KEY(project,slug));
  CREATE TABLE IF NOT EXISTS boards(project TEXT, kind TEXT, slug TEXT, data TEXT, changed INTEGER,
    PRIMARY KEY(project,kind,slug))`)
function git(...args: string[]) {
  const result = Bun.spawnSync(['git', ...args], { stderr: 'ignore' })
  return result.success ? result.stdout.toString().trim() : ''
}
const project = realpathSync(git('rev-parse', '--path-format=absolute', '--git-common-dir') || process.cwd())
const root = git('rev-parse', '--show-toplevel') || process.cwd()

const update = db.transaction((input: Record<string, unknown>) => {
  const change = tickets.parseUpdate(input)
  if (typeof change === 'string') throw Error(change)
  const key = [project, change.kind, change.board]
  const row = db.query('SELECT data FROM boards WHERE project=? AND kind=? AND slug=?').get(...key) as {data:string}|null
  const previous: TicketBoard|null = row ? JSON.parse(row.data) : null
  const problem = tickets.validateChange(previous, change)
  if (problem) throw Error(problem)
  let board = previous
  if (!tickets.isReadOnlyQuery(input)) {
    board = tickets.apply(previous, change, Date.now())
    db.run('INSERT OR REPLACE INTO boards VALUES (?,?,?,?,?)', [...key, JSON.stringify(board), Date.now()])
  }
  const visible = db.query("SELECT 1 FROM viewers WHERE project=? AND slug IN ('',?) AND seen>?").get(project,change.board,Date.now()-5500)
  return [visible ? 'A pane shows this run.' : 'No pane confirmed. Keep posting progress in chat.', ...(board ?
    [tickets.title(board), tickets.summary(board), ...tickets.pending(board)] : ['No board yet.'])].join('\n')
})

const reader: scratch.Reader = {
  async list(path) {
    if ((await lstat(path)).isSymbolicLink()) return []
    return Promise.all((await readdir(path, {withFileTypes:true})).map(async entry => ({
      name: entry.name, kind: entry.isFile() ? 'file' as const : entry.isDirectory() ? 'dir' as const : 'other' as const,
      mtimeMs: (await lstat(join(path, entry.name))).mtimeMs,
    })))
  },
  async read(path) {
    if (!(await lstat(path)).isFile()) return ''
    return readFile(path, 'utf8')
  },
  async commitTimes(paths) {
    const times = new Map<string,number>()
    if (paths.length) {
      let time = 0
      for (const line of git('-C',root,'log','--format=@%ct','--name-only','--',...paths).split('\n')) {
        if (/^@\d+$/.test(line)) time = Number(line.slice(1))*1000
        else if (line && !times.has(line)) times.set(line,time)
      }
    }
    return times
  }
}

function render(board: TicketBoard) {
  const rows = [tickets.title(board), tickets.summary(board)]
  if (tickets.hasStack(board)) rows.push('Safe to merge  '+(tickets.chainTokens(board).join(' ') || 'none'), ...tickets.stackWarnings(board))
  for (const t of board.tickets) rows.push([tickets.ticketMark(t.status),t.number,t.status,t.title,t.note,tickets.ticketTime(t,Date.now())].filter(Boolean).join('  '))
  for (const f of board.findings ?? []) rows.push([f.status, f.title, f.note].join('  '))
  for (const o of board.open ?? []) rows.push([tickets.openMark(o),o.kind,o.title,o.where].join('  '))
  return rows
}

async function dashboard(slug?: string) {
  const rows = ['WORKERS']
  if (db.query("SELECT 1 FROM sqlite_master WHERE name='workers'").get()) {
    const workers = db.query('SELECT * FROM workers WHERE project=? ORDER BY changed DESC LIMIT 12').all(project) as {
      id:string, role:string, started:number, changed:number, state:string, latest:string, tools:number
    }[]
    for (const w of workers) {
      const active = w.state === 'running'
      const state = active && Date.now()-w.changed>900000 ? 'last seen '+duration(Date.now()-w.changed)+' ago' : w.state
      const tools = w.tools ? w.tools+(w.tools===1?' tool · ':' tools · ')+w.latest : ''
      rows.push([w.role,w.id.slice(-6),state,duration((active ? Date.now() : w.changed)-w.started),tools].join('  '))
    }
  }
  if (rows.length === 1) rows.push('No observed workers')
  rows.push('', 'TICKETS')
  const boards = db.query('SELECT data FROM boards WHERE project=? AND (? IS NULL OR slug=?) ORDER BY changed DESC').all(project,slug??null,slug??null) as {data:string}[]
  for (const row of boards) rows.push(...render(JSON.parse(row.data)), '')
  if (!boards.length) rows.push('No board yet')
  rows.push('', 'SCRATCH', scratch.summary(await scratch.scan(reader, join(root,'.scratch'),Date.now(),slug)))
  return rows.join('\n').replace(/[\x00-\x09\x0b-\x1f\x7f-\x9f]/g,'')
}

// Newline-delimited JSON-RPC, tools only. Never put progress logs on stdout.
async function serve() {
  for await (const line of createInterface({input:process.stdin})) {
    let id = null
    try {
      const req = JSON.parse(line)
      if (req.id === undefined) continue
      id = req.id
      let result
      switch (req.method) {
        case 'initialize':
          result = { protocolVersion:'2025-06-18', capabilities:{tools:{}}, serverInfo:{name:'leek-skills',version:'1.0.0'} }
          break
        case 'ping': result = {}; break
        case 'tools/list':
          result = {tools:[{name:'ticket_board',description:'Update or query the local ticket board for this repository.',inputSchema:tickets.SCHEMA}]}
          break
        case 'tools/call':
          if (req.params?.name !== 'ticket_board') throw Error('Unknown tool')
          result = {content:[{type:'text',text:update.immediate(req.params.arguments)}]}
          break
        default: console.log(JSON.stringify({jsonrpc:'2.0',id,error:{code:-32601,message:'Unknown method'}})); continue
      }
      console.log(JSON.stringify({jsonrpc:'2.0',id,result}))
    } catch (e) {
      console.log(JSON.stringify({jsonrpc:'2.0',id,error:{code:-32602,message:String(e)}}))
    }
  }
}

const [mode,slug] = process.argv.slice(2)
if (mode === 'mcp') await serve()
else if (mode === 'update') console.log(JSON.stringify({reply:update.immediate(JSON.parse(await Bun.stdin.text()))}))
else if (mode === 'watch' && process.stdout.isTTY) {
  for (;;) {
    const screen = await dashboard(slug)
    process.stdout.write('\x1b[H\x1b[2J'+screen+'\n')
    db.run('INSERT OR REPLACE INTO viewers VALUES (?,?,?)',[project,slug??'',Date.now()])
    await Bun.sleep(2000)
  }
} else console.log(await dashboard(slug || (mode === 'show' || mode === 'watch' ? undefined : mode)))
