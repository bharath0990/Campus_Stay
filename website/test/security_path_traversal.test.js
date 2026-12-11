// Automated Path Traversal Security Test Suite for website/serve.js
const assert = require('assert');
const path = require('path');
const { resolveSafePath, safeDecodeURI, PUBLIC_DIR } = require('../serve');

console.log("================================================================================");
console.log(" SECURITY TEST SUITE: WEBSITE STATIC SERVER PATH TRAVERSAL (DEF-SEC-01)");
console.log("================================================================================\n");

let passedCount = 0;
let failedCount = 0;

function runTest(testName, fn) {
  try {
    fn();
    console.log(`[PASS] ${testName}`);
    passedCount++;
  } catch (err) {
    console.error(`[FAIL] ${testName}: ${err.message}`);
    failedCount++;
  }
}

// 1. Valid Requests
runTest("Valid Request: Root URL maps to index.html", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/");
  assert.strictEqual(res.path, path.join(PUBLIC_DIR, "index.html"));
  assert.strictEqual(res.error, undefined);
});

runTest("Valid Request: Explicit file /index.html", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/index.html");
  assert.strictEqual(res.path, path.join(PUBLIC_DIR, "index.html"));
  assert.strictEqual(res.error, undefined);
});

runTest("Valid Request: Static asset /styles.css", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/styles.css");
  assert.strictEqual(res.path, path.join(PUBLIC_DIR, "styles.css"));
  assert.strictEqual(res.error, undefined);
});

runTest("Valid Request: Static script /app.js", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/app.js");
  assert.strictEqual(res.path, path.join(PUBLIC_DIR, "app.js"));
  assert.strictEqual(res.error, undefined);
});

runTest("Valid Request: Query strings are stripped correctly", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/app.js?v=2.1.0&cache=false");
  assert.strictEqual(res.path, path.join(PUBLIC_DIR, "app.js"));
  assert.strictEqual(res.error, undefined);
});

// 2. Relative Path Traversal Attacks
runTest("Traversal Attack: Basic ../ escape rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/../package.json");
  assert.strictEqual(res.error, 403);
  assert(res.message.includes("Forbidden") || res.message.includes("Path Traversal"));
});

runTest("Traversal Attack: Multiple ../../../ escapes rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/../../../../Windows/win.ini");
  assert.strictEqual(res.error, 403);
});

runTest("Traversal Attack: Nested traversal /assets/../../README.md rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/assets/../../README.md");
  assert.strictEqual(res.error, 403);
});

// 3. URL-Encoded Traversal Attacks
runTest("Encoded Traversal: %2e%2e%2f rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/%2e%2e%2fpackage.json");
  assert.strictEqual(res.error, 403);
});

runTest("Encoded Traversal: %2e%2e/ mixed rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/%2e%2e/README.md");
  assert.strictEqual(res.error, 403);
});

// 4. Double-Encoded Traversal Attacks
runTest("Double-Encoded Traversal: %252e%252e%252f rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/%252e%252e%252fpackage.json");
  assert.strictEqual(res.error, 403);
});

runTest("Double-Encoded Traversal: %252e%252e%2f mixed rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/%252e%252e%2fREADME.md");
  assert.strictEqual(res.error, 403);
});

// 5. Absolute Paths & Windows Drives
runTest("Absolute Path Attack: Direct drive prefix C:/ rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/C:/Windows/win.ini");
  // Normalized as relative to public root; resolves inside public root or gets rejected
  assert(res.error === 403 || res.path.startsWith(PUBLIC_DIR));
  if (res.path) {
    assert(!res.path.startsWith("C:\\Windows"));
  }
});

runTest("Absolute Path Attack: Double backslash // UNC escape rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "//localhost/c$/Windows/win.ini");
  assert(res.error === 403 || res.path.startsWith(PUBLIC_DIR));
});

// 6. Null Byte Injection
runTest("Null Byte Injection: /index.html%00.png rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/index.html%00.png");
  assert.strictEqual(res.error, 400);
  assert(res.message.includes("Null Byte"));
});

// 7. Malformed URI Sequences
runTest("Malformed URI Sequence: /%invalid rejected", () => {
  const res = resolveSafePath(PUBLIC_DIR, "/%E0%A4%A");
  assert.strictEqual(res.error, 400);
  assert(res.message.includes("Malformed URI"));
});

console.log("\n================================================================================");
console.log(` RESULTS: ${passedCount} PASSED, ${failedCount} FAILED`);
console.log("================================================================================\n");

if (failedCount > 0) process.exit(1);
