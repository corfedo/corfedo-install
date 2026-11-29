import { createRoot } from 'react-dom/client';
import { StrictMode } from 'react';
import { KcPage } from './kc.gen';

// The development server previews a page with mock data: /?page=login.ftl
if (import.meta.env.DEV && !window.kcContext) {
  const { getKcContextMock } = await import('./login/mock');
  window.kcContext = getKcContextMock(new URLSearchParams(location.search));
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>{window.kcContext ? <KcPage kcContext={window.kcContext} /> : null}</StrictMode>,
);
