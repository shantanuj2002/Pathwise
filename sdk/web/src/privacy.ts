/** Event and property names: lowercase snake_case, starting with a letter. */
export const eventNamePattern = /^[a-z][a-z0-9_]*$/;

export type PropertyValue = string | number | boolean | null;

/**
 * Keeps values that analytics can use: strings, finite numbers, booleans and
 * null. `undefined` is left out quietly. Anything else (objects, arrays,
 * functions, NaN) is dropped and named in [dropped], so the caller can say
 * which field to pass instead.
 */
export function sanitizeProperties(input: Record<string, unknown> | undefined): {
  properties: Record<string, PropertyValue>;
  dropped: string[];
} {
  const properties: Record<string, PropertyValue> = {};
  const dropped: string[] = [];
  if (!input) return { properties, dropped };
  for (const [key, value] of Object.entries(input)) {
    if (value === undefined) continue;
    if (value === null || typeof value === 'string' || typeof value === 'boolean') {
      properties[key] = value;
    } else if (typeof value === 'number' && Number.isFinite(value)) {
      properties[key] = value;
    } else {
      dropped.push(key);
    }
  }
  return { properties, dropped };
}

/**
 * Why [userId] should not be sent, or null when it is fine. Only the app's
 * internal ids are allowed: no emails, phone numbers or names.
 */
export function userIdProblem(userId: string): string | null {
  const id = userId.trim();
  if (id.length === 0) return 'the user id is empty';
  if (id.length > 200) return 'the user id is longer than 200 characters';
  if (id.includes('@')) return 'the user id looks like an email address; pass your internal user id instead';
  if (/\s/.test(id)) return 'the user id contains spaces; pass your internal user id, not a name';
  if (/^\+[\d\-() ]{9,}$/.test(id)) return 'the user id looks like a phone number; pass your internal user id instead';
  return null;
}
