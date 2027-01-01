// Does the demo on the web page say the same as the real tool?   node tests/demo.mjs
// Both get the same folder and the same commands, and the rows must match. Previews only: nothing is run.
import { execFileSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join, resolve } from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';
process.umask(0o022); // the demo's files are 644 and its folders 755
const root = resolve(dirname(fileURLToPath(import.meta.url)), '..'),
  Preview = createRequire(import.meta.url)(root + '/docs/preview.js'),
  dir = mkdtempSync(join(tmpdir(), 'bashowl-demo-'));
for (const [p, e] of Preview.folder()) {
  const q = join(dir, p);
  if (e.dir) mkdirSync(q, { recursive: true });
  else {
    mkdirSync(dirname(q), { recursive: true });
    writeFileSync(q, e.text);
  }
}
const commands = String.raw`
mv draft.txt notes.txt|mv draft.txt new.txt|mv *.log backup|mv *.log backup/|mv app.log error.log photos|mv nofile x|mv *.zip backup|mv draft.txt nowhere/x|mv build photos|mv build backup|mv build build/tmp|mv -n draft.txt notes.txt
mv -i draft.txt new.txt|mv -n -f draft.txt notes.txt|mv -i -n draft.txt notes.txt|mv -n -i draft.txt notes.txt|cp -n -f draft.txt notes.txt|cp -i draft.txt new.txt|cp -i draft.txt draft.txt|mv -i draft.txt build|cp -i app.log build|chmod app.conf 600|chmod draft.txt -x|chmod -x draft.txt app.conf
rm -rf /|rm -rf $x/|rm $x/|rm -r build$x|rm "$x"|rm -rf "$x"|cp $x$(ls) backup
mv -i draft.txt notes.txt|mv app.log backup/app.log build|mv draft.txt draft.txt|mv *.txt nowhere|mv photos/beach.jpg .|mv "draft.txt" 'my file.txt'|mv draft.txt "$dest"|mv ?????.txt backup|mv [ad]*.txt backup|mv build new|mv build notes.txt|mv draft.txt build/tmp
cp *.log backup|cp *.log $dest|cp draft.txt notes.txt|cp draft.txt copy.txt|cp build new|cp -r build new|cp -r build photos|cp -r backup build|cp -r build build|cp notes.txt nowhere/|cp -n *.log backup|cp -i app.log backup|cp nofile x|cp -a photos copy|cp app.conf app.conf.bak|cp names.txt photos/|cp -r backup/ new|cp -r build/* build backup|cp -r build/tmp build photos|cp -r build build/* backup|cp -r build ./build backup|cp app.log app.log photos|cp -n draft.txt draft.txt|mv -n draft.txt draft.txt|mv app.log app.log photos
sed -i 's/staging/www/' app.conf|sed -i s/80/8080/ app.conf|sed -i 's/a/b/g' names.txt|sed -i 's/zzz/y/' app.conf|sed -i.bak 's/staging/www/' app.conf|sed -in 's/staging/www/' app.conf|sed -i 's/e/3/' names.txt app.conf|sed -i 's/x/y/' nofile|sed -i 's/x/y/' build|sed 's/staging/www/' app.conf|sed -i 's/a/b/' names.txt ./names.txt|sed -i.bak 's/a/b/' names.txt names.txt.bak|sed -i.bak 's/80/8080/' app.conf names.txt|sed -i 's/a/b/' build names.txt
sort names.txt > names.txt|sort names.txt > sorted.txt|echo hi > notes.txt|echo hi >> notes.txt|echo hi > new.txt|echo hi >> new.txt|cat *.log > all.log|cat app.log > nowhere/x|echo hi > backup|echo hi > "$dest/x"|ls > /dev/null|> notes.txt|echo hi > photos/list.txt
chmod 600 app.conf|chmod 777 *.log|chmod -R 777 .|chmod -R 755 build|chmod +x draft.txt|chmod 644 nofile|chmod 600 *.zip|chmod -R a+r photos backup|chmod 600 app.conf app.conf ./app.conf|chmod 644 app.conf|chmod go-r notes.txt build|chmod +w notes.txt|chmod a+w notes.txt photos|chmod u=rw,go= notes.txt|chmod -R go-rX build|chmod g=rw *.log|chmod =r notes.txt
cp $(ls) backup|mv ${'`ls`'} x|echo hi|ls|cat notes.txt|mv "draft.txt|mv draft.txt|cp *.log
`
  .trim()
  .split(/[|\n]/);
if (process.argv.includes('--removals'))
  commands.push(
    ...String.raw`rm draft.txt|rm *.log|rm build|rm -r build|rm -rf build photos|rm nofile|rm -f nofile|rm *.zip|rm -r backup/|rm -i draft.txt|rm -i -f draft.txt|rm -fi draft.txt|rm -i build|rm -r build build/tmp|find . -name '*.jpg' -delete|find build -type f -delete|find . -name 'b*' -delete|find build -delete`.split(
      '|',
    ),
  );
const tidy = (s) =>
  s
    .split('\n')
    .filter(Boolean)
    .map((l) => {
      const [a, b] = l.split(/: (?=\S)/);
      return !b ? l : / more$/.test(b) ? a : a + ': ' + b.split('  ').sort().join('  ');
    })
    .join('\n'); // files inside a folder come in no fixed order
let bad = 0;
for (const c of commands) {
  const f = Preview.folder(),
    page = Preview.rows(Preview.plan(c, f), f)
      .map((r) => r[1])
      .join('\n');
  const tool = execFileSync(
    'bash',
    [
      '--norc',
      '-c',
      `enable -f ${root}/src/bashowl.so bashowl; bashowl on ${root}/src/engine.bash; bashowl explain "$1"`,
      'x',
      c,
    ],
    {
      cwd: dir,
      encoding: 'utf8',
      env: { PATH: process.env.PATH, LANG: 'C.UTF-8', HOME: '/home/you', dest: 'backup' },
    },
  ).trimEnd();
  if (tidy(page) !== tidy(tool)) {
    bad++;
    console.log(
      `DIFFERENT  ${c}\n  page: ${page.replace(/\n/g, '\n        ')}\n  tool: ${tool.replace(/\n/g, '\n        ')}`,
    );
  }
}
console.log(`${commands.length - bad} of ${commands.length} commands get the same words from the page and the tool`);
process.exit(bad ? 1 : 0);
