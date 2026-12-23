import type { AnalyticsClient } from '../src/index.js';

/** Records every call the SDK makes to posthog-js. */
export class FakeClient implements AnalyticsClient {
  calls: Array<[string, ...unknown[]]> = [];
  initConfig: Record<string, unknown> | null = null;
  optedIn = false;

  init(apiKey: string, config: Record<string, unknown>) {
    this.initConfig = config;
    this.calls.push(['init', apiKey]);
  }
  capture(event: string, properties?: Record<string, unknown>) {
    this.calls.push(['capture', event, properties]);
  }
  identify(distinctId: string) {
    this.calls.push(['identify', distinctId]);
  }
  reset() {
    this.optedIn = false;
    this.calls.push(['reset']);
  }
  opt_in_capturing() {
    this.optedIn = true;
    this.calls.push(['opt_in_capturing']);
  }
  opt_out_capturing() {
    this.optedIn = false;
    this.calls.push(['opt_out_capturing']);
  }
  set_config(config: Record<string, unknown>) {
    this.calls.push(['set_config', config]);
  }

  /** Captured events, as `[name, properties]`. */
  get captured(): Array<[string, unknown]> {
    return this.calls.filter((c) => c[0] === 'capture').map((c) => [c[1] as string, c[2]]);
  }
}
