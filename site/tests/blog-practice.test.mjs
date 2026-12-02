import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { allPosts } from '../app/blog/_lib/posts.ts';
const { courses } = JSON.parse(readFileSync(new URL('../content/courses.json', import.meta.url), 'utf8'));
import { allLabs, browserLabs } from '../lib/browser-labs.ts';

const names = ['validation-without-leakage','precision-recall-thresholds','attention-in-small-python','cosine-retrieval-from-scratch','decoding-temperature-beams','bpe-merge-by-merge'];
test('practice articles have real covers, runnable examples and valid lesson/lab destinations', () => {
  const posts = allPosts();
  for (const name of names) {
    const post = posts.find(p => p.slug === name);
    assert.ok(post, name);
    assert.ok(post.words >= 300, name);
    assert.ok(existsSync(`public${post.cover}`), name);
    assert.ok(/\.(png|jpg|jpeg|gif)$/i.test(post.cover), `${name}: cover must work in link previews`);
    const cover = readFileSync(`public${post.cover}`);
    assert.equal(cover.toString('hex', 0, 8), '89504e470d0a1a0a');
    assert.ok(cover.readUInt32BE(16) >= 1200 && cover.readUInt32BE(20) >= 600);
    assert.ok(post.blocks.some(b => b.kind === 'code' && b.language === 'python'), name);
    for (const [,url] of post.body.matchAll(/\]\((\/(?:learn|labs)\/[^)]+)\)/g)) {
      const [,kind,id] = url.split('/');
      assert.ok(kind === 'labs' ? browserLabs.some(l => l.id === id) : courses.some(c => c.id === id), `${name}: ${url}`);
    }
  }
});

test('every post has its cover and figures on disk, and the long articles stay long', () => {
  const posts = allPosts();
  for (const post of posts) {
    if (post.cover) assert.ok(existsSync(`public${post.cover}`), `${post.slug}: ${post.cover}`);
    for (const block of post.blocks) if (block.kind === 'figure') {
      assert.ok(existsSync(`public${block.src}`), `${post.slug}: ${block.src}`);
      assert.ok(block.alt.length > 20, `${post.slug}: ${block.src} needs real alt text`);
    }
  }
  const long = { 'pythilo-1-0-on-the-app-store': 2000, 'how-python-runs-on-an-iphone': 2000,
    'ai-news-december-2026': 2500, 'python-news-december-2026': 2500, 'python-ai-stack-november-2026': 2500 };
  for (const [name, words] of Object.entries(long)) {
    const post = posts.find(p => p.slug === name);
    assert.ok(post, name);
    assert.ok(post.words >= words, `${name}: ${post.words} words`);
    assert.ok(post.blocks.filter(block => block.kind === 'figure').length + (post.cover ? 1 : 0) >= (words > 2000 ? 3 : 2), `${name}: images`);
    assert.ok(/\.(png|jpg|jpeg)$/i.test(post.cover), `${name}: cover must work in link previews`);
    assert.ok(post.coverAlt.length > 20, name);
    for (const [, url] of post.body.matchAll(/\]\((\/guide\/[a-z-]+)\/\)/g)) assert.ok(existsSync(`app${url}/page.tsx`), `${name}: ${url}`);
  }
});

test('every internal link in every post points at a page that exists', () => {
  const posts = allPosts(), slugs = new Set(posts.map(post => post.slug)), broken = [];
  for (const post of posts) for (const [, url] of post.body.matchAll(/\]\((\/[^)\s#]*)[^)]*\)/g)) {
    if (/\.(webp|png|jpe?g|gif|svg|xml|zip|tgz)$/.test(url)) { if (!existsSync(`public${url}`) && !url.endsWith('.xml')) broken.push(`${post.slug}: ${url}`); continue; }
    const [section, first, second] = url.split('/').filter(Boolean);
    const course = section === 'learn' ? courses.find(c => c.id === first) : null;
    const ok = !section ? true
      : section === 'blog' ? !first || slugs.has(first)
      : section === 'learn' ? !first || first === 'senior' || (course && (!second || course.lessons.some(lesson => lesson.id === second)))
      : section === 'labs' ? !first || allLabs.some(lab => lab.id === first)
      : section === 'guide' ? !first || existsSync(`app/guide/${first}/page.tsx`)
      : existsSync(`app/${section}`);
    if (!ok) broken.push(`${post.slug}: ${url}`);
  }
  assert.deepEqual(broken, []);
});

