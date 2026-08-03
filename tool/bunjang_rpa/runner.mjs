import readline from 'node:readline';
import { chromium } from 'playwright-core';

const sellerHost = 'seller.bunjang.co.kr';
const mobileHost = 'm.bunjang.co.kr';
const xlsxInputSelector = 'input[type="file"][accept*=".xlsx"]';

const rl = readline.createInterface({ input: process.stdin, crlfDelay: Infinity });
const lines = [];
for await (const line of rl) {
  if (line.trim()) lines.push(line);
}

let browser;
let persistentContext;
try {
  if (lines.length !== 1) fail('invalid_command', '브라우저 실행 명령이 올바르지 않습니다.');
  const command = JSON.parse(lines[0]);
  validateSellerTarget(command.targetUrl);
  if (typeof command.userDataDir === 'string' && command.userDataDir.trim()) {
    persistentContext = await chromium.launchPersistentContext(
      command.userDataDir,
      { channel: 'chrome', headless: false },
    );
  } else {
    browser = await chromium.launch({ channel: 'chrome', headless: false });
  }
  if (command.command === 'captureSession') {
    await captureSession(command);
  } else if (command.command === 'massUpload') {
    await massUpload(command);
  } else {
    fail('invalid_command', '지원하지 않는 브라우저 작업입니다.');
  }
} catch (error) {
  const code = error?.rpaCode ?? 'browser_error';
  const message = safeMessage(error?.message ?? error);
  writeResult({ ok: false, code, message });
  process.exitCode = 1;
} finally {
  await closeBrowserWithin(3000);
}

async function captureSession(command) {
  validateMobileTarget(command.loginUrl);
  validateMobileTarget(command.mobileHomeUrl);
  // Restore the encrypted state first. This preserves Bunjang/Kakao trusted
  // device cookies and avoids repeating 2-step verification on every run.
  const context = persistentContext ??
    await browser.newContext(contextOptions(command.storageState));
  await restoreSessionStorage(context, command.storageState);
  const page = await context.newPage();
  if (command.storageState) {
    await page.goto(command.mobileHomeUrl, { waitUntil: 'domcontentloaded' });
    await page.waitForTimeout(500);
  }
  if (!(await isMobileLoginConfirmed(page, context))) {
    await page.goto(command.loginUrl, { waitUntil: 'domcontentloaded' });
  }

  const deadline = Date.now() + 10 * 60 * 1000;
  let mobileLoginConfirmed = false;
  while (Date.now() < deadline) {
    if (await isMobileLoginConfirmed(page, context)) {
      mobileLoginConfirmed = true;
      break;
    }
    await page.waitForTimeout(750);
  }
  if (!mobileLoginConfirmed) {
    fail(
      'login_timeout',
      '모바일 번개장터 로그인 확인 시간이 초과되었습니다. 열린 창에서 로그인 또는 카카오 로그인을 완료해 주세요.',
    );
  }

  const storageState = {
    ...(await completeStorageState(context, page)),
    profileBacked: Boolean(persistentContext),
  };
  if (!hasRestorableSessionState(storageState)) {
    fail(
      'session_not_persisted',
      '로그인은 완료되었지만 저장할 수 있는 번개장터 인증 정보를 확인하지 못했습니다.',
    );
  }
  writeResult({
    ok: true,
    phase: 'sessionConnected',
    storageState,
    sellerAccess: null,
    message: '번개장터 모바일 로그인 세션을 저장했습니다. 판매자센터 접근은 실제 일괄등록을 시작할 때 확인합니다.',
  });
}

async function isMobileLoginConfirmed(page, context) {
  // Kakao login may finish in a popup while the page that opened it remains on
  // accounts.kakao.com. Authentication belongs to the browser context, so
  // inspect the Bunjang HttpOnly session cookie before checking any one tab.
  if (await hasConfirmedBunjangSessionCookie(context)) return true;

  const candidatePages = [...new Set([page, ...context.pages()])];
  for (const candidatePage of candidatePages) {
    if (!candidatePage || candidatePage.isClosed()) continue;
    if (await hasMobileAccountEvidence(candidatePage, context)) return true;
  }
  return false;
}

async function hasConfirmedBunjangSessionCookie(context) {
  const nowSeconds = Date.now() / 1000;
  const cookies = await context.cookies().catch(() => []);
  return cookies.some((cookie) => {
    const domain = String(cookie?.domain ?? '').toLowerCase();
    const expires = Number(cookie?.expires ?? -1);
    return String(cookie?.name ?? '').toLowerCase() === 'bun_session' &&
      (domain === 'bunjang.co.kr' || domain.endsWith('.bunjang.co.kr')) &&
      String(cookie?.value ?? '').length >= 16 &&
      (!Number.isFinite(expires) || expires <= 0 || expires > nowSeconds);
  });
}

async function hasMobileAccountEvidence(page, context) {
  let url;
  try {
    url = new URL(page.url());
  } catch {
    return false;
  }
  if (url.hostname !== mobileHost) return false;
  // A navigation away from /login is not enough: logged-out users can also be
  // redirected home after a seller-access alert. Require persisted auth or
  // visible account UI evidence.
  const cookies = (await context.cookies()).filter((cookie) =>
    cookie.domain === mobileHost || cookie.domain.endsWith(`.${mobileHost}`) ||
    cookie.domain === '.bunjang.co.kr' || cookie.domain.endsWith('.bunjang.co.kr'),
  );
  const hasAuthCookie = cookies.some((cookie) =>
    /auth|access|refresh|token|jwt/i.test(cookie.name) &&
      cookie.value && cookie.value.length >= 8,
  );
  if (hasAuthCookie) return true;
  const hasStoredAccount = await page.evaluate(() => {
    const stores = [window.localStorage, window.sessionStorage];
    return stores.some((store) => {
      for (let index = 0; index < store.length; index += 1) {
        const key = store.key(index) ?? '';
        const value = store.getItem(key) ?? '';
        if (/auth|access|refresh|token|jwt|session|member|account|user|sid/i.test(key) && value.length >= 8) {
          return true;
        }
      }
      return false;
    });
  }).catch(() => false);
  if (hasStoredAccount) return true;
  const accountSignals = page.locator(
    'a[href*="/my"], a[href*="/profile"], a[href*="/account"], [aria-label*="마이"], [aria-label*="프로필"], button:has-text("로그아웃"), a:has-text("로그아웃")',
  );
  const count = Math.min(await accountSignals.count(), 8);
  for (let index = 0; index < count; index += 1) {
    if (await accountSignals.nth(index).isVisible()) return true;
  }
  if (url.pathname.startsWith('/login')) return false;
  const loginSignals = page.locator(
    'a[href^="/login"], a[href*="bunjang.co.kr/login"], button:has-text("로그인")',
  );
  const loginCount = Math.min(await loginSignals.count(), 6);
  for (let index = 0; index < loginCount; index += 1) {
    if (await loginSignals.nth(index).isVisible()) return false;
  }
  return hasLikelyAuthenticatedBunjangState(
    await completeStorageState(context, page),
  );
}

function hasLikelyAuthenticatedBunjangState(storageState) {
  const authName = /auth|access|refresh|token|jwt|session|member|account|user|sid/i;
  const hasCookie = Array.isArray(storageState?.cookies) && storageState.cookies.some((cookie) => {
    const domain = String(cookie?.domain ?? '').toLowerCase();
    return (domain === 'bunjang.co.kr' || domain.endsWith('.bunjang.co.kr')) &&
      authName.test(String(cookie?.name ?? '')) && String(cookie?.value ?? '').length >= 8;
  });
  if (hasCookie) return true;
  const hasOriginState = Array.isArray(storageState?.origins) && storageState.origins.some((origin) => {
    let host;
    try {
      host = new URL(String(origin?.origin ?? '')).hostname;
    } catch {
      return false;
    }
    if (!(host === 'bunjang.co.kr' || host.endsWith('.bunjang.co.kr'))) return false;
    return (Array.isArray(origin.localStorage) && origin.localStorage.some((item) =>
      authName.test(String(item?.name ?? '')) && String(item?.value ?? '').length >= 8)) ||
      (Array.isArray(origin.indexedDB) && origin.indexedDB.length > 0);
  });
  if (hasOriginState) return true;
  return Array.isArray(storageState?.sessionStorage) && storageState.sessionStorage.some((origin) =>
    origin?.origin === `https://${mobileHost}` && Array.isArray(origin.entries) &&
      origin.entries.some((item) => authName.test(String(item?.name ?? '')) &&
        String(item?.value ?? '').length >= 8));
}

function hasRestorableSessionState(storageState) {
  if (!storageState || typeof storageState !== 'object') return false;
  if (storageState.profileBacked === true) return true;
  const nowSeconds = Date.now() / 1000;
  const hasCookie = Array.isArray(storageState.cookies) && storageState.cookies.some((cookie) => {
    const domain = String(cookie?.domain ?? '').toLowerCase();
    const value = String(cookie?.value ?? '');
    const expires = Number(cookie?.expires ?? -1);
    const supported = domain === 'bunjang.co.kr' || domain.endsWith('.bunjang.co.kr') ||
      domain === 'kakao.com' || domain.endsWith('.kakao.com');
    return supported && value && (!Number.isFinite(expires) || expires <= 0 || expires > nowSeconds);
  });
  if (hasCookie) return true;
  const hasOriginState = Array.isArray(storageState.origins) && storageState.origins.some((origin) => {
    let host;
    try {
      host = new URL(String(origin?.origin ?? '')).hostname;
    } catch {
      return false;
    }
    const supported = host === 'bunjang.co.kr' || host.endsWith('.bunjang.co.kr') ||
      host === 'kakao.com' || host.endsWith('.kakao.com');
    return supported &&
      ((Array.isArray(origin.localStorage) && origin.localStorage.length > 0) ||
        (Array.isArray(origin.indexedDB) && origin.indexedDB.length > 0));
  });
  if (hasOriginState) return true;
  return Array.isArray(storageState.sessionStorage) && storageState.sessionStorage.some((origin) =>
    typeof origin?.origin === 'string' && Array.isArray(origin.entries) && origin.entries.length > 0);
}

async function completeStorageState(context, page) {
  const storageState = await context.storageState({ indexedDB: true });
  const sessionStorage = await page.evaluate(() => ({
    origin: window.location.origin,
    entries: Object.entries(window.sessionStorage).map(([name, value]) => ({ name, value })),
  })).catch(() => null);
  return {
    ...storageState,
    sessionStorage: sessionStorage?.entries?.length ? [sessionStorage] : [],
  };
}

async function restoreSessionStorage(context, storageState) {
  const records = Array.isArray(storageState?.sessionStorage)
    ? storageState.sessionStorage
    : [];
  if (!records.length) return;
  await context.addInitScript((savedOrigins) => {
    const saved = savedOrigins.find((item) => item?.origin === window.location.origin);
    if (!saved || !Array.isArray(saved.entries)) return;
    for (const item of saved.entries) {
      if (typeof item?.name === 'string' && typeof item?.value === 'string') {
        window.sessionStorage.setItem(item.name, item.value);
      }
    }
  }, records);
}

async function closeBrowserWithin(milliseconds) {
  if (persistentContext) {
    await Promise.race([
      persistentContext.close().catch(() => {}),
      new Promise((resolve) => setTimeout(resolve, milliseconds)),
    ]);
    persistentContext = undefined;
  }
  if (!browser) return;
  const browserProcess = browser.process();
  await Promise.race([
    browser.close().catch(() => {}),
    new Promise((resolve) => setTimeout(resolve, milliseconds)),
  ]);
  if (browser.isConnected()) browserProcess?.kill('SIGKILL');
}

async function massUpload(command) {
  if (command.confirmFinalRegistration !== true) {
    fail('confirmation_required', '최종 상품 등록 확인이 필요합니다.');
  }
  if (!Array.isArray(command.imagePaths) || command.imagePaths.length === 0) {
    fail('images_missing', '업로드할 이미지가 없습니다.');
  }
  const context = persistentContext ??
    await browser.newContext(contextOptions(command.storageState));
  await restoreSessionStorage(context, command.storageState);
  const page = await context.newPage();
  await page.goto(command.targetUrl, { waitUntil: 'domcontentloaded' });
  await page.waitForTimeout(800);
  if (!(await isMassUploadPage(page))) {
    const currentHost = new URL(page.url()).hostname;
    if (currentHost === mobileHost || currentHost === 'accounts.kakao.com') {
      fail('session_expired', '번개장터 로그인이 만료되었습니다. 모바일 로그인 세션을 다시 연결해 주세요.');
    }
    fail(
      'seller_access_required',
      '모바일 로그인은 저장되어 있지만 판매자센터에 접근할 수 없습니다. 프로 판매자 등록 상태를 확인해 주세요.',
    );
  }

  const workbookInput = page.locator(xlsxInputSelector);
  if (await workbookInput.count() !== 1) {
    fail('dom_changed', '엑셀 업로드 입력 요소를 고유하게 찾지 못했습니다.');
  }
  await workbookInput.setInputFiles(command.xlsxPath);
  await waitForWorkbookRows(page, command.expectedProductCount);
  await compliantDelay(command.phaseDelayMilliseconds);

  const imageButton = page.getByRole('button', {
    name: '이미지 통합 업로드',
    exact: true,
  });
  if (await imageButton.count() !== 1) {
    fail('dom_changed', '이미지 통합 업로드 버튼을 고유하게 찾지 못했습니다.');
  }
  const chooserPromise = page.waitForEvent('filechooser', { timeout: 5000 }).catch(() => null);
  await imageButton.click();
  const chooser = await chooserPromise;
  if (chooser) {
    await chooser.setFiles(command.imagePaths);
  } else {
    const imageInputs = page.locator(
      'input[type="file"]:not([accept*=".xlsx"])',
    );
    const count = await imageInputs.count();
    if (count !== 1) {
      fail('dom_changed', '이미지 파일 선택 요소를 고유하게 찾지 못했습니다.');
    }
    await imageInputs.setInputFiles(command.imagePaths);
  }
  await waitForImageUploadToSettle(page, command.imagePaths.length);
  await compliantDelay(command.phaseDelayMilliseconds);
  await failOnVisibleRemoteError(page);

  const submitButton = page.getByRole('button', {
    name: '전체 상품 등록',
    exact: true,
  });
  if (await submitButton.count() !== 1 || !(await submitButton.isEnabled())) {
    fail('submit_unavailable', '전체 상품 등록 버튼이 활성화되지 않았습니다.');
  }
  await submitButton.click();
  await confirmSiteDialogIfPresent(page);
  await page.waitForTimeout(1000);
  const remoteMessage = await visibleStatusMessage(page);
  if (remoteMessage && /제한|실패|오류|초과/.test(remoteMessage)) {
    fail('remote_rejected', remoteMessage);
  }
  const storageState = {
    ...(await completeStorageState(context, page)),
    profileBacked: Boolean(persistentContext),
  };
  writeResult({
    ok: true,
    phase: 'submitted',
    storageState,
    message: remoteMessage || '전체 상품 등록을 요청했습니다. 판매자센터 결과를 확인해 주세요.',
  });
}

function contextOptions(storageState) {
  if (!storageState || typeof storageState !== 'object') return {};
  return {
    storageState: {
      cookies: Array.isArray(storageState.cookies) ? storageState.cookies : [],
      origins: Array.isArray(storageState.origins) ? storageState.origins : [],
    },
  };
}

function validateSellerTarget(rawUrl) {
  const target = new URL(rawUrl);
  if (target.protocol !== 'https:' || target.hostname !== sellerHost) {
    fail('invalid_target', '허용되지 않은 판매자센터 주소입니다.');
  }
}

function validateMobileTarget(rawUrl) {
  const target = new URL(rawUrl);
  if (target.protocol !== 'https:' || target.hostname !== mobileHost) {
    fail('invalid_target', '허용되지 않은 번개장터 로그인 주소입니다.');
  }
}

async function isMassUploadPage(page) {
  const url = new URL(page.url());
  if (url.hostname !== sellerHost) return false;
  return await page.locator(xlsxInputSelector).count() === 1;
}

async function waitForWorkbookRows(page, expectedCount) {
  const deadline = Date.now() + 3 * 60 * 1000;
  const expected = Math.max(1, Number(expectedCount) || 1);
  while (Date.now() < deadline) {
    await failOnVisibleRemoteError(page);
    const uploadButtons = await page.getByRole('button', { name: '업로드', exact: true }).count();
    if (uploadButtons >= expected) return;
    await page.waitForTimeout(500);
  }
  fail('workbook_timeout', '엑셀 상품 목록을 불러오는 시간이 초과되었습니다.');
}

async function waitForImageUploadToSettle(page, imageCount) {
  const deadline = Date.now() + Math.min(20 * 60 * 1000, 60_000 + imageCount * 12_000);
  await page.waitForTimeout(1500);
  let stableChecks = 0;
  while (Date.now() < deadline) {
    await failOnVisibleRemoteError(page);
    const state = await page.evaluate(() => {
      const text = document.body?.innerText ?? '';
      const busy = /업로드\s*중|처리\s*중|전송\s*중|\d{1,3}%/.test(text);
      const button = [...document.querySelectorAll('button')]
        .find((item) => item.textContent?.trim() === '전체 상품 등록');
      return { busy, submitEnabled: Boolean(button && !button.disabled) };
    });
    stableChecks = !state.busy && state.submitEnabled ? stableChecks + 1 : 0;
    if (stableChecks >= 3) return;
    await page.waitForTimeout(1000);
  }
  fail('image_upload_timeout', '이미지 업로드 완료를 확인하지 못했습니다.');
}

async function confirmSiteDialogIfPresent(page) {
  const dialog = page.getByRole('dialog');
  if (await dialog.count() !== 1) return;
  for (const name of ['전체 상품 등록', '등록', '확인']) {
    const button = dialog.getByRole('button', { name, exact: true });
    if (await button.count() === 1 && await button.isEnabled()) {
      await button.click();
      return;
    }
  }
  fail('site_confirmation_changed', '판매자센터 최종 확인창을 자동으로 확인하지 못했습니다.');
}

async function failOnVisibleRemoteError(page) {
  const message = await visibleStatusMessage(page);
  if (message && /제한|실패|오류|초과|올바르지/.test(message)) {
    fail('remote_rejected', message);
  }
}

async function visibleStatusMessage(page) {
  const candidates = page.locator(
    '[role="alert"], [role="status"], [aria-live="assertive"], [aria-live="polite"]',
  );
  const count = Math.min(await candidates.count(), 5);
  const messages = [];
  for (let index = 0; index < count; index += 1) {
    const candidate = candidates.nth(index);
    if (await candidate.isVisible()) {
      const text = (await candidate.innerText()).replace(/\s+/g, ' ').trim();
      if (text) messages.push(text);
    }
  }
  return messages.join(' / ').slice(0, 300);
}

async function compliantDelay(rawMilliseconds) {
  const milliseconds = Math.max(0, Math.min(30_000, Number(rawMilliseconds) || 0));
  if (milliseconds) await new Promise((resolve) => setTimeout(resolve, milliseconds));
}

function fail(code, message) {
  const error = new Error(message);
  error.rpaCode = code;
  throw error;
}

function safeMessage(value) {
  const message = String(value ?? '').replace(/\s+/g, ' ').trim();
  return (message || '브라우저 자동화 중 오류가 발생했습니다.').slice(0, 300);
}

function writeResult(value) {
  process.stdout.write(`${JSON.stringify(value)}\n`);
}
