#!/usr/bin/env node
// Sovio Decision & Quality gate (portable: Node >= 20, no dependencies; the same file is used in every Sovio repo).
// SINGLE SOURCE: sovio-engineering-standards checks/sovio-quality.mjs. Repositories carry a copy at scripts/sovio-quality.mjs;
// never edit a copy - change the source, bump SOVIO_QUALITY_VERSION, and copy it again (the SessionStart audit flags old copies).
// Standard: docs/sovio-decision-quality-standard.md. Repo-specific rules + capability baseline: .sovio/quality.json.
//
//   node scripts/sovio-quality.mjs check --base origin/main [--head HEAD] [--report out.md] [--json out.json]
//   node scripts/sovio-quality.mjs fingerprint --base origin/main      # what a review record must pin
//
// What it does for a change (base...head):
//   1. Classifies it: Level A (automatic), B (independent technical review) or C (owner decision), from the rules.
//   2. Protects the capability baseline: a capability removed from the baseline, or whose evidence (file / symbol)
//      disappears, is a finding at the capability's level - legitimate redesigns update the evidence in the same PR.
//   3. Requires evidence: B needs an approving review record pinned to this exact diff (.sovio/reviews/*.json);
//      C additionally needs an owner decision record, pinned to the same diff, that names every C finding and explains
//      it in plain English (.sovio/decisions/*.json). Missing evidence = exit 1 (the CI check fails and the PR shows why).
//   CI runs the BASE branch's copy of this script (so a PR cannot weaken the code that judges it) - see the workflow.
//   4. Writes a change-impact report (Markdown) that also lists what this check can NOT verify.
// Limits (by design, stated in the report): records are files in the PR, so their authenticity rests on branch
// protection + the owner merging; subjective creative quality is not judged here (it has its own QA); tests run in CI.
// Review provenance: a JSON record states WHO reviewed (reviewer_kind) but proves nothing - it is labelled
// "procedural". A GitHub review (--github-reviews, fetched by CI with the job token) is authenticated by GitHub: an
// APPROVED review by someone other than the PR author on the exact head commit counts on its own.
// Fingerprint: routine handoff files listed in the BASE config's fingerprint_exclude do not change the fingerprint, so a
// handoff update does not void a review; everything else (code, docs, rules) does.
import {execFileSync} from 'node:child_process';
import {createHash} from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

export const SOVIO_QUALITY_VERSION = '2.0.0';
const LEVELS = {A: 0, B: 1, C: 2};
const RECORD_DIRS = ['.sovio/reviews', '.sovio/decisions'];
const DECISION_FIELDS = ['what', 'why', 'if_nothing', 'recommendation', 'alternatives', 'cost', 'risks', 'reversible',
  'evidence', 'approved_by', 'quote'];
export const REVIEWER_KINDS = ['claude-subagent', 'external-ai', 'human'];   // what a JSON record may claim (never proof)
const TRUSTED_ASSOCIATIONS = ['OWNER', 'MEMBER', 'COLLABORATOR'];
const SCAN_MAX_BYTES = 32 << 20;      // larger files are not scanned line by line: they become a Level B finding

// '**' is [\s\S]* (not '.*'): a file name containing a newline must still match (review round 7)
export const globToRegExp = (g) => new RegExp('^' + g.split('**').map((part) => part.split('*').map((s) =>
  s.replace(/[.+^${}()|[\]\\]/g, '\\$&').replace(/\?/g, '[^/]')).join('[^/]*')).join('[\\s\\S]*') + '$');
const matches = (file, globs = []) => globs.some((g) => globToRegExp(g).test(file));

const HUNK = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/;
const HEADER_PREFIXES = ['diff --git ', 'index ', '--- ', '+++ ', 'old mode ', 'new mode ', 'deleted file mode ', 'new file mode ',
  'similarity index ', 'dissimilarity index ', 'rename from ', 'rename to ', 'copy from ', 'copy to ', 'Binary files '];

/**
 * Added and removed content lines of a unified diff, parsed BY STRUCTURE (independent review of the merge controller,
 * 2026-11-26): file headers (`diff --git`, `---`, `+++` ...) exist only before the first `@@` of a file section; inside
 * a hunk the `@@` line counts decide how many lines belong to it and each line is classified by its FIRST character
 * only. A content line `++x` (an added "+x") or `--x` (a removed "-x") is therefore scanned, never mistaken for a
 * header. Returns null when the text does not parse (the caller fails closed).
 */
export const parseDiffLines = (text) => {
  const added = [], removed = [];
  const lines = String(text ?? '').split('\n');
  if (lines.length && lines[lines.length - 1] === '') lines.pop();
  let i = 0;
  while (i < lines.length) {
    const m = HUNK.exec(lines[i]);
    if (!m) {
      const l = lines[i];
      if (l.startsWith('\\') || HEADER_PREFIXES.some((h) => l.startsWith(h))) { i++; continue; }
      return null;
    }
    let oldLeft = m[2] === undefined ? 1 : Number(m[2]);
    let newLeft = m[4] === undefined ? 1 : Number(m[4]);
    i++;
    while ((oldLeft > 0 || newLeft > 0) && i < lines.length) {
      const l = lines[i], c = l.slice(0, 1);
      if (c === '+' && newLeft > 0) { added.push(l.slice(1)); newLeft--; }
      else if (c === '-' && oldLeft > 0) { removed.push(l.slice(1)); oldLeft--; }
      else if (c === ' ' && oldLeft > 0 && newLeft > 0) { oldLeft--; newLeft--; }
      else if (c !== '\\') return null;
      i++;
    }
    if (oldLeft || newLeft) return null;
  }
  return {added, removed};
};

/** A Git view of base...head (merge base), or an injected fake for tests. */
export const gitView = (cwd, base, head = 'HEAD') => {
  const git = (...a) => execFileSync('git', a, {cwd, encoding: 'utf8', maxBuffer: 64 << 20, stdio: ['ignore', 'pipe', 'ignore']});
  let mb;
  try { mb = git('merge-base', base, head).trim(); } catch {
    // shallow clones have no merge base: compare with the base commit itself (CI checks out full history)
    try { mb = git('rev-parse', '--verify', `${base}^{commit}`).trim(); } catch { throw new Error(`base ${base} not found (fetch it first)`); }
  }
  const show = (rev, f) => { try { return git('show', `${rev}:${f}`); } catch { return null; } };
  // handoff files the BASE config lists (a PR cannot exclude its own files) do not change the fingerprint
  let exclude = [];
  try { exclude = (JSON.parse(show(mb, '.sovio/quality.json') ?? '{}').fingerprint_exclude ?? []).filter((g) => typeof g === 'string'); } catch { exclude = []; }
  // -z: paths exactly as stored (without it git quotes non-ASCII names and every rule misses them - review round 6)
  const changes = [];
  const fields = git('diff', '--name-status', '-z', '-M', `${mb}..${head}`).split('\0');
  for (let i = 0; i < fields.length && fields[i];) {
    const st = fields[i++];
    if (st[0] === 'R' || st[0] === 'C') { const from = fields[i++], to = fields[i++]; changes.push({status: st[0], file: to, from}); }
    else { const f = fields[i++]; changes.push({status: st[0], file: f, from: f}); }
  }
  const lit = (f) => `:(literal)${f}`;   // a file name is never a pathspec pattern
  // A PR's own .gitattributes (e.g. "* -diff") must never hide content from the gate (review round 4): the fingerprint
  // is built from blob hashes (attributes do not apply), and content rules read one file at a time with --text and no
  // drivers (below) - never the whole diff as text (review rounds 5 and 7: asset batches are 85-279 MB as text).
  const NO_DRIVERS = ['--no-textconv', '--no-ext-diff'];
  // --raw -z --no-abbrev: status, modes, paths and the FULL 40-character blob hashes of both sides pin every file's
  // exact content, independent of core.abbrev (review round 8: --full-index does not apply to --raw), and the output
  // stays small whatever the size of the change (review round 7: a full text diff can exceed the buffer)
  // entries are sorted here (a local diff.orderFile must not change the fingerprint) and submodules are never ignored
  const raw = git('diff', '--raw', '-z', '--no-abbrev', '--no-renames', '--ignore-submodules=none', `${mb}..${head}`, '--', '.',
    ...RECORD_DIRS.map((d) => `:(exclude)${d}`), ...exclude.map((g) => `:(exclude,glob)${g}`)).split('\0');
  const entries = [];
  for (let i = 0; i + 1 < raw.length; i += 2) entries.push(`${raw[i]}\0${raw[i + 1]}`);
  const diffText = entries.sort().join('\0');
  const sizes = (rev) => {   // one ls-tree per side: path -> blob size
    const m = new Map();
    try {
      for (const l of git('ls-tree', '-r', '-l', '-z', rev).split('\0')) {
        const tab = l.indexOf('\t');
        if (tab > 0) m.set(l.slice(tab + 1), Number(l.slice(0, tab).trim().split(/\s+/)[3]) || 0);
      }
    } catch { /* empty tree */ }
    return m;
  };
  const headSizes = sizes(head), baseSizes = sizes(mb);
  const oversize = changes.filter((c) => c.status !== 'D' && Math.max(headSizes.get(c.file) ?? 0, baseSizes.get(c.from) ?? 0) > SCAN_MAX_BYTES).map((c) => c.file);
  const lineCache = new Map();
  let headSha = head;
  try { headSha = git('rev-parse', head).trim(); } catch { /* keep the ref */ }
  return {
    base: mb, head, headSha, changes, fingerprintExclude: exclude, fingerprint: createHash('sha256').update(diffText).digest('hex'),
    at: (rev, f) => show(rev === 'base' ? mb : head, f),
    oversize,
    lines: (f) => {
      if (lineCache.has(f)) return lineCache.get(f);
      let out = {added: [], removed: []};
      if (!oversize.includes(f)) {          // too large to scan: an explicit finding instead (evaluate)
        const d = execFileSync('git', ['diff', '--text', ...NO_DRIVERS, '-U0', `${mb}..${head}`, '--', lit(f)],
          {cwd, encoding: 'utf8', maxBuffer: 4 * SCAN_MAX_BYTES + (16 << 20), stdio: ['ignore', 'pipe', 'ignore']});
        // structural parse: a content line starting with "++" / "--" is content, not a header
        out = parseDiffLines(d) ?? {added: [], removed: [], unparsed: true};
      }
      lineCache.set(f, out);
      return out;
    },
    list: (dir) => { try { return git('ls-tree', '--name-only', '-z', `${head}:${dir}`).split('\0').filter(Boolean); } catch { return []; } },
  };
};

const getPath = (obj, p) => p.split('.').reduce((o, k) => (o && typeof o === 'object' ? o[k] : undefined), obj);
const parseJson = (t) => { try { return t === null ? null : JSON.parse(t); } catch { return null; } };

/** A rule key's concrete values in base and head; `prefix.*.suffix` expands to every entry of the map at `prefix`
 * (entry names are used as they are, so a name containing a dot cannot hide from the check). */
const expandKey = (k, a, b) => {
  const i = k.indexOf('.*.');
  if (i < 0) return [{label: k, va: getPath(a, k), vb: getPath(b, k)}];
  const pre = k.slice(0, i), suf = k.slice(i + 3);
  const ma = getPath(a, pre), mb = getPath(b, pre);
  const keysOf = (m) => (m && typeof m === 'object' ? Object.keys(m) : []);
  const val = (m, id) => { const e = m && typeof m === 'object' ? m[id] : undefined; return e && typeof e === 'object' ? getPath(e, suf) : undefined; };
  return [...new Set([...keysOf(ma), ...keysOf(mb)])].map((id) => ({label: `${pre}[${JSON.stringify(id)}].${suf}`, va: val(ma, id), vb: val(mb, id)}));
};

/** Evaluate one rule against the change; returns findings. */
const evalRule = (rule, view) => {
  const out = [];
  const add = (file, detail) => out.push({id: `${rule.id}:${file}`, rule: rule.id, level: rule.level, file, detail, why: rule.why});
  // exclude_globs carve a part out of THIS rule only (e.g. .claude/skills/** is judged by agent-rules); a rename counts
  // when either side is in the rule's scope
  const inRule = (f) => f != null && matches(f, rule.globs) && !matches(f, rule.exclude_globs ?? []);
  for (const c of view.changes) {
    if (rule.globs && !inRule(c.file) && !inRule(c.from)) continue;
    if (rule.file && c.file !== rule.file) continue;
    switch (rule.kind) {
      case 'path': add(c.file, `changed (${c.status})`); break;
      case 'deleted':
        if (c.status === 'D') add(c.file, 'deleted');
        else if (c.status === 'R' && matches(c.from, rule.globs) && !matches(c.file, rule.globs)) add(c.from, `moved out to ${c.file}`);
        break;
      case 'added-pattern': case 'removed-pattern': {
        if (c.status === 'D' && rule.kind === 'added-pattern') break;
        const {added, removed, unparsed} = view.lines(c.file);
        if (unparsed) { add(c.file, 'the diff could not be parsed, so this rule could not read it (fail closed)'); break; }
        const re = new RegExp(rule.pattern, 'i');
        const hit = (rule.kind === 'added-pattern' ? added : removed).find((l) => re.test(l));
        if (hit) add(c.file, `${rule.kind === 'added-pattern' ? 'adds' : 'removes'}: ${hit.trim().slice(0, 140)}`);
        break;
      }
      case 'json-increase': {
        // a key the base does not have yet is compared with `assume_base` (the value in force without it), so ADDING
        // a key with a higher value is an increase too; a key absent on both sides changed nothing. `map.*.field`
        // checks every entry of a map (e.g. per-episode ceilings): a new entry is compared with assume_base[key].
        const a = parseJson(view.at('base', c.file)), b = parseJson(view.at('head', c.file));
        for (const k of rule.keys) {
          for (const {label, va, vb} of expandKey(k, a, b)) {
            const inBase = va !== undefined;
            const x = Number(inBase ? va : rule.assume_base?.[k]), y = Number(vb);
            if (!inBase && vb === undefined) continue;
            if (Number.isFinite(x) && (!Number.isFinite(y) || y > x)) add(`${c.file}#${label}`, `${label}: ${x} -> ${JSON.stringify(vb)}`);
          }
        }
        break;
      }
      case 'json-value-change': {
        // a value change from what was in force (base value, or `assume_base` when the file is new)
        const a = parseJson(view.at('base', c.file)), b = parseJson(view.at('head', c.file));
        for (const k of rule.keys) {
          const x = a ? getPath(a, k) : rule.assume_base?.[k], y = b ? getPath(b, k) : undefined;
          if (JSON.stringify(x) !== JSON.stringify(y)) add(`${c.file}#${k}`, `${k}: ${JSON.stringify(x)} -> ${JSON.stringify(y)}`);
        }
        break;
      }
      case 'number-change': {
        const re = new RegExp(rule.pattern, 'gim');
        const nums = (t) => [...(t ?? '').matchAll(re)].map((m) => Number(m[1]));
        const a = nums(view.at('base', c.file)), b = nums(view.at('head', c.file));
        a.forEach((x, i) => {
          const y = b[i];
          const bad = y === undefined || (rule.direction === 'increase' ? y > x : rule.direction === 'decrease' ? y < x : y !== x);
          if (bad) add(`${c.file}#${i}`, `${rule.label ?? 'value'}: ${x} -> ${y ?? 'removed'}`);
        });
        break;
      }
      default: throw new Error(`unknown rule kind ${rule.kind} (${rule.id})`);
    }
  }
  return out;
};

/** Capability baseline: removed capabilities and lost evidence. */
const evalCapabilities = (view, cfgPath) => {
  const out = [];
  const base = parseJson(view.at('base', cfgPath))?.capabilities ?? [];
  const head = parseJson(view.at('head', cfgPath))?.capabilities ?? [];
  const headIds = new Set(head.map((c) => c.id));
  const has = (rev, ev) => {
    const [f, sym] = ev.split('::');
    const t = view.at(rev, f);
    return t !== null && (!sym || t.includes(sym));
  };
  for (const c of base) {
    const lvl = c.level_if_removed ?? 'C';
    if (!headIds.has(c.id)) {
      out.push({id: `capability-removed:${c.id}`, rule: 'capability-removed', level: lvl, file: cfgPath,
        detail: `capability "${c.title}" removed from the baseline`, why: 'Removing or degrading a capability is an owner decision.'});
      continue;
    }
    for (const ev of c.evidence ?? []) {
      if (has('base', ev) && !has('head', ev)) {
        out.push({id: `capability-evidence:${c.id}:${ev}`, rule: 'capability-evidence', level: lvl, file: ev.split('::')[0],
          detail: `evidence for "${c.title}" disappeared: ${ev}`,
          why: 'Show the capability still works (update its evidence in the baseline) or get the owner decision for the trade-off.'});
      }
    }
  }
  const hc = head.find((c) => !c.id || !c.title || !Array.isArray(c.evidence) || !c.evidence.length);
  if (hc) out.push({id: 'capability-baseline-invalid', rule: 'capability-baseline', level: 'B', file: cfgPath,
    detail: 'every capability needs id, title and evidence', why: 'A capability without evidence cannot be protected.'});
  return out;
};

const readRecords = (view, dir) => view.list(dir).filter((f) => f.endsWith('.json'))
  .map((f) => ({file: `${dir}/${f}`, data: parseJson(view.at('head', `${dir}/${f}`))}));
const strList = (v) => Array.isArray(v) && v.every((x) => typeof x === 'string');

/** GitHub-authenticated reviews (the API's /pulls/N/reviews list): each user's LATEST review on the head commit. */
export const githubReviewState = (reviews, author, headSha) => {
  const latest = new Map();
  for (const r of Array.isArray(reviews) ? reviews : []) {
    const who = r?.user?.login;
    if (!who || who === author || r.commit_id !== headSha || !['APPROVED', 'CHANGES_REQUESTED'].includes(r.state)) continue;
    // an approval counts only from a person with access to the repository, never from a bot or an outsider
    if (r.state === 'APPROVED' && (r.user.type === 'Bot' || !TRUSTED_ASSOCIATIONS.includes(r.author_association))) continue;
    const prev = latest.get(who);
    if (!prev || String(r.submitted_at) >= String(prev.submitted_at)) latest.set(who, r);
  }
  const all = [...latest.values()];
  return {approved: all.filter((r) => r.state === 'APPROVED').map((r) => r.user.login),
    changesRequested: all.filter((r) => r.state === 'CHANGES_REQUESTED').map((r) => r.user.login)};
};

/**
 * @param {any} view a gitView (or a test fake)
 * @param {string} [cfgPath]
 * @param {{reviews: unknown[], author: string} | null} [gh] GitHub reviews of the PR (authenticated) and the PR author
 */
export const evaluate = (view, cfgPath = '.sovio/quality.json', gh = null) => {
  const baseCfg = parseJson(view.at('base', cfgPath));
  const headCfg = parseJson(view.at('head', cfgPath));
  const cfg = headCfg ?? baseCfg;
  if (!cfg) throw new Error(`${cfgPath} missing or invalid`);
  // A change is judged by the rules it STARTED from (a PR cannot loosen the rules it is judged by); rules the PR adds
  // apply too. Removing or editing a rule is itself a finding: editing = B, removing = C.
  const baseRules = baseCfg?.rules ?? [];
  const headIds = new Set((headCfg?.rules ?? []).map((r) => r.id));
  const rules = [...baseRules, ...(headCfg?.rules ?? []).filter((r) => !baseRules.some((b) => b.id === r.id))];
  const meta = [];
  for (const r of baseRules) {
    if (!headIds.has(r.id)) meta.push({id: `gate-rule-removed:${r.id}`, rule: 'gate-rule-removed', level: 'C', file: cfgPath,
      detail: `quality rule "${r.id}" removed`, why: 'Weakening a safeguard is an owner decision.'});
    else if (JSON.stringify(r) !== JSON.stringify(headCfg.rules.find((h) => h.id === r.id))) meta.push({id: `gate-rule-changed:${r.id}`,
      rule: 'gate-rule-changed', level: 'B', file: cfgPath, detail: `quality rule "${r.id}" changed`, why: 'Safeguard changes need an independent review.'});
  }
  // what the fingerprint ignores decides what a review covers: any new exclusion is a weakened safeguard (owner)
  const baseEx = new Set(baseCfg?.fingerprint_exclude ?? []);
  for (const g of headCfg?.fingerprint_exclude ?? []) if (!baseEx.has(g)) meta.push({id: `gate-exclude-added:${g}`, rule: 'gate-exclude-added', level: 'C',
    file: cfgPath, detail: `fingerprint_exclude adds "${g}"`, why: 'Excluded files no longer void a review: a wider exclusion lets one review cover future changes. Owner decision.'});
  // an unscannable file takes the highest level of the specific content rules that would have read it (padding a
  // migration past the limit must not turn an owner decision into a review - review round 6); at least B
  const contentKinds = ['added-pattern', 'removed-pattern', 'number-change'];
  // control characters (newline, tab ...) in a changed path are suspicious in themselves: a reviewer looks
  for (const c of view.changes) for (const name of new Set([c.file, c.from])) if (name && /[\x00-\x1f\x7f\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]/.test(name)) {   // C0, DEL and bidirectional controls
    meta.push({id: `control-character-path:${JSON.stringify(name)}`, rule: 'control-character-path', level: 'B', file: JSON.stringify(name),
      detail: 'the file name contains a control or bidirectional-text character', why: 'Unusual names can be used to slip past tooling; a reviewer checks the file.'});
  }
  for (const f of view.oversize ?? []) {
    const lvl = rules.filter((r) => contentKinds.includes(r.kind) && (r.globs ?? [r.file]).some((g) => g && g !== '**' && globToRegExp(g).test(f)))
      .reduce((m, r) => (LEVELS[r.level] > LEVELS[m] ? r.level : m), 'B');
    meta.push({id: `unscanned-large-file:${f}`, rule: 'unscanned-large-file', level: lvl, file: f,
      detail: `larger than ${SCAN_MAX_BYTES >> 20} MB: content rules (secrets, patterns) could not scan it`, why: 'A reviewer (or the owner, for a protected path) checks what this file is.'});
  }
  const findings = [...rules.flatMap((r) => evalRule(r, view)), ...evalCapabilities(view, cfgPath), ...meta];
  const level = findings.reduce((m, f) => (LEVELS[f.level] > LEVELS[m] ? f.level : m), 'A');
  const missing = [];
  // records are read fail-closed: an unreadable or malformed record is named (it could be a blocking review), never skipped
  const allReviews = readRecords(view, '.sovio/reviews');
  const allDecisions = readRecords(view, '.sovio/decisions');
  for (const r of [...allReviews, ...allDecisions]) if (!r.data || typeof r.data !== 'object') missing.push(`fix or remove the unreadable record ${r.file} (not valid JSON)`);
  const current = (x) => x.data && (!x.data.fingerprint || x.data.fingerprint === view.fingerprint);   // history never blocks on shape
  for (const r of allReviews.filter((x) => current(x) && x.data.supersedes !== undefined && !strList(x.data.supersedes))) missing.push(`${r.file}: supersedes must be a list of record paths`);
  for (const d of allDecisions.filter((x) => current(x) && !strList(x.data.finding_ids))) missing.push(`${d.file}: finding_ids must be a list of finding ids`);
  const reviews = allReviews.filter((r) => r.data && r.data.fingerprint === view.fingerprint);
  const kindOk = (r) => REVIEWER_KINDS.includes(r.data.reviewer_kind);
  const approving = reviews.filter((r) => r.data.verdict === 'approve' && r.data.reviewer && r.data.reviewer !== 'author' && kindOk(r)
    && (r.data.supersedes === undefined || strList(r.data.supersedes)));
  const unlabelled = reviews.filter((r) => r.data.verdict === 'approve' && r.data.reviewer !== 'author' && !kindOk(r));
  const blocking = reviews.filter((r) => ['changes-requested', 'reject'].includes(r.data.verdict));
  const ghs = gh ? githubReviewState(gh.reviews, gh.author, view.headSha ?? view.head) : {approved: [], changesRequested: []};
  // an owner decision covers THIS diff only (like a review): a later change needs a fresh decision; records for other
  // diffs are history and never block (owner decision 2026-11-15, independent review rounds 2-3)
  const cIds = findings.filter((f) => f.level === 'C').map((f) => f.id);
  const decisions = allDecisions.filter((d) => d.data && strList(d.data.finding_ids) && d.data.finding_ids.some((i) => cIds.includes(i)));
  const complete = (d) => DECISION_FIELDS.every((k) => String(d.data[k] ?? '').trim());
  const unpinned = decisions.filter((d) => !d.data.fingerprint);              // not history: it was meant for this change
  const thisDiff = decisions.filter((d) => d.data.fingerprint === view.fingerprint);
  const covered = new Set(thisDiff.filter(complete).flatMap((d) => d.data.finding_ids));
  const incomplete = [...thisDiff, ...unpinned].filter((d) => !complete(d)).map((d) => d.file);
  const otherDiff = decisions.filter((d) => d.data.fingerprint && d.data.fingerprint !== view.fingerprint);
  if (LEVELS[level] >= 1 && !approving.length && !ghs.approved.length) {
    missing.push('an approving independent review: a GitHub review by someone other than the author on the head commit, or a review record pinned to this diff (.sovio/reviews/*.json with reviewer_kind, fingerprint below)');
  }
  for (const u of unlabelled) missing.push(`${u.file}: say who reviewed (reviewer_kind: ${REVIEWER_KINDS.join(' | ')})`);
  for (const bl of blocking) {
    if (!approving.some((a) => (a.data.supersedes ?? []).includes(bl.file))) missing.push(`resolve the review that ${bl.data.verdict === 'reject' ? 'rejects' : 'requests changes to'} this diff (${bl.file})`);
  }
  for (const who of ghs.changesRequested) missing.push(`GitHub review by ${who} requests changes on the head commit`);
  const uncovered = cIds.filter((id) => !covered.has(id));
  if (uncovered.length) missing.push(`an owner decision record covering: ${uncovered.join(', ')}`);
  if (incomplete.length) missing.push(`complete the plain-English fields (${DECISION_FIELDS.join(', ')}) in ${incomplete.join(', ')}`);
  for (const d of unpinned.filter(complete)) missing.push(`${d.file}: pin the decision to this diff (fingerprint below)`);
  // an older decision is only mentioned when its findings are still uncovered (as a hint, never on its own)
  const staleForOpen = otherDiff.filter((d) => d.data.finding_ids.some((i) => uncovered.includes(i))).map((d) => d.file);
  if (staleForOpen.length) missing.push(`${staleForOpen.join(', ')} decided a different diff: re-record the owner decision for this one (fingerprint below)`);
  const provenance = [...approving.map((r) => ({file: r.file, reviewer: r.data.reviewer, kind: r.data.reviewer_kind,
    authenticated: false, note: 'procedural: a file in the PR, not proof of who reviewed'})),
    ...ghs.approved.map((who) => ({file: 'GitHub review', reviewer: who, kind: 'github', authenticated: true, note: 'APPROVED on the head commit (GitHub-authenticated)'}))];
  return {repo: cfg.repo, level, findings, fingerprint: view.fingerprint, base: view.base, head: view.head,
    reviews: reviews.map((r) => ({file: r.file, reviewer: r.data.reviewer, kind: r.data.reviewer_kind ?? 'unstated', verdict: r.data.verdict})),
    provenance, fingerprint_exclude: view.fingerprintExclude ?? [],
    decisions: decisions.map((d) => d.file), missing, pass: missing.length === 0,
    not_verified: cfg.not_verified ?? []};
};

export const report = (r) => {
  const label = {A: 'A - automatic (routine; tests decide)', B: 'B - independent technical review required',
    C: 'C - owner decision required'}[r.level];
  const lines = [`# Sovio quality gate - ${r.repo}`, '', `**Level:** ${label}  `, `**Result:** ${r.pass ? 'PASS' : 'BLOCKED'}  `,
    `**Diff fingerprint:** \`${r.fingerprint}\` (base ${r.base.slice(0, 10)})`, ''];
  if (r.findings.length) {
    lines.push('## Findings', '', '| Level | Rule | Where | What | Why it matters |', '|---|---|---|---|---|');
    for (const f of r.findings) lines.push(`| ${f.level} | ${f.rule} | \`${f.file}\` | ${f.detail.replace(/\|/g, '\\|')} | ${f.why ?? ''} |`);
    lines.push('');
  } else lines.push('No rule or capability finding: routine change (Level A). The normal CI tests decide.', '');
  if (r.reviews.length) lines.push('## Reviews for this exact diff', '', ...r.reviews.map((x) => `- ${x.file}: ${x.reviewer} (${x.kind}) -> ${x.verdict}`), '');
  if (r.provenance?.length) lines.push('## Review provenance', '', ...r.provenance.map((p) => `- ${p.reviewer} (${p.kind}): ${p.authenticated ? 'AUTHENTICATED by GitHub' : 'NOT authenticated'} - ${p.note}`), '');
  if (r.missing.length) lines.push('## Needed before merge', '', ...r.missing.map((m) => `- ${m}`), '');
  lines.push('## Not verified by this check', '', '- Test results (the CI test jobs).',
    '- Who wrote a review / decision record file: only GitHub reviews are authenticated; record files rest on branch protection and the owner merging.',
    ...(r.fingerprint_exclude?.length ? [`- Changes to routine handoff files (${r.fingerprint_exclude.join(', ')}): they do not void a review.`] : []),
    ...r.not_verified.map((n) => `- ${n}`), '');
  return lines.join('\n');
};

const main = () => {
  const args = process.argv.slice(2);
  const opt = (k, d) => { const i = args.indexOf(k); return i >= 0 ? args[i + 1] : d; };
  const cmd = args[0];
  if (!['check', 'fingerprint'].includes(cmd)) {
    console.error('usage: node scripts/sovio-quality.mjs check|fingerprint --base <ref> [--head HEAD] [--report f] [--json f] [--github-reviews f --pr-author login]');
    process.exit(2);
  }
  const view = gitView(process.cwd(), opt('--base', 'origin/main'), opt('--head', 'HEAD'));
  if (cmd === 'fingerprint') { console.log(view.fingerprint); return; }
  let gh = null;
  if (opt('--github-reviews')) {
    try { gh = {reviews: JSON.parse(fs.readFileSync(opt('--github-reviews'), 'utf8')), author: opt('--pr-author', '')}; } catch (e) {
      console.error(`could not read --github-reviews: ${e.message}`);
      process.exit(2);
    }
  }
  const r = evaluate(view, '.sovio/quality.json', gh);
  const md = report(r);
  if (opt('--report')) fs.writeFileSync(opt('--report'), md);
  if (opt('--json')) fs.writeFileSync(opt('--json'), JSON.stringify(r, null, 2));
  if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, md + '\n');
  console.log(md);
  process.exit(r.pass ? 0 : 1);
};

// fileURLToPath: on Windows URL.pathname is '/C:/...', which never equals argv[1], so the gate silently did nothing and
// exited 0 there (fail-open; found 2026-11-23). Hosted CI (Linux) was not affected.
if (process.argv[1] && path.resolve(process.argv[1]) === path.resolve(fileURLToPath(import.meta.url))) main();
