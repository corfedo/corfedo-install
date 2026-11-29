import { Suspense, lazy } from 'react';
import DefaultPage from 'keycloakify/login/DefaultPage';
import type { KcContext } from './KcContext';
import { useI18n } from './i18n';
import Template from './Template';
import { classes } from './classes';
import LoginPageExpired from './pages/LoginPageExpired';
import './styles.css';

const UserProfileFormFields = lazy(() => import('keycloakify/login/UserProfileFormFields'));

/**
 * Every login-flow page keeps Keycloakify's behaviour and renders in the Corfedo template with Corfedo classes; the
 * expired-page notice has its own page because Keycloak's runs its two choices into one sentence.
 */
export default function KcPage({ kcContext }: { kcContext: KcContext }) {
  const { i18n } = useI18n({ kcContext });
  return <Suspense>
    {kcContext.pageId === 'login-page-expired.ftl'
      ? <LoginPageExpired kcContext={kcContext} i18n={i18n} classes={classes} Template={Template} doUseDefaultCss={false} />
      : <DefaultPage kcContext={kcContext} i18n={i18n} classes={classes} Template={Template} doUseDefaultCss={false}
        UserProfileFormFields={UserProfileFormFields} doMakeUserConfirmPassword />}
  </Suspense>;
}
