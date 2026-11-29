import { createGetKcContextMock } from 'keycloakify/login/KcContext';
import type { KcContext } from './KcContext';
import { themeNames, kcEnvDefaults } from '../kc.gen';

const { getKcContextMock: mock } = createGetKcContextMock({
  kcContextExtension: { themeName: themeNames[0], properties: { ...kcEnvDefaults } },
  kcContextExtensionPerPage: {},
  overrides: { realm: { displayName: 'Corfedo' } },
  // The bundled realm (bundle/keycloak/realm.json): no self-registration, password reset or remember me.
  overridesPerPage: { 'login.ftl': { realm: { registrationAllowed: false, resetPasswordAllowed: false, rememberMe: false } } },
});

/** A preview of `page` (default login.ftl); `state=error` adds a field error, `state=message` a page message. */
export function getKcContextMock(search: URLSearchParams): KcContext {
  const pageId = (search.get('page') ?? 'login.ftl') as KcContext['pageId'];
  const state = search.get('state');
  const fieldError = { existsError: () => true, get: () => 'Invalid username or password.',
    getFirstError: () => 'Invalid username or password.', exists: () => true, printIfExists: (_: string, text: string) => text };
  return mock({
    pageId,
    overrides: state === 'error' ? { messagesPerField: fieldError } as never
      : state === 'message' ? { message: { type: 'warning', summary: 'You need to change your password to activate your account.' } } as never
      : undefined,
  });
}
