import type { ClassKey } from 'keycloakify/login';

const button = 'inline-flex shrink-0 cursor-pointer items-center justify-center gap-1.5 rounded-md h-8 px-3 text-sm font-medium whitespace-nowrap '
  + 'transition-colors duration-150 ease-out disabled:pointer-events-none disabled:opacity-50 pointer-coarse:h-10 '
  + '[&_svg]:pointer-events-none [&_svg]:size-4 [&_svg]:shrink-0';
const input = 'h-8 w-full min-w-0 rounded-md border border-input bg-card px-3 py-1 text-sm text-foreground pointer-coarse:h-10 pointer-coarse:text-base '
  + 'transition-[border-color,box-shadow] placeholder:text-muted-foreground disabled:pointer-events-none disabled:cursor-not-allowed disabled:opacity-50 '
  + 'aria-invalid:border-danger';
const check = 'kc-check';
const row = 'flex min-h-14 items-center gap-3 rounded-lg border bg-card px-3 py-2 text-left text-foreground hover:bg-accent';

/** Keycloakify's class keys mapped to the platform's controls (the platform UI's visual design); unlisted keys stay unstyled. */
export const classes = {
  kcFormClass: 'grid gap-4',
  kcFormGroupClass: 'grid gap-1.5',
  kcFormGroupHeader: 'text-base font-semibold',
  kcContentWrapperClass: 'grid gap-4',
  kcLabelClass: 'text-sm font-medium',
  // Also wraps a label with its required marker, which stays on the label's line.
  kcInputWrapperClass: 'grid gap-1 [&:has(>label)]:block',
  kcInputClass: input,
  kcTextareaClass: input.replace('h-8', 'min-h-20').replace('pointer-coarse:h-10', ''),
  // Error text sits 4 px below its control inside the 6 px group gap.
  kcInputErrorMessageClass: '-mt-0.5 text-sm text-danger',
  kcInputHelperTextBeforeClass: 'text-sm text-muted-foreground',
  kcInputHelperTextAfterClass: 'text-sm text-muted-foreground',
  kcInputGroup: 'relative flex items-center [&>input]:pr-10',
  kcFormPasswordVisibilityButtonClass: 'absolute right-1 inline-flex size-7 cursor-pointer items-center justify-center rounded-md text-muted-foreground '
    + 'hover:bg-accent hover:text-foreground pointer-coarse:size-9',
  kcFormPasswordVisibilityIconShow: 'kc-icon kc-icon-eye',
  kcFormPasswordVisibilityIconHide: 'kc-icon kc-icon-eye-off',
  kcCheckboxInputClass: check,
  kcCheckInputClass: check,
  kcInputClassCheckboxInput: check,
  kcInputClassRadioInput: check,
  kcInputClassCheckbox: 'flex items-center gap-2',
  kcInputClassRadio: 'flex items-center gap-2',
  kcInputClassCheckboxLabel: 'text-sm',
  kcInputClassRadioLabel: 'text-sm',
  // Options share a row (remember me, reset link); a group that also holds the buttons puts them first, full width.
  kcFormSettingClass: 'flex! flex-wrap items-center justify-between gap-2 '
    + 'has-[#kc-form-buttons]:flex-col-reverse has-[#kc-form-buttons]:items-stretch has-[#kc-form-buttons]:gap-3 '
    + 'not-has-[input,a,button]:hidden',
  kcFormOptionsClass: 'text-sm',
  kcFormOptionsWrapperClass: 'text-sm',
  kcFormButtonsClass: 'grid gap-2 pt-2',
  kcFormButtonsWrapperClass: 'grid gap-2',
  kcButtonClass: `${button} w-full`,
  kcButtonPrimaryClass: 'bg-primary text-primary-foreground hover:bg-primary/90 disabled:bg-muted disabled:text-muted-foreground disabled:opacity-100',
  kcButtonDefaultClass: 'border border-input bg-card text-foreground hover:bg-accent',
  kcButtonBlockClass: 'w-full',
  kcButtonLargeClass: 'h-10 px-4 pointer-coarse:h-11',
  kcFormSocialAccountSectionClass: 'grid gap-3 border-t pt-4 [&>hr]:hidden [&>h2]:text-sm [&>h2]:text-muted-foreground',
  kcFormSocialAccountListClass: 'grid gap-2',
  kcFormSocialAccountListButtonClass: `${button} h-10 w-full border border-input bg-card text-foreground hover:bg-accent`,
  kcFormSocialAccountNameClass: 'truncate',
  kcSelectAuthListClass: 'grid gap-2',
  kcSelectAuthListItemClass: `${row} w-full cursor-pointer`,
  kcSelectAuthListItemIconClass: 'hidden',
  kcSelectAuthListItemBodyClass: 'grid min-w-0 flex-1 gap-0.5',
  kcSelectAuthListItemHeadingClass: 'font-medium',
  kcSelectAuthListItemDescriptionClass: 'text-sm text-muted-foreground',
  kcSelectAuthListItemFillClass: 'hidden',
  kcSelectAuthListItemArrowClass: 'text-muted-foreground',
  kcSelectAuthListItemArrowIconClass: 'kc-icon kc-icon-chevron',
  kcLoginOTPListClass: `${row} cursor-pointer has-[:checked]:border-primary has-[:checked]:bg-selected`,
  kcLoginOTPListInputClass: 'sr-only',
  kcLoginOTPListItemHeaderClass: 'flex items-center gap-2',
  kcLoginOTPListItemIconBodyClass: 'hidden',
  kcLoginOTPListItemTitleClass: 'font-medium',
  kcRecoveryCodesList: 'grid grid-cols-2 gap-1 rounded-lg border bg-muted p-3 font-mono text-code',
  kcRecoveryCodesActions: 'flex flex-wrap gap-2',
  kcRecoveryCodesWarning: 'rounded-lg bg-warning-container px-4 py-3 text-foreground',
} satisfies { [key in ClassKey]?: string };
