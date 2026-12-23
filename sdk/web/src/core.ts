import posthog from 'posthog-js';
import { eventNamePattern, sanitizeProperties, userIdProblem } from './privacy.js';

export const usHost = 'https://us.i.posthog.com';
export const euHost = 'https://eu.i.posthog.com';

/** Whether visitors must agree before anything is recorded. */
export type ConsentMode = 'opt-in' | 'opt-out';

export type ConsentDecision = 'granted' | 'denied' | null;

/** The parts of posthog-js the SDK uses. Replaceable in tests. */
export interface AnalyticsClient {
  init(apiKey: string, config: Record<string, unknown>): unknown;
  capture(event: string, properties?: Record<string, unknown>): unknown;
  identify(distinctId: string): unknown;
  reset(): unknown;
  opt_in_capturing(): unknown;
  opt_out_capturing(): unknown;
  set_config(config: Record<string, unknown>): unknown;
}

export type PathwiseOptions = {
  /**
   * PostHog project API key (`phc_...`). Read it from the environment:
   * `process.env.NEXT_PUBLIC_POSTHOG_KEY` (Next.js) or
   * `import.meta.env.VITE_POSTHOG_KEY` (Vite). When empty, nothing is sent.
   */
  apiKey: string | undefined;
  /** `usHost` (default), `euHost`, or a self-hosted address. */
  host?: string;
  /** `'opt-in'` (default): nothing is recorded until `setConsent(true)`. */
  consent?: ConsentMode;
  /**
   * Print every event to the browser console. Pass
   * `process.env.NODE_ENV !== 'production'` or `import.meta.env.DEV`.
   */
  debug?: boolean;
  /**
   * PostHog's automatic click capture. Off by default: Pathwise records the
   * actions in your tracking plan, and autocapture can pick up text people
   * typed or see on screen.
   */
  autocapture?: boolean;
  /** For tests. Defaults to posthog-js. */
  client?: AnalyticsClient;
};

type State = {
  client: AnalyticsClient | null;
  consent: ConsentMode;
  debug: boolean;
};

const consentKey = 'pathwise_consent';
let state: State | null = null;
let warnedNotInitialized = false;
const listeners = new Set<() => void>();

const inBrowser = (): boolean => typeof window !== 'undefined';

function log(message: string): void {
  if (state?.debug) console.info(`[pathwise] ${message}`);
}

function readDecision(): ConsentDecision {
  if (!inBrowser()) return null;
  try {
    const value = window.localStorage.getItem(consentKey);
    return value === 'granted' || value === 'denied' ? value : null;
  } catch {
    return null; // Storage blocked (private mode, iframe).
  }
}

function writeDecision(decision: 'granted' | 'denied'): void {
  try {
    window.localStorage.setItem(consentKey, decision);
  } catch {
    // The decision then lasts for this page only.
  }
}

let memoryDecision: ConsentDecision = null;

/** The visitor's stored decision, or null when they were not asked yet. */
export function consentDecision(): ConsentDecision {
  return readDecision() ?? memoryDecision;
}

/** Whether events are recorded and sent right now. */
export function isTrackingAllowed(): boolean {
  if (!state) return false;
  const decision = consentDecision();
  return decision === 'granted' || (decision === null && state.consent === 'opt-out');
}

/** Whether to show a consent prompt: opt-in mode and no decision yet. */
export function needsConsentPrompt(): boolean {
  return state !== null && state.consent === 'opt-in' && consentDecision() === null;
}

/** Calls [listener] when the consent decision or setup changes. */
export function subscribe(listener: () => void): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}

function notify(): void {
  for (const listener of listeners) listener();
}

/**
 * Starts Pathwise once, in the browser. Page views are recorded on every
 * route change (Next.js and React Router), and actions with [track].
 * Does nothing on the server.
 */
export function init(options: PathwiseOptions): void {
  if (!inBrowser()) return;
  if (state) {
    log('init called again; ignored.');
    return;
  }
  const consent = options.consent ?? 'opt-in';
  const debug = options.debug ?? false;
  const apiKey = (options.apiKey ?? '').trim();
  if (!apiKey) {
    state = { client: null, consent, debug };
    log('The PostHog key is empty, so nothing is sent. Set NEXT_PUBLIC_POSTHOG_KEY or VITE_POSTHOG_KEY.');
    notify();
    return;
  }
  const client = options.client ?? (posthog as unknown as AnalyticsClient);
  state = { client, consent, debug };
  const allowed = isTrackingAllowed();
  client.init(apiKey, {
    api_host: options.host ?? usHost,
    defaults: '2026-08-30',
    capture_pageview: 'history_change',
    autocapture: options.autocapture ?? false,
    disable_session_recording: true,
    opt_out_capturing_by_default: !allowed,
    // No cookies or storage until the visitor agrees.
    persistence: allowed ? 'localStorage+cookie' : 'memory',
  });
  if (allowed) {
    client.opt_in_capturing();
  } else {
    client.opt_out_capturing();
  }
  log(
    `Started; sending to PostHog (${new URL(options.host ?? usHost).host}). ` +
      (allowed
        ? 'Recording.'
        : consentDecision() === 'denied'
          ? 'The visitor declined analytics: nothing is recorded or sent.'
          : 'Waiting for consent: nothing is recorded until setConsent(true).'),
  );
  notify();
}

/**
 * Records a user action from your tracking plan. Name it in snake_case
 * (`add_to_cart`); never build names from runtime values. Property values
 * must be strings, numbers, booleans or null.
 */
export function track(name: string, properties?: Record<string, unknown>): void {
  if (!inBrowser()) return;
  if (!state) {
    if (!warnedNotInitialized) {
      warnedNotInitialized = true;
      console.warn(`[pathwise] track('${name}') before pathwise.init; events are dropped until it is called.`);
    }
    return;
  }
  if (!eventNamePattern.test(name)) {
    log(`"${name}" is not a snake_case event name; rename it in your tracking plan.`);
  }
  if (!isTrackingAllowed()) {
    log(`(not recorded, no consent) action ${name}`);
    return;
  }
  const { properties: clean, dropped } = sanitizeProperties(properties);
  for (const key of dropped) {
    log(`${name}.${key} dropped: only strings, numbers, booleans and null are sent. Pass a field of it instead.`);
  }
  state.client?.capture(name, clean);
  log(`action ${name} ${JSON.stringify(clean)}`);
}

/**
 * Records the visitor's decision and keeps it. `false` stops recording.
 * Call it from your consent banner (or use `ConsentBanner` from
 * `pathwise-web/react`).
 */
export function setConsent(granted: boolean): void {
  if (!inBrowser()) return;
  const decision = granted ? 'granted' : 'denied';
  memoryDecision = decision;
  writeDecision(decision);
  const client = state?.client;
  if (client) {
    if (granted) {
      client.set_config({ persistence: 'localStorage+cookie' });
      client.opt_in_capturing();
      client.capture('$pageview');
    } else {
      client.opt_out_capturing();
    }
  }
  log(granted ? 'Consent given: recording starts.' : 'Consent withdrawn: recording stops.');
  notify();
}

/**
 * Links this browser's events to your app's own id for a logged-in user.
 * Pass an internal id (`user_42`), never an email, phone number or name;
 * those are refused. Call it after login, and [reset] after logout.
 */
export function identify(userId: string): void {
  if (!inBrowser() || !state) return;
  const problem = userIdProblem(userId);
  if (problem) {
    log(`identify ignored: ${problem}.`);
    return;
  }
  if (!isTrackingAllowed()) {
    log('identify skipped: no consent.');
    return;
  }
  state.client?.identify(userId.trim());
  log(`Identified user ${userId.trim()}.`);
}

/**
 * Call after logout: forgets the user and starts a new anonymous id, so the
 * next person in this browser is counted separately. Consent is kept.
 */
export function reset(): void {
  if (!inBrowser() || !state?.client) return;
  state.client.reset();
  // PostHog's reset clears its consent state; apply the stored decision again.
  if (isTrackingAllowed()) {
    state.client.opt_in_capturing();
  } else {
    state.client.opt_out_capturing();
  }
  log('Identity reset: new anonymous id.');
}

/** For tests: forget all state, including the stored decision. */
export function resetForTests(): void {
  state = null;
  warnedNotInitialized = false;
  memoryDecision = null;
  if (inBrowser()) {
    try {
      window.localStorage.removeItem(consentKey);
    } catch {
      // Ignore.
    }
  }
  notify();
}
