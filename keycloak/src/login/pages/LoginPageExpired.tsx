import type { PageProps } from 'keycloakify/login/pages/PageProps';
import type { KcContext } from '../KcContext';
import type { I18n } from '../i18n';
import { classes } from '../classes';

const action = `${classes.kcButtonClass} ${classes.kcButtonLargeClass}`;

/** An expired sign-in step: continue it, or start signing in again. Keycloak's page offers the same two links inline. */
export default function LoginPageExpired({ kcContext, i18n, doUseDefaultCss, Template }: PageProps<Extract<KcContext, { pageId: 'login-page-expired.ftl' }>, I18n>) {
  const { url } = kcContext;
  const { msg } = i18n;
  return <Template kcContext={kcContext} i18n={i18n} doUseDefaultCss={doUseDefaultCss} classes={classes} headerNode={msg('pageExpiredTitle')}>
    <p className="text-muted-foreground">{msg('pageExpiredInstruction')}</p>
    <div className="grid gap-2 pt-2">
      <a id="loginContinueLink" href={url.loginAction} className={`${action} ${classes.kcButtonPrimaryClass} hover:no-underline`}>{msg('doContinue')}</a>
      <a id="loginRestartLink" href={url.loginRestartFlowUrl} className={`${action} ${classes.kcButtonDefaultClass} hover:no-underline`}>{msg('doRestartLogin')}</a>
    </div>
  </Template>;
}
