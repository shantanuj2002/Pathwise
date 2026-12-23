'use client';

import { useSyncExternalStore, type CSSProperties } from 'react';
import { consentDecision, needsConsentPrompt, setConsent, subscribe, type ConsentDecision } from './core.js';

/** The visitor's consent decision, kept up to date. */
export function usePathwiseConsent(): {
  decision: ConsentDecision;
  needsPrompt: boolean;
  allow: () => void;
  decline: () => void;
} {
  const decision = useSyncExternalStore(subscribe, consentDecision, () => null);
  const needsPrompt = useSyncExternalStore(subscribe, needsConsentPrompt, () => false);
  return { decision, needsPrompt, allow: () => setConsent(true), decline: () => setConsent(false) };
}

export type ConsentBannerProps = {
  /** One line saying what is shared. */
  message?: string;
  allowLabel?: string;
  declineLabel?: string;
  /** Replaces the built-in styles. */
  className?: string;
};

const barStyle: CSSProperties = {
  position: 'fixed',
  left: 16,
  right: 16,
  bottom: 16,
  zIndex: 1000,
  display: 'flex',
  gap: 12,
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  padding: '12px 16px',
  borderRadius: 12,
  background: '#ffffff',
  color: '#1d1d2b',
  boxShadow: '0 4px 24px rgba(0, 0, 0, 0.15)',
  fontSize: 14,
};

/**
 * Asks once for analytics consent (opt-in mode) and stores the answer. Shows
 * nothing once the visitor decided, or in opt-out mode.
 */
export function ConsentBanner({
  message = 'We use anonymous analytics to improve this site. No name, email or payment details are collected.',
  allowLabel = 'Allow',
  declineLabel = 'No thanks',
  className,
}: ConsentBannerProps) {
  const { needsPrompt, allow, decline } = usePathwiseConsent();
  if (!needsPrompt) return null;
  return (
    <div role="dialog" aria-label="Analytics consent" className={className} style={className ? undefined : barStyle}>
      <span>{message}</span>
      <span style={{ display: 'flex', gap: 8 }}>
        <button type="button" onClick={decline}>
          {declineLabel}
        </button>
        <button type="button" onClick={allow}>
          {allowLabel}
        </button>
      </span>
    </div>
  );
}
