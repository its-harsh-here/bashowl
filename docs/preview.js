/* The demo on the web page: a small copy, in JavaScript, of what src/engine.bash does.
   It knows a few commands and one made-up folder. tests/demo.mjs checks that it says the same as the real tool. */
const Preview = (() => {
  const fill = (n, line) => (line + '\n').repeat(Math.ceil(n / (line.length + 1))).slice(0, n);

  /* The same files as the practice folder in src/try.sh. */
  function folder() {
    const f = new Map(),
      dir = (p) => f.set(p, { dir: true }),
      file = (p, text) => f.set(p, { text });
    ['backup', 'build', 'build/tmp', 'photos'].forEach(dir);
    file('access.log', fill(96000, 'visitor 1042 said hello'));
    file('app.log', fill(8200, 'GET /index.html 200'));
    file('error.log', fill(4100, 'could not open the file'));
    file('draft.txt', fill(412, 'A first draft.'));
    file('notes.txt', fill(5230, 'Notes that took all week.'));
    file('names.txt', 'Meera\nArjun\nZoya\nKabir\nIsha\nDev\nTara\nRohan\n');
    file('app.conf', 'port=80\nhost=staging.example.com\nbackup=staging.example.com\n');
    file('backup/app.log', fill(7900, 'GET /old.html 200'));
    file('backup/error.log', fill(3900, 'could not open the old file'));
    file('build/main.o', fill(12000, 'compiled'));
    file('build/util.o', fill(34000, 'compiled'));
    file('build/tmp/cache', fill(900, 'cache'));
    file('photos/beach.jpg', fill(240000, 'not really a photo'));
    file('photos/hills.jpg', fill(310000, 'not really a photo'));
    return f;
  }

  const VARS = { dest: 'backup', HOME: '/home/you' };
  const human = (b) => {
    let u = 0,
      d = 0;
    while (b >= 1000 && u < 4) {
      d = Math.floor((b % 1000) / 100);
      b = Math.floor(b / 1000);
      u++;
    }
    return u ? `${b}.${d} ${['', 'KB', 'MB', 'GB', 'TB'][u]}` : `${b} B`;
  };
  const clean = (p) => {
    p = p.replace(/^(\.\/+)+/, '').replace(/\/+$/, '');
    return p === '.' || p === '' ? '.' : p;
  };
  const base = (p) => p.split('/').pop();

  /* Splits a line into words, keeping track of quotes. Returns null while a quote is still open. */
  function split(line) {
    const out = [];
    let word = null,
      i = 0;
    const add = (c, quoted) => {
        word = word || [];
        word.push([c, quoted]);
      },
      end = () => {
        if (word) out.push({ word });
        word = null;
      };
    while (i < line.length) {
      const c = line[i];
      if (c === ' ') {
        end();
        i++;
      } else if (c === "'") {
        const j = line.indexOf("'", i + 1);
        if (j < 0) return null;
        word = word || [];
        for (const x of line.slice(i + 1, j)) add(x, 2);
        i = j + 1;
      } else if (c === '"') {
        let j = i + 1;
        word = word || [];
        while (j < line.length && line[j] !== '"') {
          if (line[j] === '\\' && '"\\$`'.includes(line[j + 1])) (j++, add(line[j], 2));
          else add(line[j], 1);
          j++;
        }
        if (j >= line.length) return null;
        i = j + 1;
      } else if (c === '\\') {
        if (i + 1 >= line.length) return null;
        add(line[i + 1], 2);
        i += 2;
      } else if (c === '$' && line[i + 1] === '(') {
        const j = line.indexOf(')', i);
        if (j < 0) return null;
        for (const x of line.slice(i, j + 1)) add(x, 0);
        i = j + 1;
      } else if ('>|;&<()'.includes(c)) {
        end();
        const two = line.slice(i, i + 2),
          op = ['>>', '&&', '||'].includes(two) ? two : c;
        out.push({ op });
        i += op.length;
      } else {
        add(c, 0);
        i++;
      }
    }
    end();
    return out;
  }

  /* Turns one word into names, the way bash would: variables first, then wildcards. */
  function expand(word, f, st) {
    const raw = word.map((x) => x[0]).join(''),
      chars = [];
    let blank = '';
    for (let i = 0; i < word.length; i++) {
      const [c, q] = word[i];
      if ((q < 2 && c === '`') || (q < 2 && c === '$' && word[i + 1] && word[i + 1][0] === '(')) {
        st.why = `${raw.slice(0, 30)} is only known once it runs`;
        return [];
      }
      if (q < 2 && c === '$' && word[i + 1] && /[A-Za-z_]/.test(word[i + 1][0])) {
        let n = '';
        while (word[i + 1] && /\w/.test(word[i + 1][0])) n += word[++i][0];
        if (!VARS[n]) blank = '$' + n;
        for (const x of VARS[n] || '') chars.push([x, q]);
      } else chars.push([c, q]);
    }
    st.empty = st.empty || blank;
    const text = chars.map((x) => x[0]).join('');
    if (!text && !word.some((x) => x[1])) return [];
    if (!chars.some(([c, q]) => !q && '*?['.includes(c))) return [text];
    const dot = text.startsWith('./') ? './' : '',
      slash = /\/$/.test(text) ? '/' : '';
    const re = new RegExp(
      '^' +
        chars
          .map(([c, q]) =>
            !q && c === '*'
              ? '[^/]*'
              : !q && c === '?'
                ? '[^/]'
                : !q && '[]-'.includes(c)
                  ? c
                  : c.replace(/[^\w/]/g, '\\$&'),
          )
          .join('')
          .replace(/^\\\.\//, '')
          .replace(/\/$/, '') +
        '$',
    );
    const hits = [...f.keys()]
      .filter((p) => re.test(p) && (!slash || f.get(p).dir))
      .sort(new Intl.Collator('en').compare);
    return hits.length ? hits.map((p) => dot + p + slash) : [text];
  }

  const under = (f, p) => {
    p = clean(p);
    return p === '.'
      ? ['.', ...[...f.keys()].sort()]
      : [p, ...[...f.keys()].filter((x) => x.startsWith(p + '/')).sort()];
  };
  const at = (f, p) => (clean(p) === '.' ? { dir: true } : f.get(clean(p)));

  /* What the line would do. st holds the same lists as the engine: del, over, make, chg, moved, warn, note. */
  function plan(line, f) {
    const st = {
      del: [],
      over: [],
      make: [],
      chg: [],
      moved: [],
      warn: [],
      note: [],
      copies: [],
      kept: [],
      edits: new Map(),
      what: '',
      lines: 0,
      cmd: '',
    };
    const parts = split(line);
    if (!parts) return { ...st, quiet: true };
    let to = null;
    const words = [];
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i];
      if (p.word) words.push(p.word);
      else if (p.op === '>' || p.op === '>>') {
        if (to || !parts[i + 1] || !parts[i + 1].word) return { ...st, quiet: true };
        to = { op: p.op, word: parts[++i].word };
      } else return { ...st, why: 'this demo takes one command at a time' };
    }
    if (!words.length && !to) return { ...st, quiet: true };
    const all = [];
    for (const w of words) {
      all.push(...expand(w, f, st));
      if (st.why) return st;
    }
    const cmd = (st.cmd = all.shift() || ''),
      flags = [],
      args = [];
    let only = false;
    st.all = all;
    for (const a of all)
      if (!only && a === '--') only = true;
      else if (!only && /^-./.test(a)) flags.push(a);
      else args.push(a);
    const has = (x, long) =>
      flags.some((g) => (g.startsWith('--') ? long && g === '--' + long : new RegExp('^-.*[' + x + ']').test(g)));
    const missing = (p) => st.note.push(!p ? 'an empty name does not exist' : /[*?[]/.test(p) ? `nothing matches ${p}` : `${p} does not exist`);
    const allow = (letters) => {
      const bad = flags.find((g) => g.startsWith('--') || new RegExp('[^' + letters + ']').test(g.slice(1)));
      if (bad) st.why = `${bad} is not part of this demo`;
      return !bad;
    };

    const known = ['rm', 'mv', 'cp', 'chmod', 'sed', 'find', 'ls', 'cat', 'sort', 'echo', ''];
    if (!known.includes(cmd) && (all.length || to || /\s$/.test(line))) return { ...st, why: `this demo does not know ${cmd}` };

    if (cmd === 'rm' && args.length && allow('rRfiv')) {
      const seen = new Set();
      for (const p of args) {
        const e = p && at(f, p);
        if (/^\/+$/.test(p)) {
          st.warn.push('this is your entire system');
          st.note.push(has('rR') ? `rm refuses to delete ${p} itself` : `${p} is a folder, so rm skips it without -r`);
        } else if (p.startsWith('/')) {
          st.why = 'this demo knows only the files in this folder';
          return st;
        } else if (['.', '..'].includes(p.replace(/\/$/, ''))) st.note.push(`rm refuses to delete ${p}`);
        else if (!e) {
          if (!has('f')) missing(p);
        } else if (e.dir && !has('rR')) st.note.push(`${p} is a folder, so rm skips it without -r`);
        else
          for (const x of under(f, p))
            if (!seen.has(x)) {
              seen.add(x);
              st.del.push(x);
            }
      }
      if (/i[^if]*$/.test(flags.join('')) && args.some((p) => at(f, p) && (!at(f, p).dir || has('rR'))))
        st.note.push('it will ask before deleting');
    } else if ((cmd === 'mv' || cmd === 'cp') && args.length > 1 && allow(cmd === 'mv' ? 'fivn' : 'firRapvn')) {
      const turn = flags.join('').replace(cmd === 'mv' ? /[^fin]/g : /[^in]/g, '').slice(-1), // the last of these decides
        keep = turn === 'n';
      let asks = false;
      const dest = args.pop(),
        d = at(f, dest),
        into = d && d.dir,
        parent = clean(dest).includes('/') ? clean(dest).replace(/\/[^/]*$/, '') : '.',
        rec = has('rRa'),
        names = new Map();
      const single = args.length === 1 && at(f, args[0]),
        folderMove = single && single.dir && (cmd === 'mv' || rec);
      if (!into && (args.length > 1 || /\/$/.test(dest)) && !folderMove)
        st.note.push(`${dest} is not a folder, so ${cmd} will refuse`);
      else if (!into && !at(f, parent)) st.note.push(`there is no folder ${parent}, so ${cmd} will refuse`);
      else
        for (const s of args) {
          const e = at(f, s),
            src = clean(s);
          if (!e) {
            missing(s);
            continue;
          }
          const t = into ? (clean(dest) === '.' ? '' : clean(dest) + '/') + base(src) : clean(dest),
            shown = into ? dest.replace(/\/$/, '') + '/' + base(src) : dest,
            old = f.get(t);
          if (old && t !== src && (cmd === 'mv' || !e.dir) && names.get(t) !== src) asks = true;
          if (names.has(t)) {
            const first = names.get(t);
            if (first === src)
              st.note.push(
                cmd === 'cp' ? `${s} comes up twice, so cp copies it once` : `${s} has moved already, so mv cannot find it`,
              );
            else if (keep && (cmd === 'mv' || !e.dir)) st.note.push(`${shown} exists by then, so -n leaves it alone`);
            else if (e.dir && at(f, first).dir) return { ...st, why: `two folders would both become ${shown}` };
            else st.note.push(`two sources share the name ${base(t)}, so ${cmd} will refuse the second`);
          } else if (t === src)
            st.note.push(keep ? `${shown} exists, so -n leaves it alone` : `${s} and ${shown} are the same file`);
          else if (e.dir && (t + '/').startsWith(src + '/')) {
            if (cmd === 'cp' && rec) return { ...st, why: 'this copies a folder into itself' };
            st.note.push(
              `${s} ${cmd === 'mv' ? 'cannot go inside itself, so mv will refuse' : 'is a folder, so cp skips it without -r'}`,
            );
          } else if (e.dir && cmd === 'cp' && !rec) st.note.push(`${s} is a folder, so cp skips it without -r`);
          else if (e.dir && old && !old.dir)
            st.note.push(
              cmd === 'cp'
                ? `${shown} is a file, so cp will refuse`
                : `${shown} is a file, so mv will refuse to replace it with a folder`,
            );
          else if (!e.dir && old && old.dir) st.note.push(`${shown} is a folder, so ${cmd} will refuse`);
          else if (e.dir && cmd === 'mv' && old && under(f, t).length > 1)
            st.note.push(`${shown} already exists and is not empty, so mv will refuse`);
          else if (old && !e.dir && keep) st.note.push(`${shown} exists, so -n leaves it alone`);
          else if (cmd === 'mv') {
            if (old && !old.dir) st.over.push(shown);
            st.moved.push([s, shown]);
            names.set(t, src);
          } else {
            let skip = '';
            for (const x of under(f, src)) {
              if (skip && x.startsWith(skip)) continue;
              const done = x !== src && at(f, x).dir && [...names].find(([, from]) => from === x);
              if (done) {
                st.note.push(
                  `${s.replace(/\/+$/, '') + x.slice(src.length)} was already copied to ${done[0]}, so cp refuses to copy it again`,
                );
                skip = x + '/';
                continue;
              }
              const y = t + x.slice(src.length),
                o = f.get(y);
              if (!o) st.make.push(y);
              else if (!o.dir) {
                if (keep) continue;
                st.over.push(y);
                asks = true;
              }
              st.copies.push([x, y]);
            }
            names.set(t, src);
          }
        }
      if (asks && turn === 'i') st.note.push('it will ask before overwriting');
    } else if (cmd === 'chmod') {
      const m = all.find((a) => /^-[rwx]+$/.test(a)) || all.find((a) => !/^-./.test(a)),
        files = all.filter((a) => a !== m && !/^-[Rcvf]+$/.test(a)),
        rec = all.some((a) => /^-[cvf]*R/.test(a));
      if (m && files.length && !/^([ugoa]*[-+=][rwxX]*(,[ugoa]*[-+=][rwxX]*)*|[0-7]+)$/.test(m)) st.note.push(`${m} is not a mode, so chmod will refuse`);
      else if (m && files.length) {
        for (const p of files) {
          const e = at(f, p);
          if (!e) missing(p);
          else if (rec) st.chg.push(...under(f, p));
          else st.chg.push(p);
        }
        // in this demo every file starts as 644 and every folder as 755, and the umask is 022
        const step = (was, one, dir) => {
          const [, who, op, bits] = /^([ugoa]*)([-+=])([rwxX]*)$/.exec(one),
            on = (c, n) => (bits.includes(c) ? n : 0),
            to = { u: 0o700, g: 0o070, o: 0o007, a: 0o777 },
            part = who ? [...who].reduce((n, c) => n | to[c], 0) : 0o755,
            value = (on('r', 0o444) | on('w', 0o222) | on('x', 0o111) | (dir || was & 0o111 ? on('X', 0o111) : 0)) & part;
          return op === '+' ? was | value : op === '-' ? was & ~value : (was & (who ? ~part : 0)) | value;
        };
        const mode = (dir) => (/^[0-7]/.test(m) ? parseInt(m, 8) : m.split(',').reduce((was, c) => step(was, c, dir), dir ? 0o755 : 0o644));
        if (rec && (mode(true) & 0o500) !== 0o500 && st.chg.some((p) => at(f, p).dir))
          return { ...st, why: 'a folder that closes itself is not part of this demo' };
        st.chg = st.chg.filter((p) => mode(at(f, p).dir) !== (at(f, p).dir ? 0o755 : 0o644));
        st.what = 'permissions on';
        st.chg = [...new Map(st.chg.map((p) => [clean(p), p])).values()];
        if (st.chg.some((p) => at(f, p).dir && !rec && files.some((q) => clean(q).startsWith(clean(p) + '/'))))
          return { ...st, why: 'a folder together with what is in it is not part of this demo' };
        if (st.chg.some((p) => mode(at(f, p).dir) & 2)) st.warn.push(m + ' lets every user on this machine change them');
      }
    } else if (cmd === 'sed' && all.some((a) => /^-[nErsuz]*i/.test(a))) {
      const o = all.find((a) => /^-[nErsuz]*i/.test(a)),
        suffix = o.replace(/^-[nErsuz]*i/, ''),
        rest = all.filter((a) => a !== o),
        script = rest.shift(),
        m = /^s(.)(.*?)\1(.*?)\1(g?)$/.exec(script || '');
      if (rest.length) {
        if (!m) return { ...st, why: 'this demo only knows sed scripts such as s/old/new/' };
        let re;
        try {
          re = new RegExp(m[2].replace(/[+?(){}|]/g, '\\$&'), m[4]);
        } catch {
          return { ...st, why: 'this demo only knows simple sed scripts' };
        }
        const seen = new Set();
        for (const p of rest) {
          const e = at(f, p);
          if (seen.has(clean(p)) || (suffix && seen.has(clean(p + suffix)))) return { ...st, why: `${p} comes up twice here` };
          seen.add(clean(p));
          if (suffix) seen.add(clean(p + suffix));
          if (!e) {
            missing(p);
            continue;
          }
          if (e.dir) {
            st.note.push(`${p} is not a regular file, so sed stops there`);
            break;
          }
          if (suffix) {
            const b = p + suffix;
            if (at(f, b)) st.over.push(b);
            st.kept.push([p, b]);
            st.copies.push([clean(p), clean(b)]);
          }
          const was = e.text.split('\n'),
            now = was.map((l) => l.replace(re, () => m[3])),
            diff = was.map((l, i) => i).filter((i) => was[i] !== now[i]);
          if (!diff.length) continue;
          if (!st.old) {
            st.old = was[diff[0]];
            st.now = now[diff[0]];
          }
          st.lines += diff.length;
          st.chg.push(p);
          st.edits.set(clean(p), now.join('\n'));
        }
      }
    } else if (cmd === 'find' && all.includes('-delete')) {
      if (all.indexOf('-delete') < all.length - 1) return { ...st, why: 'anything after -delete is not part of this demo' };
      const i = all.findIndex((a) => /^-/.test(a)),
        roots = all.slice(0, i),
        tests = all.slice(i).filter((a) => a !== '-delete');
      let ok = (p) => true;
      for (let j = 0; j < tests.length; j += 2) {
        const v = tests[j + 1],
          prev = ok;
        if (v === undefined) return { ...st, quiet: true };
        if (tests[j] === '-name') {
          const re = new RegExp(
            '^' +
              v
                .replace(/[^\w*?]/g, '\\$&')
                .replace(/\*/g, '.*')
                .replace(/\?/g, '.') +
              '$',
          );
          ok = (p) => prev(p) && re.test(base(p));
        } else if (tests[j] === '-type' && (v === 'f' || v === 'd'))
          ok = (p) => prev(p) && !!f.get(p).dir === (v === 'd');
        else return { ...st, why: `${tests[j]} is not part of this demo` };
      }
      for (const r of roots.length ? roots : ['.']) {
        if (!at(f, r)) {
          missing(r);
          continue;
        }
        for (const p of under(f, r)) if (p !== '.' && ok(p)) st.del.push(p);
      }
      const gone = new Set(st.del),
        stay = st.del.filter((p) => f.get(p).dir && under(f, p).some((x) => !gone.has(x)));
      if (stay.length) {
        st.del = st.del.filter((p) => !stay.includes(p));
        st.note.push('folders that still hold other files stay');
      }
    }
    if (to && !st.why) {
      const t = expand(to.word, f, st);
      if (st.why) return st;
      if (t.length !== 1) return { ...st, quiet: true };
      const p = t[0],
        e = at(f, p),
        parent = clean(p).includes('/') ? clean(p).replace(/\/[^/]*$/, '') : '.';
      st.to = { op: to.op, path: clean(p) };
      if (p.startsWith('/dev/')) st.to = null;
      else if (e && e.dir) {
        st.note.push(`${p} is a folder, so ${cmd || 'this'} will not run`);
        st.stop = true;
      } else if (!at(f, parent)) {
        st.note.push(`there is no folder ${parent}, so ${cmd || 'this'} will not run`);
        st.stop = true;
      } else if (!e) st.make.push(p);
      else if (to.op === '>>') {
        st.chg.push(p);
        st.what = 'the end of';
      } else {
        st.over.push(p);
        st.note.push('> empties the file first');
      }
    }
    return st;
  }

  function sentence(verb, paths, f) {
    let files = 0,
      dirs = 0,
      bytes = 0;
    for (const p of paths) {
      const e = at(f, p);
      if (e && e.dir) dirs++;
      else {
        files++;
        bytes += e ? e.text.length : 0;
      }
    }
    return (
      verb +
      (files ? ` ${files} file${files > 1 ? 's' : ''}` : '') +
      (files && dirs ? ' and' : '') +
      (dirs ? ` ${dirs} folder${dirs > 1 ? 's' : ''}` : '') +
      (verb !== 'creates' && bytes ? ` (${human(bytes)})` : '') +
      ': ' +
      paths
        .slice(0, 5)
        .map((p) => p.replace(/^\.\//, ''))
        .join('  ') +
      (paths.length > 5 ? `  and ${paths.length - 5} more` : '')
    );
  }

  /* The rows under the line: [colour, text], in the engine's order and words. r: red, g: green, y: yellow, d: dim, p: plain */
  function rows(st, f) {
    if (st.quiet) return [];
    if (st.why) return [...(st.empty ? [['r', `${st.empty} is empty here`]] : []), ['d', 'no preview: ' + st.why]];
    const out = [],
      hurt = st.del.length + st.over.length + st.chg.length + st.moved.length + st.warn.length;
    if (st.empty && hurt) out.push(['r', `${st.empty} is empty here`]);
    for (const w of st.warn) out.push(['r', w]);
    if (st.del.length) out.push(['r', sentence('deletes', st.del, f)]);
    if (st.moved.length === 1) out.push(['p', `moves ${st.moved[0][0]} to ${st.moved[0][1]}`]);
    else if (st.moved.length)
      out.push(['p', `moves ${st.moved.length} items to ${st.moved[0][1].replace(/\/[^/]*$/, '')}/`]);
    if (st.over.length) out.push(['r', sentence('overwrites', st.over, f)]);
    if (st.kept.length === 1) out.push(['g', `keeps the old ${st.kept[0][0]} as ${st.kept[0][1]}`]);
    else if (st.kept.length) out.push(['g', `keeps ${st.kept.length} old files under new names, such as ${st.kept[0][1]}`]);
    if (st.make.length) {
      const g = new Map(f);
      for (const [a, b] of st.copies) if (!g.has(b)) g.set(b, f.get(a));
      out.push(['g', sentence('creates', st.make, g)]);
    }
    if (st.lines) {
      const n = st.chg.length;
      out.push(
        [
          'y',
          `changes ${st.lines} line${st.lines > 1 ? 's' : ''} in ${n} file${n > 1 ? 's' : ''}: ${st.chg.slice(0, 5).join(' ')}`,
        ],
        ['r', '  - ' + st.old],
        ['g', '  + ' + st.now],
      );
    } else if (st.chg.length) out.push(['y', sentence('changes ' + st.what, st.chg, f)]);
    for (const n of st.note.slice(0, 3)) out.push(['d', n]);
    return out;
  }

  /* Really does it, in the made-up folder. Returns what the terminal would print. */
  function run(line, f) {
    const st = plan(line, f),
      out = [];
    if (st.quiet) return out;
    if (st.why)
      return [
        st.why.startsWith('this demo') || st.why.includes('part of this demo')
          ? st.why
          : 'This demo cannot run that.',
      ];
    if (st.stop) return [st.note[st.note.length - 1]];
    const shows = {
      ls: () => [...f.keys()].filter((p) => !p.includes('/')).join('  '),
      echo: () => st.all.join(' '),
      cat: () =>
        st.all
          .map((p) => (at(f, p) && !at(f, p).dir ? at(f, p).text.replace(/\n$/, '') : `cat: ${p}: No such file`))
          .join('\n'),
      sort: () =>
        st.all
          .map((p) => (at(f, p) || { text: '' }).text || '')
          .join('')
          .split('\n')
          .filter(Boolean)
          .sort()
          .join('\n'),
    };
    if (st.to && st.to.op === '>') f.set(st.to.path, { text: '' }); // bash empties the file before the command starts
    for (const p of st.del) f.delete(p);
    for (const [a, b] of st.copies) f.set(b, { ...f.get(a) });
    for (const [a, b] of st.moved) {
      const s = clean(a),
        t = clean(b);
      for (const x of under(f, s)) {
        const e = f.get(x);
        f.delete(x);
        f.set(t + x.slice(s.length), e);
      }
    }
    for (const [p, text] of st.edits) f.set(p, { ...f.get(p), text });
    const text = shows[st.cmd] ? shows[st.cmd]() : '';
    if (st.to)
      f.set(st.to.path, {
        text: f.get(st.to.path) ? f.get(st.to.path).text + (text ? text + '\n' : '') : text + '\n',
      });
    else if (text) out.push(...text.split('\n').slice(0, 8), ...(text.split('\n').length > 8 ? ['…'] : []));
    if (['rm', 'mv', 'cp', 'sed', 'chmod', 'find'].includes(st.cmd))
      for (const n of st.note) if (/does not exist|nothing matches|refuse|skips/.test(n)) out.push(`${st.cmd}: ${n}`);
    if (st.cmd && !shows[st.cmd] && !['rm', 'mv', 'cp', 'sed', 'chmod', 'find', ''].includes(st.cmd))
      out.push(
        `This demo does not know ${st.cmd}. It knows rm, mv, cp, sed -i, chmod, find, ls, cat, sort and echo.`,
      );
    return out;
  }
  return { folder, plan, rows, run, human, clean };
})();
if (typeof module === 'object') module.exports = Preview;
