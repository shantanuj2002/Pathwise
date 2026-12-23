import {
  consentDecision,
  identify,
  init,
  isTrackingAllowed,
  needsConsentPrompt,
  reset,
  setConsent,
  subscribe,
  track,
} from './core.js';

export {
  consentDecision,
  euHost,
  identify,
  init,
  isTrackingAllowed,
  needsConsentPrompt,
  reset,
  setConsent,
  subscribe,
  track,
  usHost,
  type AnalyticsClient,
  type ConsentDecision,
  type ConsentMode,
  type PathwiseOptions,
} from './core.js';
export { sanitizeProperties, userIdProblem, type PropertyValue } from './privacy.js';

/**
 * Everything in one object, as used in generated code:
 * `pathwise.track('add_to_cart', { product_id: product.id })`.
 */
export const pathwise = {
  init,
  track,
  setConsent,
  consentDecision,
  isTrackingAllowed,
  needsConsentPrompt,
  identify,
  reset,
  subscribe,
};

export default pathwise;
