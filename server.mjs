import { createServer } from 'node:http';
import { readFile } from 'node:fs/promises';

const assets = new Map([
  ['/', ['index.html', 'text/html']],
  ['/privacy', ['privacy.html', 'text/html']],
  ['/privacy.html', ['privacy.html', 'text/html']],
  ['/altstore.json', ['altstore.json', 'application/json']],
  ['/app-icon.png', ['app-icon.png', 'image/png']],
  ['/pulse.svg', ['pulse.svg', 'image/svg+xml']],
  ['/style.css', ['style.css', 'text/css']],
  ['/app.js', ['app.js', 'text/javascript']],
  ['/charts.js', ['charts.js', 'text/javascript']],
  ['/metrics.js', ['metrics.js', 'text/javascript']],
  ['/report', ['report.html', 'text/html']],
  ['/report.html', ['report.html', 'text/html']],
  ['/report.js', ['report.js', 'text/javascript']],
  ['/report.css', ['report.css', 'text/css']],
]);
const port = Number(process.env.PORT || 4317);
createServer(async (req, res) => {
  if (req.headers.host !== '127.0.0.1:' + port && req.headers.host !== 'localhost:' + port) {
    res.writeHead(403).end();
    return;
  }
  const asset = assets.get(req.url.split('?')[0]);
  if (!asset || !['GET', 'HEAD'].includes(req.method)) {
    res.writeHead(404).end();
    return;
  }
  try {
    const body = await readFile(new URL('./public/' + asset[0], import.meta.url));
    res
      .writeHead(200, {
        'Content-Type': asset[1] + '; charset=utf-8',
        'Content-Security-Policy':
          "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'",
        'Permissions-Policy': 'bluetooth=(self)',
        'Cache-Control': 'no-store',
      })
      .end(req.method === 'HEAD' ? undefined : body);
  } catch {
    res.writeHead(500).end('Could not read the requested page.');
  }
}).listen(port, '127.0.0.1', () => console.log('Pulse is running at http://127.0.0.1:' + port));
