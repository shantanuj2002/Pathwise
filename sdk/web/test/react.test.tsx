import { afterEach, describe, expect, it } from 'vitest';
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react';
import pathwise from '../src/index.js';
import { resetForTests } from '../src/core.js';
import { ConsentBanner } from '../src/react.js';
import { FakeClient } from './fake-client.js';

afterEach(() => {
  cleanup();
  resetForTests();
});

describe('ConsentBanner', () => {
  it('asks once in opt-in mode and records the answer', () => {
    const client = new FakeClient();
    pathwise.init({ apiKey: 'phc_test', client });
    render(<ConsentBanner />);
    expect(screen.getByRole('dialog', { name: 'Analytics consent' })).toBeTruthy();
    act(() => {
      fireEvent.click(screen.getByText('Allow'));
    });
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(pathwise.consentDecision()).toBe('granted');
    expect(client.optedIn).toBe(true);
  });

  it('declining hides it and keeps tracking off', () => {
    pathwise.init({ apiKey: 'phc_test', client: new FakeClient() });
    render(<ConsentBanner message="Share usage data?" declineLabel="No" />);
    expect(screen.getByText('Share usage data?')).toBeTruthy();
    act(() => {
      fireEvent.click(screen.getByText('No'));
    });
    expect(screen.queryByRole('dialog')).toBeNull();
    expect(pathwise.isTrackingAllowed()).toBe(false);
  });

  it('shows nothing in opt-out mode', () => {
    pathwise.init({ apiKey: 'phc_test', client: new FakeClient(), consent: 'opt-out' });
    render(<ConsentBanner />);
    expect(screen.queryByRole('dialog')).toBeNull();
  });

  it('appears when init runs after the first render', () => {
    render(<ConsentBanner />);
    expect(screen.queryByRole('dialog')).toBeNull();
    act(() => {
      pathwise.init({ apiKey: 'phc_test', client: new FakeClient() });
    });
    expect(screen.getByRole('dialog')).toBeTruthy();
  });
});
