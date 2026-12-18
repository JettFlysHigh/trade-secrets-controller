#!/usr/bin/env node
// repo-check: lightweight privacy and release check for any repository (Node 20+, no dependencies).
// Source of truth: sovio-engineering-standards/checks/repo-check.mjs. Public repositories carry a pinned copy (see
// checks/README.md); keep REPO_CHECK_VERSION in step so a stale copy is easy to spot.
//
//   node repo-check.mjs                       # tracked files: sensitive files, personal paths/e-mails, account numbers
//   node repo-check.mjs --range A..B          # also: author/committer e-mails of the commits in A..B (new commits only)
//   node repo-check.mjs --public              # also: LICENSE present (or "license": "not-intended" in the config)
//   node repo-check.mjs --package DIR|ZIP [--sums SHA256SUMS.txt]   # check a release package's files and checksums
//
// Config (optional) .repo-check.json: {"public":false,"allowEmails":[],"allowUsernames":[],"ignorePaths":[],
//   "allowFiles":[],"license":"required"|"not-intended"}. A line containing "repo-check: allow" is skipped.
// Findings print masked values only (safe for public CI logs). Exit: 0 clean, 1 findings, 2 usage or internal error.
// Secrets/tokens are gitleaks' job; this script covers what gitleaks does not.
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';

export const REPO_CHECK_VERSION = '1.2.0';

const PERSONAL_DOMAINS = /@(gmail|googlemail|outlook|hotmail|live|msn|yahoo|ymail|icloud|me|mac|aol|gmx|proton|protonmail|pm|zoho|yandex|mail)\.[a-z.]{2,6}\b/i;
const EMAIL = /\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/g;
const PLACEHOLDER_LOCAL = /^(you|your[._-]?name|yourname|name|user|username|example|someone|somebody|john[._]?doe|jane[._]?doe|foo|bar|test|me|first[._]last|email)$/i;
const WIN_PATH = /\b[A-Za-z]:(?:\\{1,2}|\/)Users(?:\\{1,2}|\/)([A-Za-z0-9._-]+)/g;
const NIX_PATH = /(?:^|[\s"'`(=:,[])\/(?:Users|home)\/([A-Za-z][A-Za-z0-9._-]*)/g;
const GENERIC_USERS = new Set(['public', 'default', 'default user', 'all users', 'runneradmin', 'runner', 'username', 'yourname',
  'you', 'user', 'me', 'name', 'ubuntu', 'node', 'ec2-user', 'vscode', 'app', 'coder', 'pi', 'root', 'admin', 'shared',
  'example', 'someone', 'some', 'jdoe', 'john', 'jane', 'foo', 'test', 'tester', 'dev', 'developer', 'linuxbrew',
  'alice', 'bob', 'carol', 'dave', 'eve', 'mallory', 'first', 'firstname', 'last', 'max', 'jdoe', 'demo', 'guest', 'owner']);
const ACCOUNT = /\b(?:account|acct|brokerage|routing)\s*(?:no\.?|number|num|#|id)?\s*[:=#]?\s*["']?(\d[\d -]{4,}\d)\b/gi;
const CARD = /\b\d{4}([ -])\d{4}\1\d{4}\1\d{1,7}\b/g;
const IBAN = /\b[A-Z]{2}\d{2}(?: ?[A-Z0-9]{4}){3,7}(?: ?[A-Z0-9]{1,3})?\b/g;
const SENSITIVE_FILE = [
  [/(^|\/)\.env(\.(?!example$|sample$|template$|dist$)[^/]*)?$/i, 'environment file'],
  [/\.(pem|key|p12|pfx|jks|keystore|kdbx|ppk|asc|gpg)$/i, 'key or certificate store'],
  [/(^|\/)id_(rsa|dsa|ecdsa|ed25519)(\.pub)?$/i, 'SSH key'],
  [/(^|\/)(credentials|secrets?|service[-_]account|client[-_]secret)[^/]*\.(json|ya?ml|txt|ini|xml)$/i, 'credentials file'],
  [/\.(log|dmp|mdmp|hprof|har|pcap|pcapng|etl|evtx)$/i, 'log, dump or capture'],
  [/(^|\/)cookies?[^/]*\.(txt|json|sqlite)$/i, 'browser cookies'],
  [/(^|\/)(\.npmrc|\.pypirc|\.netrc|\.git-credentials|\.dockercfg)$/i, 'credential config'],
];
const SKIP_CONTENT = /(^|\/)(package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml|yarn\.lock|Cargo\.lock|poetry\.lock|uv\.lock|composer\.lock|Gemfile\.lock|go\.sum)$|\.(min\.js|map|png|jpe?g|gif|webp|ico|icns|svg|pdf|zip|gz|7z|exe|dll|woff2?|ttf|otf|mp[34]|wav|ogg|rbxl|rbxm|psd)$/i;

const mask = (s) => (s.length <= 4 ? '****' : `${s.slice(0, 2)}…${s.slice(-2)}`);
const maskEmail = (e) => { const [l, d] = e.split('@'); return `${l.slice(0, 2)}…@${d}`; };
const luhn = (digits) => { let sum = 0; for (let i = 0; i < digits.length; i++) { let n = +digits[digits.length - 1 - i]; if (i % 2) { n *= 2; if (n > 9) n -= 9; } sum += n; } return sum % 10 === 0; };
const ibanOk = (s) => { const t = s.replace(/ /g, ''); if (t.length < 15 || t.length > 34) return false; const r = (t.slice(4) + t.slice(0, 4)).replace(/[A-Z]/g, (c) => c.charCodeAt(0) - 55); let m = 0; for (const ch of r) m = (m * 10 + +ch) % 97; return m === 1; };
const allowedCommitEmail = (e, cfg) => /@users\.noreply\.github\.com$/i.test(e) || /^noreply@(github|anthropic)\.com$/i.test(e) || /\[bot\]@/i.test(e) || cfg.allowEmails.some((a) => a.toLowerCase() === e.toLowerCase());

function git(args, cwd) { return execFileSync('git', args, {cwd, encoding: 'utf8', maxBuffer: 256 * 1024 * 1024, stdio: ['ignore', 'pipe', 'pipe']}); }

export function loadConfig(root, extra = {}) {
  let cfg = {};
  const f = path.join(root, '.repo-check.json');
  if (fs.existsSync(f)) cfg = JSON.parse(fs.readFileSync(f, 'utf8'));
  return {public: false, allowEmails: [], allowUsernames: [], ignorePaths: [], allowFiles: [], license: 'required', ...cfg, ...extra};
}

const ignored = (rel, cfg) => rel === '.repo-check.json' || cfg.ignorePaths.some((p) => rel === p || rel.startsWith(p.endsWith('/') ? p : `${p}/`));

export function scanText(rel, text, cfg, out) {
  const users = new Set([...GENERIC_USERS, ...cfg.allowUsernames.map((u) => u.toLowerCase())]);
  const allowEmails = new Set(cfg.allowEmails.map((e) => e.toLowerCase()));
  const lines = text.split(/\r?\n/);
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (line.includes('repo-check: allow')) continue;
    const at = `${rel}:${i + 1}`;
    for (const re of [WIN_PATH, NIX_PATH]) {
      for (const m of line.matchAll(re)) {
        const u = m[1].replace(/[.]+$/, '');
        if (u.length > 2 && !users.has(u.toLowerCase()) && !/^(<|%|\$|\{)/.test(u)) out.push({rule: 'personal-path', at, msg: `home folder of user "${mask(u)}"`});
      }
    }
    for (const m of line.matchAll(EMAIL)) {
      const e = m[0];
      if (!PERSONAL_DOMAINS.test(e) || allowEmails.has(e.toLowerCase()) || PLACEHOLDER_LOCAL.test(e.split('@')[0])) continue;
      out.push({rule: 'personal-email', at, msg: `personal e-mail address ${maskEmail(e)}`});
    }
    for (const m of line.matchAll(ACCOUNT)) {
      const d = m[1].replace(/\D/g, '');
      if (d.length >= 6 && !/^(\d)\1+$/.test(d) && !/^(0123456789|123456)/.test(d)) out.push({rule: 'account-number', at, msg: `account-like number ${mask(d)}`});
    }
    for (const m of line.matchAll(CARD)) { const d = m[0].replace(/\D/g, ''); if (d.length >= 13 && luhn(d)) out.push({rule: 'card-number', at, msg: `card-like number ${mask(d)}`}); }
    for (const m of line.matchAll(IBAN)) if (ibanOk(m[0])) out.push({rule: 'iban', at, msg: `IBAN ${mask(m[0].replace(/ /g, ''))}`});
  }
}

export function checkFiles(root, files, cfg, out) {
  for (const rel of files) {
    if (ignored(rel, cfg)) continue;
    if (!cfg.allowFiles.includes(rel)) for (const [re, what] of SENSITIVE_FILE) if (re.test(rel)) { out.push({rule: 'sensitive-file', at: rel, msg: `${what} is tracked`}); break; }
    if (SKIP_CONTENT.test(rel)) continue;
    const full = path.join(root, rel);
    let st; try { st = fs.statSync(full); } catch { continue; }
    if (!st.isFile() || st.size > 2 * 1024 * 1024) continue;
    const buf = fs.readFileSync(full);
    if (buf.subarray(0, 8192).includes(0)) continue;
    scanText(rel, buf.toString('utf8'), cfg, out);
  }
}

export function checkCommits(root, range, cfg, out) {
  const log = git(['log', '--format=%h%x09%ae%x09%ce', range], root).trim();
  for (const line of log ? log.split('\n') : []) {
    const [h, a, c] = line.split('\t');
    for (const [who, e] of [['author', a], ['committer', c]]) if (!allowedCommitEmail(e, cfg)) out.push({rule: 'commit-email', at: h, msg: `${who} e-mail ${maskEmail(e)} is not a noreply address`});
  }
}

function walk(dir, base = dir, acc = []) {
  for (const e of fs.readdirSync(dir, {withFileTypes: true})) {
    const f = path.join(dir, e.name);
    if (e.isDirectory()) walk(f, base, acc); else acc.push(path.relative(base, f).split(path.sep).join('/'));
  }
  return acc;
}

export function checkSums(sumsFile, dir, out) {
  const lines = fs.readFileSync(sumsFile, 'utf8').split(/\r?\n/).filter(Boolean);
  if (!lines.length) out.push({rule: 'package-sums', at: sumsFile, msg: 'checksum file is empty'});
  for (const l of lines) {
    const m = l.match(/^([0-9a-f]{64})\s+\*?(.+)$/i);
    if (!m) { out.push({rule: 'package-sums', at: sumsFile, msg: `unreadable line "${l.slice(0, 40)}"`}); continue; }
    const f = path.join(dir, m[2].trim());
    if (!fs.existsSync(f)) { out.push({rule: 'package-sums', at: m[2], msg: 'listed file is missing'}); continue; }
    const h = createHash('sha256').update(fs.readFileSync(f)).digest('hex');
    if (h !== m[1].toLowerCase()) out.push({rule: 'package-sums', at: m[2], msg: 'SHA-256 does not match'});
  }
}

export function checkPackage(pkg, cfg, out) {
  let dir = pkg;
  if (/\.zip$/i.test(pkg)) {
    dir = fs.mkdtempSync(path.join(os.tmpdir(), 'repo-check-'));
    try { execFileSync('unzip', ['-q', pkg, '-d', dir], {stdio: 'ignore'}); } catch { execFileSync('tar', ['-xf', pkg, '-C', dir], {stdio: 'ignore'}); }
  }
  const files = walk(dir);
  checkFiles(dir, files, {...cfg, ignorePaths: []}, out);
  if (cfg.public) checkAiFiles(files, cfg, out);
  return dir;
}

// AI agent configuration and instructions (owner decision 2026-12-18): a public repository holds none of them. Its
// private project instructions live in sovio-engineering-standards projects/<name>/ and reach agents from there.
// "allowFiles" in .repo-check.json can list a reviewed exception (exact path).
// At any depth (a package usually has one top folder; agents read nested files too). Instruction file names are matched
// case-sensitively as the agents spell them, so ordinary docs such as docs/agents.md are not caught; tool folders and
// dotfiles case-insensitively.
const AI_NAMES = /(^|\/)(CLAUDE(\.local)?\.md|AGENTS(\.override)?\.md|GEMINI\.md)$/;
const AI_DOT = /(^|\/)(\.cursorrules|\.windsurfrules|\.clinerules|\.aider[^/]*|\.mcp\.json)$|(^|\/)(\.claude|\.agents|\.codex|\.cursor|\.gemini|\.windsurf|\.clinerules|\.roo|\.continue|\.junie)\/|^\.github\/(copilot-instructions\.md$|instructions\/|prompts\/|chatmodes\/)|^\.sovio\/handoffs\//i;
export const AI_PATH = {test: (f) => AI_NAMES.test(f) || AI_DOT.test(f)};
export function checkAiFiles(files, cfg, out) {
  for (const f of files) {
    if (AI_PATH.test(f.replace(/\\/g, '/')) && !cfg.allowFiles.includes(f)) out.push({rule: 'ai-config-public', at: f, msg: 'AI agent configuration or instructions in a public repository: remove it (private project instructions belong in sovio-engineering-standards projects/<name>/)'});
  }
}

export function run(argv, cwd = process.cwd()) {
  const arg = (n) => { const i = argv.indexOf(n); return i >= 0 ? argv[i + 1] : undefined; };
  if (argv.includes('--version')) { console.log(REPO_CHECK_VERSION); return 0; }
  const out = [];
  let root = cwd;
  try { root = git(['rev-parse', '--show-toplevel'], cwd).trim(); } catch { /* not a repository: package mode only */ }
  const cfg = loadConfig(root, argv.includes('--public') ? {public: true} : {});
  const pkg = arg('--package');
  if (pkg) {
    const dir = checkPackage(path.resolve(cwd, pkg), cfg, out);
    const sums = arg('--sums');
    if (sums) checkSums(path.resolve(cwd, sums), /\.zip$/i.test(pkg) ? path.dirname(path.resolve(cwd, pkg)) : dir, out);
  } else {
    const files = git(['ls-files', '-z'], root).split('\0').filter(Boolean);
    checkFiles(root, files, cfg, out);
    const range = arg('--range');
    if (range) checkCommits(root, range, cfg, out);
    if (cfg.public) checkAiFiles(files, cfg, out);
    if (cfg.public && cfg.license !== 'not-intended' && !files.some((f) => /^(LICEN[CS]E|COPYING)(\.(md|txt))?$/i.test(f))) out.push({rule: 'license', at: '.', msg: 'public repository without a LICENSE file (add one, or set "license": "not-intended")'});
  }
  // Personal e-mail addresses in the CONTENT of a private repository (contact pages, configs) are warnings; they fail
  // only where they would be published: public repositories and release packages. Commit e-mails fail everywhere.
  const soft = !pkg && !cfg.public;
  const warnings = soft ? out.filter((f) => f.rule === 'personal-email') : [];
  const errors = out.filter((f) => !warnings.includes(f));
  const gha = !!process.env.GITHUB_ACTIONS;
  for (const f of warnings) console.log(gha ? `::warning::[${f.rule}] ${f.at} ${f.msg} (private repository: allowed; fails if it is made public)` : `warning [${f.rule}] ${f.at}  ${f.msg}`);
  for (const f of errors) {
    const [file, line] = f.at.split(':');
    console.log(gha ? `::error${/\//.test(file) || /\./.test(file) ? ` file=${file}${line ? `,line=${line}` : ''}` : ''}::[${f.rule}] ${f.msg}` : `[${f.rule}] ${f.at}  ${f.msg}`);
  }
  console.log(errors.length ? `repo-check ${REPO_CHECK_VERSION}: ${errors.length} finding(s). Fix them, list a reviewed exception in .repo-check.json, or mark the line "repo-check: allow".` : `repo-check ${REPO_CHECK_VERSION}: clean${warnings.length ? ` (${warnings.length} warning(s))` : ''}`);
  return errors.length ? 1 : 0;
}

if (process.argv[1] && import.meta.url === `file://${process.argv[1].replace(/\\/g, '/').replace(/^(?=[A-Za-z]:)/, '/')}` || process.argv[1]?.endsWith('repo-check.mjs')) {
  try { process.exitCode = run(process.argv.slice(2)); } catch (e) { console.error(`repo-check error: ${e.message}`); process.exitCode = 2; }
}
