import { afterEach, describe, expect, it, vi } from 'vitest';
import pathwise, { euHost, sanitizeProperties, userIdProblem } from '../src/index.js';
import { resetForTests } from '../src/core.js';
import { FakeClient } from './fake-client.js';

afterEach(() => {
  resetForTests();
  vi.restoreAllMocks();
});

function start(options: Partial<Parameters<typeof pathwise.init>[0]> = {}) {
  const client = new FakeClient();
  pathwise.init({ apiKey: 'phc_test', client, ...options });
  return client;
}

describe('init', () => {
  it('opt-in by default: opted out, memory storage, no autocapture or replay', () => {
    const client = start();
    expect(client.initConfig).toMatchObject({
      api_host: 'https://us.i.posthog.com',
      capture_pageview: 'history_change',
      autocapture: false,
      disable_session_recording: true,
      opt_out_capturing_by_default: true,
      persistence: 'memory',
    });
    expect(client.optedIn).toBe(false);
    expect(pathwise.isTrackingAllowed()).toBe(false);
    expect(pathwise.needsConsentPrompt()).toBe(true);
  });

  it('opt-out mode records from the start', () => {
    const client = start({ consent: 'opt-out' });
    expect(client.initConfig).toMatchObject({ opt_out_capturing_by_default: false, persistence: 'localStorage+cookie' });
    expect(client.optedIn).toBe(true);
    expect(pathwise.needsConsentPrompt()).toBe(false);
  });

  it('uses the EU host when given', () => {
    const client = start({ host: euHost });
    expect(client.initConfig?.api_host).toBe('https://eu.i.posthog.com');
  });

  it('an empty key sends nothing', () => {
    pathwise.init({ apiKey: '', consent: 'opt-out' });
    expect(() => pathwise.track('a')).not.toThrow();
    expect(pathwise.isTrackingAllowed()).toBe(true);
  });

  it('a second init is ignored', () => {
    const first = start();
    const second = new FakeClient();
    pathwise.init({ apiKey: 'phc_other', client: second });
    expect(second.calls).toHaveLength(0);
    expect(first.calls[0]).toEqual(['init', 'phc_test']);
  });
});

describe('consent', () => {
  it('nothing is captured before consent', () => {
    const client = start();
    pathwise.track('place_order', { cart_total: 150 });
    expect(client.captured).toEqual([]);
  });

  it('allowing opts in, switches to persistent storage, records the current page and later actions', () => {
    const client = start();
    pathwise.setConsent(true);
    pathwise.track('place_order', { cart_total: 150, item_count: 1 });
    expect(client.calls).toContainEqual(['set_config', { persistence: 'localStorage+cookie' }]);
    expect(client.optedIn).toBe(true);
    expect(client.captured).toEqual([
      ['$pageview', undefined],
      ['place_order', { cart_total: 150, item_count: 1 }],
    ]);
    expect(pathwise.consentDecision()).toBe('granted');
  });

  it('the decision is kept for the next visit', () => {
    start();
    pathwise.setConsent(true);
    // A new page load: same browser storage, new SDK state.
    const stored = window.localStorage.getItem('pathwise_consent');
    resetForTests();
    window.localStorage.setItem('pathwise_consent', stored!);
    const client = start();
    expect(client.initConfig).toMatchObject({ opt_out_capturing_by_default: false, persistence: 'localStorage+cookie' });
    expect(client.optedIn).toBe(true);
    expect(pathwise.needsConsentPrompt()).toBe(false);
  });

  it('declining stops recording, also in opt-out mode', () => {
    const client = start({ consent: 'opt-out' });
    pathwise.track('a');
    pathwise.setConsent(false);
    pathwise.track('b');
    expect(client.captured.map((c) => c[0])).toEqual(['a']);
    expect(client.optedIn).toBe(false);
  });

  it('subscribers hear about decisions', () => {
    start();
    const listener = vi.fn();
    const unsubscribe = pathwise.subscribe(listener);
    pathwise.setConsent(true);
    unsubscribe();
    pathwise.setConsent(false);
    expect(listener).toHaveBeenCalledTimes(1);
  });
});

describe('track', () => {
  it('keeps primitive values and drops the rest', () => {
    const client = start({ consent: 'opt-out' });
    pathwise.track('add_to_cart', {
      product_id: 'p1',
      price: 89,
      gift: false,
      coupon: null,
      note: undefined,
      product: { id: 'p1' },
      sizes: ['M'],
      bad: Number.NaN,
    });
    expect(client.captured).toEqual([['add_to_cart', { product_id: 'p1', price: 89, gift: false, coupon: null }]]);
  });

  it('before init it warns once and does nothing', () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => {});
    pathwise.track('a');
    pathwise.track('b');
    expect(warn).toHaveBeenCalledTimes(1);
  });

  it('debug mode prints each event like the Flutter SDK', () => {
    const info = vi.spyOn(console, 'info').mockImplementation(() => {});
    start({ consent: 'opt-out', debug: true });
    pathwise.track('add_to_cart', { product_id: 'p1' });
    expect(info).toHaveBeenCalledWith('[pathwise] action add_to_cart {"product_id":"p1"}');
  });
});

describe('identity', () => {
  it('identify sends internal ids and refuses personal data', () => {
    const client = start({ consent: 'opt-out' });
    pathwise.identify('user_42');
    pathwise.identify('ana@example.com');
    pathwise.identify('+91 98765 43210');
    expect(client.calls.filter((c) => c[0] === 'identify')).toEqual([['identify', 'user_42']]);
  });

  it('identify waits for consent', () => {
    const client = start();
    pathwise.identify('user_42');
    expect(client.calls.some((c) => c[0] === 'identify')).toBe(false);
  });

  it('reset starts a new identity and keeps the consent decision', () => {
    const client = start();
    pathwise.setConsent(true);
    pathwise.reset();
    expect(client.calls.slice(-2)).toEqual([['reset'], ['opt_in_capturing']]);
    expect(client.optedIn).toBe(true);
  });
});

describe('privacy helpers', () => {
  it('sanitizeProperties names what it drops', () => {
    expect(sanitizeProperties({ a: 1, b: {} }).dropped).toEqual(['b']);
  });

  it('userIdProblem', () => {
    expect(userIdProblem('client-AB1234')).toBeNull();
    expect(userIdProblem('Ana Silva')).toContain('spaces');
    expect(userIdProblem('')).not.toBeNull();
  });
});
