#!/usr/bin/env node
// PostToolUse hook: load `.claude/rules/*.md` path-scoped rules for files in a worktree outside the project folder.
//
// Claude Code matches a rule's `paths:` globs only under the folder that holds the rule's `.claude`, so a session
// started in the primary clone gets no path-scoped rule while it works in a sibling worktree. This hook matches the
// same globs against the file's path inside its own linq2db checkout and adds the rule text once per session (and once
// per subagent). Files under the project folder are left to the built-in loader.
//
// Wire in .claude/settings.local.json (gitignored) under hooks.PostToolUse with matcher "Read|Edit|Write" AND under
// hooks.SessionStart with matcher "compact": compaction drops the text, so the markers are cleared and it loads again.
// Payload (stdin JSON): { session_id, agent_id?, cwd, hook_event_name, tool_input: { file_path } }. Never blocks.

const fs = require('fs');
const path = require('path');

const RULES_DIR = path.join(__dirname, '..', 'rules');
const norm = p => path.resolve(p).replace(/\\/g, '/');

function checkoutRoot(file) {
    for (let dir = path.dirname(file); ; dir = path.dirname(dir)) {
        if (fs.existsSync(path.join(dir, '.git'))) return fs.existsSync(path.join(dir, 'linq2db.slnx')) ? norm(dir) : null;
        if (dir === path.dirname(dir)) return null;
    }
}

function globToRegex(glob) {
    const body = glob.replace(/\*\*\/|\*\*|\*|\?|[.+^${}()|[\]\\]/g, t =>
        t === '**/' ? '(?:.*/)?' : t === '**' ? '.*' : t === '*' ? '[^/]*' : t === '?' ? '[^/]' : '\\' + t);
    return new RegExp(`^${body}$`, 'i');
}

function parseRule(file) {
    const m = fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '').match(/^---\r?\n([\s\S]*?)\r?\n---\r?\n([\s\S]*)$/);
    if (!m) return null;
    const globs = [...m[1].matchAll(/^\s*-\s*["']?(.+?)["']?\s*$/gm)].map(g => g[1]);
    return globs.length ? { globs, text: m[2].trim() } : null;
}

let input = '';
process.stdin.on('data', c => (input += c));
process.stdin.on('end', () => {
    try {
        const data = JSON.parse(input || '{}');
        const session = String(data.session_id || '');
        const agent = String(data.agent_id || 'main');
        if (!/^[\w-]+$/.test(session) || !/^[\w-]+$/.test(agent)) return;

        const project = process.env.CLAUDE_PROJECT_DIR || path.join(__dirname, '..', '..');
        const markers = path.join(project, '.build', '.agents', 'path-rules', session);

        if (data.hook_event_name === 'SessionStart') {
            fs.rmSync(markers, { recursive: true, force: true });
            return;
        }

        const target = data.tool_input && data.tool_input.file_path;
        if (!target) return;
        const file = norm(path.resolve(data.cwd || project, target));
        if (file.toLowerCase().startsWith(norm(project).toLowerCase() + '/')) return;

        const root = checkoutRoot(file);
        if (!root) return;
        const relative = file.slice(root.length + 1);

        const parts = [];
        for (const name of fs.readdirSync(RULES_DIR).filter(n => n.endsWith('.md')).sort()) {
            const rule = parseRule(path.join(RULES_DIR, name));
            if (!rule || !rule.globs.some(g => globToRegex(g).test(relative))) continue;
            fs.mkdirSync(markers, { recursive: true });
            // 'wx' is atomic, so parallel tool calls add a rule once.
            try { fs.closeSync(fs.openSync(path.join(markers, `${agent}.${name}`), 'wx')); }
            catch (e) { if (e.code === 'EEXIST') continue; throw e; }
            parts.push(`Contents of ${norm(path.join(RULES_DIR, name))} (applies to ${relative}):\n\n${rule.text}`);
        }
        if (parts.length === 0) return;

        process.stdout.write(JSON.stringify({
            hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: parts.join('\n\n') },
        }));
    } catch (e) {
        // A hook fault must not block real work.
        process.stderr.write(`worktree-path-rules: ${e}\n`);
    }
});
