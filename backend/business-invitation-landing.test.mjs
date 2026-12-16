import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { landingStyle, landingPolicy } from './landing-style.mjs';
import { invitationLanding } from './business-invitation-landing.mjs';

test('safe invitation page opens the matching app deep link without leaking referrers', async () => {
  const org = '11111111-1111-4111-8111-111111111111';
  const invitation = '22222222-2222-4222-8222-222222222222';
  const response = invitationLanding(new Request(`https://business.example/convite?organization=${org}&invitation=${invitation}`));
  assert.equal(response.status, 200);
  assert.equal(response.headers.get('referrer-policy'), 'no-referrer');
  assert.equal(response.headers.get('content-security-policy'), landingPolicy);
  assert.equal(response.headers.get('cache-control'), 'no-store');
  const html = await response.text();
  assert.ok(html.includes(landingStyle));
  assert.doesNotMatch(html, /<script|<form|<iframe|http-equiv|onclick/i);
  assert.match(html, new RegExp(`momentra://business/invite\\?organization=${org}&amp;invitation=${invitation}`));
  assert.equal(invitationLanding(new Request(`https://business.example/convite?organization=${org}&invitation=${invitation}&other=x`)).status, 400);
  assert.equal(invitationLanding(new Request('https://business.example/convite?organization=<script>&invitation=x')).status, 400);
});

test('only the pinned static stylesheet is allowed on handoff pages', () => {
  const css = landingStyle.match(/^<style>([\s\S]+)<\/style>$/)[1];
  const hash = createHash('sha256').update(css).digest('base64');
  assert.equal(landingPolicy, "default-src 'none'; style-src 'sha256-" + hash +
    "'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'");
  assert.doesNotMatch(css, /url\(|@import/i);
  assert.match(css, /prefers-reduced-motion:no-preference/);
  assert.match(css, /:focus-visible/);
});

test('invalid invitation explains how to recover without reflecting input or opening the app', async () => {
  const result = invitationLanding(new Request('https://business.example/convite?organization=untrusted&invitation=private'));
  assert.equal(result.status, 400);
  assert.equal(result.headers.get('content-security-policy'), landingPolicy);
  const html = await result.text();
  assert.match(html, /<h1>Convite inválido<\/h1>/);
  assert.doesNotMatch(html, /untrusted|private|momentra:|href=|<script/i);
});
