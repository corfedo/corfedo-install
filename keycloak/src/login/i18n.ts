import { i18nBuilder } from 'keycloakify/login';
import type { ThemeName } from '../kc.gen';

/** Keycloak's messages, with Corfedo wording where its defaults name the realm or read as account administration. */
const { useI18n, ofTypeI18n } = i18nBuilder
  .withThemeName<ThemeName>()
  .withCustomTranslations({
    en: {
      loginAccountTitle: 'Sign in to Corfedo',
      doLogIn: 'Sign in',
      usernameOrEmail: 'Email or username',
      updatePasswordTitle: 'Choose a new password',
      loginTotpTitle: 'Set up two-step verification',
      doTryAnotherWay: 'Use another method',
      doForgotPassword: 'Forgot password?',
      passwordNew: 'New password',
      emailForgotTitle: 'Reset your password',
      backToLogin: 'Back to sign in',
      backToApplication: 'Back to the application',
      proceedWithAction: 'Continue',
      errorTitle: 'Unable to continue',
      pageExpiredTitle: 'This page has expired',
      pageExpiredInstruction: 'Continue where you left off, or start signing in again.',
      doRestartLogin: 'Start again',
      loginChooseAuthenticator: 'Choose how to sign in',
      'otp-display-name': 'Authenticator app',
      'otp-help-text': 'Enter a code from your authenticator app.',
      loginTotpStep1: 'Install one of these apps on your phone:',
      loginTotpStep2: 'Open the app and scan the code:',
      loginTotpStep3: 'Enter the one-time code from the app.',
      loginTotpStep3DeviceName: 'Name the device so that you can recognize it later.',
      loginTotpManualStep2: 'Open the app and enter this key:',
      loginTotpManualStep3: 'Use these settings if the app asks for them:',
      loginTotpScanBarcode: 'Scan a code instead',
      loginTotpDeviceName: 'Device name',
      logoutConfirmTitle: 'Sign out',
      logoutConfirmHeader: 'Sign out of Corfedo?',
      doLogout: 'Sign out',
    },
  })
  .build();

type I18n = typeof ofTypeI18n;
export { useI18n, type I18n };
