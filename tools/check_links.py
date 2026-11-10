#!/usr/bin/env python3
"""Site check for ikonstas70.github.io: every internal link, image, script, stylesheet and media source on every
published page must resolve to a file in the repository, the way GitHub Pages serves it.
Also checks that every page has a <title>, a meta description and exactly one <h1>.
Usage: python3 tools/check_links.py   (exit 1 on any problem)"""
import os, re, subprocess, sys, html
from urllib.parse import urlsplit, unquote

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
os.chdir(ROOT)
files = set(subprocess.run(['git', 'ls-files'], capture_output=True, text=True, check=True).stdout.split('\n')) - {''}
pages = sorted(f for f in files if f.endswith('.html'))
REF = re.compile(r'''(?:href|src|poster|data-src)\s*=\s*["']([^"']+)["']''', re.I)
SKIP = ('http:', 'https:', 'mailto:', 'tel:', 'data:', 'javascript:', '#', '//')

def resolve(page, url):
    path = unquote(urlsplit(url).path)
    if not path: return True
    base = '' if path.startswith('/') else os.path.dirname(page)
    p = os.path.normpath(os.path.join(base, path.lstrip('/'))).lstrip('./') if path not in ('/',) else ''
    if p in ('', '.'): return 'index.html' in files
    cands = [p, p + '.html', p.rstrip('/') + '/index.html']
    return any(c in files for c in cands)

broken, meta = [], []
for page in pages:
    s = open(page, encoding='utf-8', errors='replace').read()
    s = re.sub(r'<(pre|code)\b.*?</\1>', '', s, flags=re.S | re.I)   # code samples and diagrams are text, not links
    noidx = re.search(r'<meta[^>]+name="robots"[^>]+noindex', s, re.I)
    redirect = re.search(r'http-equiv="refresh"', s, re.I)
    for url in REF.findall(s):
        url = html.unescape(url.strip())
        if not url or url.startswith(SKIP) or '${' in url or '{{' in url: continue
        if not resolve(page, url): broken.append((page, url))
    if not (noidx or redirect or page in ('404.html',) or page.startswith(('google', 'tools/portfolio/'))):
        if not re.search(r'<title>[^<]+</title>', s): meta.append((page, 'missing <title>'))
        if not re.search(r'<meta[^>]+name="description"[^>]+content="[^"]+"', s, re.I): meta.append((page, 'missing meta description'))
        n = len(re.findall(r'<h1[\s>]', s, re.I))
        if n != 1 and not page.endswith('index-az.html'): meta.append((page, f'{n} <h1> elements'))

print(f'pages checked: {len(pages)}; broken references: {len(broken)}; page-structure issues: {len(meta)}')
for p, u in broken: print(f'BROKEN  {p} -> {u}')
for p, m in meta: print(f'PAGE    {p}: {m}')
sys.exit(1 if broken or meta else 0)
