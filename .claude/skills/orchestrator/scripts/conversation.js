// Look up a provider conversation without starting the provider.
const fs = require('node:fs');
const path = require('node:path');
const [agent, folder, terminal, started] = process.argv.slice(2);
const home = process.env.HOME || require('node:os').homedir();
const since = Number(started) * 1000;
const validId = id => typeof id === 'string' && /^[A-Za-z0-9][A-Za-z0-9_.-]*$/.test(id);
const normalize = value => {
  const slashes = (value || '').replaceAll('\\', '/');
  return /^[A-Za-z]:\//.test(slashes) ? slashes.toLowerCase() : slashes;
};

function workerConversation() {
  if (!terminal || !process.env.APPDATA) return;
  const file = path.join(process.env.APPDATA, 'orca', 'orchestration.db');
  if (!fs.existsSync(file)) return;
  try {
    const { DatabaseSync } = require('node:sqlite');
    const db = new DatabaseSync(file, { readOnly: true });
    try {
      const rows = db.prepare(
        'SELECT resume_session FROM worker_terminal_resources WHERE terminal_handle = ?'
      ).all(terminal);
      const ids = new Set(rows.filter(row => row.resume_session).map(row => {
        const resume = JSON.parse(row.resume_session);
        const session = resume.providerSession;
        if (resume.agent === agent && session && (!session.cwd || normalize(session.cwd) === normalize(folder))) {
          return session.id;
        }
      }).filter(validId));
      if (ids.size === 1) return [...ids][0];
    } finally {
      db.close();
    }
  } catch {
    // Older Node and Orca versions may not have this source.
  }
}

function files(directory) {
  try {
    return fs.readdirSync(directory).filter(name => name.endsWith('.jsonl'))
      .map(name => path.join(directory, name));
  } catch {
    return [];
  }
}

function* entries(file) {
  try {
    if (fs.statSync(file).mtimeMs < since) return;
    for (const line of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
      try {
        yield JSON.parse(line);
      } catch {
        // The last line can still be in the process of being written.
      }
    }
  } catch {
    // A provider can rotate a log during lookup.
  }
}

function* transcripts() {
  if (agent === 'claude') {
    const slug = Buffer.from(folder).reduce((out, byte) => {
      const char = String.fromCharCode(byte);
      return out + (/[A-Za-z0-9]/.test(char) ? char : '-');
    }, '');
    const project = path.join(process.env.CLAUDE_CONFIG_DIR || path.join(home, '.claude'), 'projects', slug);
    for (const file of files(project)) {
      for (const entry of entries(file)) {
        if (entry?.sessionId === path.basename(file, '.jsonl') && entry.cwd) {
          yield { id: entry.sessionId, cwd: entry.cwd, timestamp: entry.timestamp };
          break;
        }
      }
    }
  } else if (agent === 'codex') {
    const sessions = path.join(process.env.CODEX_HOME || path.join(home, '.codex'), 'sessions');
    // A new rollout lives under today's local date. Include yesterday at midnight.
    for (const day of [new Date(), new Date(Date.now() - 86400000)]) {
      const directory = path.join(sessions, String(day.getFullYear()),
        String(day.getMonth() + 1).padStart(2, '0'), String(day.getDate()).padStart(2, '0'));
      for (const file of files(directory)) {
        for (const entry of entries(file)) {
          if (entry?.type === 'session_meta') {
            yield entry.payload;
            break;
          }
        }
      }
    }
  } else if (agent === 'antigravity') {
    const log = path.join(home, '.gemini', 'antigravity-cli', 'history.jsonl');
    const seen = new Set();
    for (const entry of entries(log)) {
      if (!entry || seen.has(entry.conversationId)) continue;
      seen.add(entry.conversationId);
      let timestamp = entry.timestamp;
      if (!timestamp && validId(entry.conversationId)) {
        try {
          timestamp = fs.statSync(path.join(path.dirname(log), 'brain', entry.conversationId)).birthtimeMs;
        } catch {
          continue;
        }
      }
      yield { id: entry.conversationId, cwd: entry.workspace, timestamp };
    }
  }
}

const worker = workerConversation();
if (worker) {
  console.log(worker);
} else if (Number.isFinite(since) && since > 0) {
  const ids = new Set();
  for (const entry of transcripts()) {
    if (!entry || !validId(entry.id) || normalize(entry.cwd) !== normalize(folder)) continue;
    const timestamp = typeof entry.timestamp === 'number' ? entry.timestamp : Date.parse(entry.timestamp);
    if (timestamp >= since) ids.add(entry.id);
  }
  if (ids.size === 1) console.log([...ids][0]);
}
