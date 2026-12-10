import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

const readSiteFile = (path) =>
  readFileSync(new URL(`../${path}`, import.meta.url), 'utf8');

const productionCapture = Object.freeze({
  root: 'a6fdca9c29ea359bedd78a60ffafea4fb3bd67fff0658e764a72b97f59b41d41',
  styles: '0352ffb09e7f991a0ffbaca2af11fedff74c2973f7cadeec4d10de1cda27734a',
  app: '4a98150b3b9a6cd87d783f5da3a86b9ee04e2d528ee78f5a91c898d3ddcbab09',
  terms: 'd1c09e9a1814ecfacd165275b7df29d393c258a280cf5bede8e5794859dd425d',
});

test('production capture hashes are recorded', () => {
  for (const hash of Object.values(productionCapture)) {
    assert.match(hash, /^[a-f0-9]{64}$/);
  }
});

test('root preserves RideGether branding and captured query-share behavior', () => {
  const root = readSiteFile('index.html');
  const app = readSiteFile('app.js');
  const styles = readSiteFile('styles.css');

  assert.match(root, /<title>RideGether<\/title>/);
  assert.match(root, /RideGether/);
  assert.match(root, /runtime-config\.js/);
  assert.match(app, /searchParams\.get\(['"]ride['"]\)/);
  assert.match(app, /\?ride=\$\{encodeURIComponent\(code\)\}/);
  assert.match(app, /history\.replaceState\([^\n]*\?ride=/);
  assert.match(app, /window\.RIDEGETHER_CONFIG/);
  assert.match(styles, /--bg:#07100e/);
});

test('website ride links reject ambiguous or malformed codes before preview', () => {
  const app = readSiteFile('app.js');
  const parser = app.slice(app.indexOf('function rideCodeFromUrl()'), app.indexOf('function shareUrl('));
  const parse = (query) => runInNewContext(`${parser}\nrideCodeFromUrl()`, {
    URL,
    location: { href: `https://ridegether.netlify.app/${query}` },
  });

  assert.equal(parse('?ride=abcd1234'), 'ABCD-1234');
  assert.equal(parse('?ride=ABCD-1234'), 'ABCD-1234');
  assert.equal(parse('?ride=ABCD-1234&ride=WXYZ5678'), '');
  assert.equal(parse('?ride=ABCD%2F1234'), '');
  assert.equal(parse('?ride=ABC-1234'), '');
  assert.equal(parse('?ride='), '');
  assert.equal(parse(''), '');
  assert.equal(parse('ride/abcd1234'), 'ABCD-1234');
  assert.equal(parse('ride/abcd%31%32%33%34'), 'ABCD-1234');
  assert.equal(parse('ride/ABCD1234/extra'), '');
  assert.equal(parse('ride/ABCD%2F1234'), '');
  assert.equal(parse('ride/ABCD%ZZ1234'), '');
  assert.equal(parse('ride/ABCD1234?ride=WXYZ5678'), 'WXYZ-5678');
  assert.equal(parse('ride/ABCD1234?ride=WXYZ5678&ride=MNOP9012'), '');
});

test('routes do not rewrite unsupported /ride paths, delete-requested, or catch all paths to home', () => {
  const redirects = readSiteFile('_redirects');

  assert.doesNotMatch(redirects, /^\s*\/ride\/\*\s+/m);
  assert.doesNotMatch(redirects, /^\s*\/\*\s+/m);
  assert.doesNotMatch(redirects, /delete-requested/);
  assert.match(redirects, /^\/ride\/:code\s+\/index\.html\s+200\s*$/m);
  assert.match(redirects, /^\/privacy /m);
  assert.match(redirects, /^\/delete-account /m);
});

test('Terms link remains available with the captured public content', () => {
  const app = readSiteFile('app.js');
  const terms = readSiteFile('terms.html');

  assert.match(app, /href="\/terms\.html"/);
  assert.match(terms, /<title>RideGether Terms<\/title>/);
  assert.match(terms, /not a replacement for road awareness/i);
  assert.match(terms, /does not dispatch police, ambulance, rescue/i);
});

test('privacy policy has required identity, collection, use, retention, and contact details', () => {
  const privacy = readSiteFile('privacy/index.html');
  const required = [
    /RideGether/,
    /Ayushman Priyadarshi/,
    /ayushmanintel@gmail\.com/,
    /precise location/i,
    /background location/i,
    /active ride/i,
    /same active ride/i,
    /RideGether group messages/,
    /service providers/i,
    /advertising/i,
    /ride ends/i,
    /account deletion/i,
    /cleanup retries/i,
    /security/i,
    /Effective date: 2026-09-26/,
  ];
  for (const expression of required) assert.match(privacy, expression);
});

test('privacy policy discloses identifiers in retained security records', () => {
  const privacy = readSiteFile('privacy/index.html');
  assert.match(privacy, /security records can contain account and ride-scope identifiers/i);
  assert.match(privacy, /authorization or rate-limit outcomes/i);
  assert.doesNotMatch(privacy, /non-personal security/i);
});

test('privacy policy describes Netlify as website hosting only', () => {
  const privacy = readSiteFile('privacy/index.html');

  assert.match(privacy, /Netlify for hosting this website/i);
  assert.doesNotMatch(privacy, /Netlify[^.]*(deletion|form)/i);
});

test('deletion page loads runtime configuration and its self-service app module', () => {
  const deletion = readSiteFile('delete-account/index.html');

  assert.match(deletion, /runtime-config\.js/);
  assert.match(deletion, /delete-account\/app\.js/);
});

test('deletion page offers Google and email self-service entry points', () => {
  const deletion = readSiteFile('delete-account/index.html');

  assert.match(deletion, /id="google-sign-in"/);
  assert.match(deletion, /id="email-form"/);
  assert.match(deletion, /id="email"/);
  assert.match(deletion, /id="send-magic-link"/);
});

test('deletion page contains a hidden explicit confirmation and terminal controls', () => {
  const deletion = readSiteFile('delete-account/index.html');

  assert.match(deletion, /id="delete-confirmation"/);
  assert.match(deletion, /class="[^"]*hidden[^"]*"\s+id="delete-confirmation"|id="delete-confirmation"[^>]*class="[^"]*hidden/);
  assert.match(deletion, /id="confirm-delete"/);
  assert.match(deletion, /id="retry-delete"/);
  assert.match(deletion, /id="sign-out"/);
  assert.match(deletion, /id="deletion-status"/);
});

test('deletion page contains no manual support-request form remnants', () => {
  const deletion = readSiteFile('delete-account/index.html');

  assert.doesNotMatch(deletion, /data-netlify/);
  assert.doesNotMatch(deletion, /form-name/);
  assert.doesNotMatch(deletion, /bot-field/);
  assert.doesNotMatch(deletion, /manual support|support request/i);
  assert.doesNotMatch(deletion, /request received|request submitted/i);
});

test('root gitignore excludes Netlify and generated client configuration', () => {
  const gitignore = readFileSync(new URL('../../.gitignore', import.meta.url), 'utf8');

  assert.match(gitignore, /^\.netlify\/$/m);
  assert.match(gitignore, /^ridegether_site\/runtime-config\.js$/m);
  assert.match(gitignore, /^ridegether_site\/(?:dist|_site)\/$/m);
});

test('the site adds no analytics tracking', () => {
  const site = [
    readSiteFile('index.html'),
    readSiteFile('app.js'),
    readSiteFile('styles.css'),
    readSiteFile('privacy/index.html'),
    readSiteFile('delete-account/index.html'),
    readSiteFile('terms.html'),
  ].join('\n');

  assert.doesNotMatch(site, /gtag\(|google-analytics|segment\.com|mixpanel|hotjar/i);
});

test('the deletion browser source uses a dedicated storage key and safe defaults', () => {
  const source = [
    readSiteFile('delete-account/app.js'),
    readSiteFile('delete-account/deletion_controller.mjs'),
    readSiteFile('delete-account/delete_api.mjs'),
  ].join('\n');

  assert.match(source, /ridegether-delete-account-auth/);
  assert.match(source, /shouldCreateUser:\s*false/);
  assert.match(source, /endLedRides:\s*false/);
  assert.match(source, /signOut\(\{\s*scope:\s*['"]local['"]\s*\}\)/);
  assert.doesNotMatch(source, /signInAnonymously/);
  assert.doesNotMatch(source, /service_role/);
  assert.doesNotMatch(source, /endLedRides:\s*true/);
  assert.match(source, /local_sign_out_failed/);
  assert.doesNotMatch(source, /now signed out/i);
});
