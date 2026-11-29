import { useEffect } from 'react';
import { CircleCheckIcon, InfoIcon, TriangleAlertIcon } from 'lucide-react';
import { kcSanitize } from 'keycloakify/lib/kcSanitize';
import type { TemplateProps } from 'keycloakify/login/TemplateProps';
import { useInitialize } from 'keycloakify/login/Template.useInitialize';
import type { I18n } from './i18n';
import type { KcContext } from './KcContext';
import markLight from '../brand/mark-light.svg';
import markDark from '../brand/mark-dark.svg';

const messageStyles = {
  success: ['bg-success-container', CircleCheckIcon, 'text-success'],
  warning: ['bg-warning-container', TriangleAlertIcon, 'text-warning'],
  error: ['bg-danger-container', TriangleAlertIcon, 'text-danger'],
  info: ['bg-info-container', InfoIcon, 'text-info'],
} as const;

/** The Corfedo sign-in card: logo, title, the page's message, its form and the alternatives below it. */
export default function Template(props: TemplateProps<KcContext, I18n>) {
  const { displayInfo = false, displayMessage = true, displayRequiredFields = false, headerNode, socialProvidersNode = null,
    infoNode = null, documentTitle, kcContext, i18n, doUseDefaultCss, children } = props;
  const { msg, msgStr } = i18n;
  const { realm, auth, url, message, isAppInitiatedAction } = kcContext;

  useEffect(() => { document.title = documentTitle ?? msgStr('loginTitle', realm.displayName || realm.name); }, [documentTitle, msgStr, realm]);
  const { isReadyToRender } = useInitialize({ kcContext, doUseDefaultCss });
  if (!isReadyToRender) return null;

  const showUsername = auth !== undefined && auth.showUsername && !auth.showResetCredentials;
  const shownMessage = displayMessage && message !== undefined && (message.type !== 'warning' || !isAppInitiatedAction) ? message : undefined;
  return <main className="grid min-h-dvh place-items-center bg-background px-4 py-10">
    <div className="w-full max-w-[25rem]">
      <div className="rounded-xl border bg-card p-8 max-sm:p-6">
        <img className="mx-auto mb-6 h-8 w-auto dark:hidden" src={markLight} alt="Corfedo" width="39" height="32" />
        <img className="mx-auto mb-6 hidden h-8 w-auto dark:block" src={markDark} alt="Corfedo" width="39" height="32" />
        <header className="mb-6 grid gap-2 text-center">
          <h1 id="kc-page-title" className="text-xl font-semibold text-balance">{headerNode}</h1>
          {showUsername && <p id="kc-username" className="flex min-w-0 items-center justify-center gap-2 text-muted-foreground">
            <span id="kc-attempted-username" className="truncate">{auth.attemptedUsername}</span>
            <a id="reset-login" href={url.loginRestartFlowUrl} className="shrink-0">{msg('restartLoginTooltip')}</a>
          </p>}
          {displayRequiredFields && <p className="text-sm text-muted-foreground"><span className="text-danger">*</span> {msg('requiredFields')}</p>}
        </header>
        {shownMessage && <Message type={shownMessage.type} summary={shownMessage.summary} />}
        <div id="kc-content" className="grid gap-4">
          {children}
          {auth?.showTryAnotherWayLink && <form id="kc-select-try-another-way-form" action={url.loginAction} method="post">
            <input type="hidden" name="tryAnotherWay" value="on" />
            <button type="submit" className="cursor-pointer text-sm text-primary underline-offset-4 hover:underline">{msg('doTryAnotherWay')}</button>
          </form>}
          {socialProvidersNode}
          {displayInfo && <div id="kc-info" className="text-sm text-muted-foreground">{infoNode}</div>}
        </div>
      </div>
    </div>
  </main>;
}

function Message({ type, summary }: { type: keyof typeof messageStyles; summary: string }) {
  const [container, Icon, tone] = messageStyles[type];
  return <div role={type === 'error' ? 'alert' : 'status'} className={`mb-6 flex gap-2 rounded-lg px-3 py-2 text-foreground ${container}`}>
    <Icon aria-hidden="true" className={`mt-1 size-4 shrink-0 ${tone}`} />
    <span className="min-w-0" dangerouslySetInnerHTML={{ __html: kcSanitize(summary) }} />
  </div>;
}
