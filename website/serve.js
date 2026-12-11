const http = require('http');
const fs = require('fs');
const path = require('path');

const PORT = process.env.PORT || 8080;
const PUBLIC_DIR = path.resolve(__dirname);

const MIME_TYPES = {
  '.html': 'text/html',
  '.css': 'text/css',
  '.js': 'text/javascript',
  '.json': 'application/json',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.gif': 'image/gif',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon'
};

/**
 * Recursively decodes a URI component to handle nested/double encoding.
 * Throws on malformed sequences.
 */
function safeDecodeURI(uri) {
  let decoded = uri;
  for (let i = 0; i < 3; i++) {
    try {
      const next = decodeURIComponent(decoded);
      if (next === decoded) break;
      decoded = next;
    } catch {
      throw new Error('MALFORMED_URI');
    }
  }
  return decoded;
}

/**
 * Resolves and validates that the requested URL path securely maps to a file
 * within PUBLIC_DIR, preventing directory traversal, null-byte injection,
 * and symlink escapes.
 */
function resolveSafePath(publicRoot, requestUrl) {
  // 1. Strip query string and fragments
  const rawPath = (requestUrl || '').split('?')[0].split('#')[0];

  // 2. Safely decode URI (catches single & double encoding like %2e%2e%2f)
  let decodedPath;
  try {
    decodedPath = safeDecodeURI(rawPath);
  } catch {
    return { error: 400, message: 'Bad Request: Malformed URI' };
  }

  // 3. Null-byte injection check
  if (decodedPath.includes('\0')) {
    return { error: 400, message: 'Bad Request: Null Byte Detected' };
  }

  // 4. Reject explicit traversal sequences (e.g. .. or \.. or /..)
  // Normal static web requests never need parent-directory traversal
  if (/(?:^|[/\\])\.\.(?:[/\\]|$)/.test(decodedPath) || decodedPath.includes('..')) {
    return { error: 403, message: 'Forbidden: Path Traversal Attempt' };
  }

  // 5. Ensure safe relative path
  let safeRelative = '.' + (decodedPath.startsWith('/') ? decodedPath : '/' + decodedPath);

  // 6. Handle directory or empty requests
  if (safeRelative === './' || safeRelative === '.' || safeRelative.endsWith('/')) {
    safeRelative = path.join(safeRelative, 'index.html');
  }

  // 7. Resolve absolute canonical path
  const resolvedPath = path.resolve(publicRoot, safeRelative);

  // 8. Strict confinement check: path MUST start with publicRoot + separator (or equal publicRoot)
  const rootWithSep = publicRoot.endsWith(path.sep) ? publicRoot : publicRoot + path.sep;
  if (resolvedPath !== publicRoot && !resolvedPath.startsWith(rootWithSep)) {
    return { error: 403, message: 'Forbidden: Path Traversal Attempt' };
  }

  // 9. Prevent symlink escapes if file exists
  if (fs.existsSync(resolvedPath)) {
    try {
      const realTarget = fs.realpathSync(resolvedPath);
      if (realTarget !== publicRoot && !realTarget.startsWith(rootWithSep)) {
        return { error: 403, message: 'Forbidden: Symlink Escape Detected' };
      }
    } catch {
      return { error: 403, message: 'Forbidden: Access Denied' };
    }
  }

  return { path: resolvedPath };
}

const server = http.createServer((req, res) => {
  // Set baseline security headers
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'SAMEORIGIN');

  const result = resolveSafePath(PUBLIC_DIR, req.url);

  if (result.error) {
    res.writeHead(result.error, { 'Content-Type': 'text/plain' });
    return res.end(result.message);
  }

  const targetPath = result.path;

  fs.stat(targetPath, (statErr, stats) => {
    if (statErr) {
      if (statErr.code === 'ENOENT') {
        res.writeHead(404, { 'Content-Type': 'text/plain' });
        return res.end('404 Not Found');
      }
      res.writeHead(500, { 'Content-Type': 'text/plain' });
      return res.end('500 Internal Server Error');
    }

    // If target is directory, redirect to index.html within directory
    let fileToRead = targetPath;
    if (stats.isDirectory()) {
      fileToRead = path.join(targetPath, 'index.html');
    }

    // Immediate canonical verification on the exact file target before open (mitigates TOCTOU & directory symlink escapes)
    const rootWithSep = PUBLIC_DIR.endsWith(path.sep) ? PUBLIC_DIR : PUBLIC_DIR + path.sep;
    let streamFile = fileToRead;
    try {
      if (fs.existsSync(fileToRead)) {
        const canonicalFile = fs.realpathSync(fileToRead);
        if (canonicalFile !== PUBLIC_DIR && !canonicalFile.startsWith(rootWithSep)) {
          res.writeHead(403, { 'Content-Type': 'text/plain' });
          return res.end('Forbidden: Symlink Escape Detected');
        }
        streamFile = canonicalFile;
      }
    } catch {
      res.writeHead(403, { 'Content-Type': 'text/plain' });
      return res.end('Forbidden: Access Denied');
    }

    const ext = path.extname(streamFile).toLowerCase();
    const contentType = MIME_TYPES[ext] || 'application/octet-stream';

    const stream = fs.createReadStream(streamFile);
    stream.on('open', () => {
      res.writeHead(200, { 'Content-Type': contentType });
      stream.pipe(res);
    });
    stream.on('error', (err) => {
      if (err.code === 'ENOENT') {
        res.writeHead(404, { 'Content-Type': 'text/plain' });
        return res.end('404 Not Found');
      }
      res.writeHead(500, { 'Content-Type': 'text/plain' });
      res.end('500 Internal Server Error');
    });
  });
});

if (require.main === module) {
  server.listen(PORT, () => {
    console.log(`CampusStay website server running securely at http://localhost:${PORT}`);
  });
}

module.exports = { server, resolveSafePath, safeDecodeURI, PUBLIC_DIR };
